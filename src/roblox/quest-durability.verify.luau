--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./quest-durability")
local Recovery = require("./internal/specs/quest-durability-recovery")
local Scene = require("./internal/specs/quest-durability-scene")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Rig = Scene.Rig
local RECOVERY, attach, attachAll, advanceTo, dirty =
	Scene.RECOVERY, Scene.attach, Scene.attachAll, Scene.advanceTo, Scene.dirty
local drainQueue, journal, no, noop, outage = Scene.drainQueue, Scene.journal, Scene.no, Scene.noop, Scene.outage
local progress, record, refusal, rig, savedQuests =
	Scene.progress, Scene.record, Scene.refusal, Scene.rig, Scene.savedQuests
local stepRenewals, storedLease, update = Scene.stepRenewals, Scene.storedLease, Scene.update

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function ok(v: boolean)
		expect(v):toBe(true)
	end
	local is, eq = Spec.is, Spec.equal
	local function spec(title: string, fn: (Rig) -> (), recovery: Host.LapseRecovery?)
		it(title, function()
			local r = rig(recovery)
			attach(r)
			fn(r)
		end)
	end
	describe("leased quest durability host", function()
		spec("keeps a lone attachment writable through repeated renewal intervals", function(r)
			stepRenewals(r, 5)
			is(#r.renewals, 1, storedLease(r).revision, 6)
			r.state.clock += 10
			ok(r.host.canWrite("c"))
			dirty(r)
			r.pending[1]()
			is(savedQuests(r).q.status, "active", r.host.detach("c").ok, true)
		end)
		spec("retains accepted progress through transient renewal and flush refusals", function(r)
			dirty(r)
			r.state.clock, r.state.leaseFailures = 5, 3
			r.renewals[1]()
			is(r.host.phase("c"), "active")
			drainQueue(r.pending)
			is(r.snapshots["zone:c"], nil, r.host.phase("c"), "active", #r.pending, 1)
			r.pending[1]()
			is(savedQuests(r).q.status, "active", r.host.detach("c").ok, true)
		end)
		spec("refuses new progress with the reacquisition reason after renewal stays unavailable", function(r)
			r.state.leaseFailures = 100
			stepRenewals(r, 4)
			is(not r.host.canWrite("c"), true, not r.host.markDirty("c", record("c", "q")), true)
			is(not r.host.flush("c").ok, true)
			eq(r.host.admitDirty("c", record("c", "q")), no("lease_pending"))
			is(r.host.detach("c").reason, "lease_pending", r.snapshots["zone:c"], nil)
		end)
		spec("coalesces repeated dirty journals and persists only the newest detached projection", function(r)
			dirty(r, "c", "first")
			dirty(r, "c", "latest")
			is(#r.pending, 1)
			r.pending[1]()
			is(r.state.saves, 1, savedQuests(r).first, nil, savedQuests(r).latest.status, "active")
			is(r.host.detach("c").ok, true)
			local j = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(j.ok)
			is(j.quests.latest.status, "active")
		end)
		it("retries only the failed subject of an accepted batch", function()
			local r = rig()
			attachAll(r, "a", "b")
			assert(r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			r.state.failingSubject, r.state.saveFailures = "b", 1
			drainQueue(r.pending)
			is(r.attempts.a, 1, r.attempts.b, 1, savedQuests(r, "a").q.status, "active")
			is(r.snapshots["zone:b"], nil, #r.pending, 1)
			r.pending[1]()
			is(r.attempts.a, 1, r.attempts.b, 2, savedQuests(r, "b").q.status, "active")
		end)
		it("retains every accepted batch journal when the scheduler refuses the callback", function()
			local r = rig()
			attachAll(r, "a", "b")
			r.faults.refuseSchedule = true
			assert(r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			is(#r.pending, 0)
			local out = r.host.drain()
			is(out.a.ok, true, savedQuests(r, "a").q.status, "active", out.b.ok, true)
			is(savedQuests(r, "b").q.status, "active")
		end)
		it("retries a failed admission without letting a second holder displace the live owner", function()
			local r = rig()
			r.state.acquireFailures = 1
			is(r.host.attach("zone", "c", "session", "acquisition").reason, "acquire_pending")
			attach(r)
			local o = r.service.new(r.deps)
			is(o.attach("zone", "c", "other", "other-acquisition").reason, "lease_held")
			is(not o.markDirty("c", record("c", "q")), true, r.host.markDirty("c", record("c", "q")), true)
		end)
		it("adopts only a newer live lease from the exact same session and acquisition", function()
			for _, stg in { "before", "after-expiry", "between-mark-and-flush", "other-acquisition" } do
				local r = rig()
				attach(r)
				local b = storedLease(r)
				b.revision, b.expiresAt = b.revision + 1, 80
				if stg == "other-acquisition" then
					b.acquisitionId = "other"
				end
				r.raw["lease:c"] = b
				r.state.clock = if stg == "after-expiry" then 21 elseif stg == "between-mark-and-flush" then 19 else 1
				dirty(r)
				if stg == "between-mark-and-flush" then
					r.state.clock = 21
				end
				drainQueue(r.pending)
				drainQueue(r.pending)
				if stg == "other-acquisition" then
					is(r.host.phase("c"), "fenced", r.snapshots["zone:c"], nil)
					is(r.host.detach("c").reason, "lease_not_owned", storedLease(r).acquisitionId, "other")
				else
					is(r.host.phase("c"), "active", savedQuests(r).q.status, "active")
					is(r.host.detach("c").ok, true)
				end
			end
		end)
		it("keeps failed detach phases retryable without repeating a committed save", function()
			for _, b in { "save", "release" } do
				local r = rig()
				attach(r)
				dirty(r)
				if b == "save" then
					r.state.saveFailures = 1
				else
					r.state.releaseFailures = 1
				end
				is(not r.host.detach("c").ok, true)
				is(r.host.phase("c"), (if b == "save" then "stopping" else "release"))
				is(r.host.attach("zone", "c", "other", "other-acquisition").reason, "already_attached")
				is(r.host.detach("c").ok, true, r.state.saves, 1, r.attempts.c, (if b == "save" then 2 else 1))
				is(r.host.phase("c"), nil, storedLease(r).sessionId, nil)
				local j = r.host.attach("zone", "c", "other", "other-acquisition")
				assert(j.ok)
				is(j.quests.q.status, "active")
			end
		end)
		it("drains all dirty and clean attachments and releases each exact lease", function()
			local r = rig()
			attachAll(r, "a", "b")
			dirty(r, "a", "q")
			local out = r.host.drain()
			for _, id in { "a", "b" } do
				is(out[id].ok, true, not r.host.isAttached(id), true, storedLease(r, id).sessionId, nil)
			end
			is(savedQuests(r, "a").q.status, "active", r.snapshots["zone:b"], nil)
		end)
		spec("flushes a copied journal and releases only after pending work drains", function(r)
			dirty(r)
			is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active")
			is(r.snapshots["zone:c"].private, "opaque")
			is(not r.host.isAttached("c"), true, storedLease(r).sessionId, nil)
		end)
		it("prepares a dirty batch atomically and rejects metatable payloads", function()
			local r = rig()
			attach(r, "a")
			ok(not r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			is(r.host.flush("a").skipped, true, r.state.saves, 0)
			local wrap = setmetatable({ quests = {} }, {})
			ok(not r.host.markDirty("a", wrap))
			eq(r.host.admitDirty("a", wrap), no("record_invalid"))
			eq(r.host.overwriteRecord("a", setmetatable(record("a", "q"), {})), no("record_invalid"))
			ok(r.host.flush("a").skipped == true)
		end)
		it("names every refused entry of a batch and installs none of it", function()
			local r = rig()
			attachAll(r, "a", "b", "c")
			assert(r.host.stopWrites("c"))
			local stuck = assert(journal.create("zone", "b", { q = progress("active", 2) }))
			local ups: { unknown } = {
				update("a", record("a", "q")),
				update("b", stuck),
				update("ghost", record("ghost", "q")),
				update("a", record("a", "later")),
				7,
				{ record = record("a", "q") },
				setmetatable(update("a", record("a", "q")), {}),
				update("c", record("c", "q")),
			}
			local out = r.host.admitDirtyBatch(ups)
			eq(out, {
				ok = false,
				refused = {
					refusal(2, "quest_progress_counts_missing:q", "b"),
					refusal(3, "not_attached", "ghost"),
					refusal(4, "character_duplicate", "a"),
					refusal(5, "update_invalid"),
					refusal(6, "update_invalid"),
					refusal(7, "update_invalid"),
					refusal(8, "writes_stopped", "c"),
				},
			})
			is(Spec.deepFrozen(out), true, not r.host.markDirtyBatch(ups), true, #r.pending, 0)
			is(r.state.saves, 0)
			is(r.host.flush("a").skipped, true, r.host.flush("b").skipped, true)
			local kept: { unknown } = { ups[1] }
			local adm = r.host.admitDirtyBatch(kept)
			eq(adm, { ok = true, refused = {} })
			is(Spec.deepFrozen(adm), true, #r.pending, 1, r.host.flush("a").ok, true)
			is(savedQuests(r, "a").q.status, "active", r.snapshots["zone:b"], nil)
			eq(r.host.admitDirtyBatch({}), { ok = true, refused = {} })
		end)
		spec("refuses a journal it could not hydrate before it is saved", function(r)
			local stuck = assert(journal.create("zone", "c", { q = progress("active", 1) }))
			local miss = no("quest_progress_counts_missing:q")
			is(not r.host.markDirty("c", stuck), true, not r.host.markDirtyBatch({ update("c", stuck) }), true)
			eq(r.host.admitDirty("c", stuck), miss)
			eq(r.host.admitDirty("c", { quests = { q = progress("active", 3, {}) } }), miss)
			eq(
				r.host.admitDirty("c", { quests = { ["receipt:e"] = progress("active", 0) } }),
				no("reserved_quest_id:receipt:e")
			)
			eq(r.host.overwriteRecord("c", stuck), miss)
			is(r.host.flush("c").skipped, true, #r.pending, 0, r.state.saves, 0)
			is(r.host.detach("c").ok, true)
			is(r.snapshots["zone:c"], nil)
			local j = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(j.ok)
			ok(not j.found)
			eq(r.host.admitDirty("c", { quests = { q = progress("active", 1, { found = 0 }) } }), { ok = true })
			is(r.host.admitDirty("c", { quests = { q = progress("claimed", 4) } }).ok, true)
			is(r.host.detach("c").ok, true)
			local ret = r.host.attach("zone", "c", "last", "last-acquisition")
			assert(ret.ok)
			eq(ret.quests, { q = progress("claimed", 4) })
			is(ret.repaired, nil)
		end)
		it("stores progress marked while a failing overwrite was saving on the next flush or detach", function()
			for _, fin in { "flush", "detach" } do
				for _, earlier in { true, false } do
					local r = rig()
					attach(r)
					if earlier then
						dirty(r, "c", "older")
					end
					local marked = false
					r.state.saveFailures, r.faults.onSave =
						1, function()
							r.faults.onSave = noop
							marked = r.host.markDirty("c", record("c", "newer"))
						end
					eq(r.host.overwriteRecord("c", record("c", "replacement")), no("write_pending"))
					is(marked, true, r.snapshots["zone:c"], nil)
					eq(if fin == "flush" then r.host.flush("c") else r.host.detach("c"), { ok = true })
					eq(Spec.keys(savedQuests(r)), { "newer" })
				end
			end
		end)
		spec("restores the earlier unsaved progress when a failing overwrite saw nothing newer marked", function(r)
			dirty(r, "c", "older")
			r.state.saveFailures = 1
			is(r.host.overwriteRecord("c", record("c", "replacement")).reason, "write_pending")
			eq(r.host.detach("c"), { ok = true })
			eq(Spec.keys(savedQuests(r)), { "older" })
			local b = rig()
			attach(b)
			b.state.saveFailures = 1
			is(b.host.overwriteRecord("c", record("c", "replacement")).reason, "write_pending")
			is(b.host.flush("c").skipped, true, b.host.detach("c").ok, true, b.snapshots["zone:c"], nil)
		end)
		it("says why it refuses a single journal", function()
			local r = rig()
			eq(r.host.admitDirty("c", record("c", "q")), no("not_attached"))
			attach(r)
			local function refuse(x: unknown): string?
				local out = r.host.admitDirty("c", x)
				is(not out.ok, true, table.isfrozen(out), true, not r.host.markDirty("c", x), true)
				return out.reason
			end
			local bads: { { unknown } } = {
				{ nil, "record_invalid" },
				{ 7, "record_invalid" },
				{ record("other", "q"), "identity_mismatch" },
				{ assert(journal.create("elsewhere", "c", {})), "identity_mismatch" },
				{ { version = 8, zoneId = "zone", characterId = "c", quests = {} }, "unsupported_version:8" },
				{ { quests = { q = progress("lost", 0) } }, "invalid_quest_progress:q" },
				{ { quests = 7 }, "quests_not_a_table" },
			}
			for _, row in bads do
				is(refuse(row[1]), row[2])
			end
			ok(r.host.flush("c").skipped == true)
			local adm = r.host.admitDirty("c", record("c", "q"))
			eq(adm, { ok = true })
			is(table.isfrozen(adm), true)
			is(r.host.overwriteRecord("c", record("other", "q")).reason, "identity_mismatch")
			is(r.host.overwriteRecord("c", { quests = {} }).reason, "unsupported_version:nil")
			is(r.host.stopWrites("c"), true)
			r.state.clock = 21
			is(refuse(record("c", "later")), "writes_stopped", r.faults.acquires, 1)
			r.state.clock = 0
			is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active", savedQuests(r).later, nil)
			local fl, w, s = rig(), rig(RECOVERY), rig()
			attach(fl)
			dirty(fl)
			fl.state.saveFailures = 2
			is(not fl.host.flush("c").ok, true, not fl.host.flush("c").ok, true)
			eq(fl.host.admitDirty("c", record("c", "later")), no("write_pending"))
			attach(w)
			outage(w, "store_unavailable")
			advanceTo(w, 40)
			is(w.host.phase("c"), "active")
			eq(w.host.admitDirty("c", record("c", "q")), no("store_unavailable"))
			attach(s)
			dirty(s)
			s.state.clock = 21
			local during: { Host.DirtyResult } = {}
			s.faults.onSave = function()
				table.insert(during, s.host.admitDirty("c", record("c", "later")))
			end
			s.host.flush("c")
			eq(during, { no("lease_lost") })
		end)
		spec("checks the attachment again after a lease recovery that let other work run", function(r)
			r.state.clock = 21
			local during: { Host.DirtyResult } = {}
			r.faults.onAcquire = function()
				table.insert(during, r.host.admitDirty("c", record("c", "nested")))
				r.host.stopWrites("c")
			end
			eq(r.host.admitDirty("c", record("c", "q")), no("writes_stopped"))
			eq(during, { no("lease_reacquiring") })
			is(r.faults.acquires, 2, r.host.phase("c"), "stopping", r.host.detach("c").ok, true)
			is(r.snapshots["zone:c"], nil)
			local b, d = rig(), rig()
			attachAll(b, "a", "b")
			b.state.clock = 5
			b.renewals[1]()
			b.state.clock, b.faults.onAcquire = 21, function()
				b.host.stopWrites("a")
			end
			local ups: { unknown } = {
				update("ghost", record("ghost", "q")),
				update("a", record("a", "q")),
				update("shade", record("shade", "q")),
				update("b", record("b", "q")),
			}
			eq(b.host.admitDirtyBatch(ups), {
				ok = false,
				refused = {
					refusal(1, "not_attached", "ghost"),
					refusal(2, "writes_stopped", "a"),
					refusal(3, "not_attached", "shade"),
				},
			})
			is(b.faults.acquires, 3, b.host.phase("b"), "active", b.host.flush("b").skipped, true)
			is(#b.pending, 0)
			b.faults.onAcquire = noop
			eq(b.host.admitDirtyBatch({ ups[4] }), { ok = true, refused = {} })
			attachAll(d, "a", "b")
			d.state.clock = 5
			d.renewals[1]()
			d.state.clock, d.faults.onAcquire = 21, function()
				assert(d.host.detach("a").ok)
			end
			eq(d.host.admitDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }), {
				ok = false,
				refused = { refusal(1, "not_attached", "a") },
			})
			is(d.faults.acquires, 3, d.host.flush("b").skipped, true, d.snapshots["zone:a"], nil)
		end)
		it("repairs a stored step without counts only from counts the game supplies", function()
			local asked: { { unknown } }, ans: { [string]: number }? = {}, { found = 2 }
			local r = rig(nil, function(z, ch, q, p): { [string]: number }?
				table.insert(asked, { z, ch, q, p })
				return ans
			end)
			local function strand(gen: number)
				r.snapshots["zone:c"] = {
					exists = true,
					generation = gen,
					private = "opaque",
					encoded = {
						q = progress("active", 2),
						sound = progress("active", 1, { seen = 1 }),
						done = progress("claimed", 3),
						["receipt:e"] = progress("claimed", 0),
					},
				}
			end
			strand(3)
			local a = r.host.attach("zone", "c", "session", "acquisition")
			assert(a.ok)
			eq(a.repaired, { "q" })
			eq(asked, { { "zone", "c", "q", progress("active", 2) } })
			eq(a.quests, {
				q = progress("active", 2, { found = 2 }),
				sound = progress("active", 1, { seen = 1 }),
				done = progress("claimed", 3),
			})
			eq(a.semanticEventIds, { e = true })
			is(table.isfrozen(assert(a.repaired)), true, savedQuests(r).q.counts, nil, #r.pending, 1)
			r.pending[1]()
			is(r.state.saves, 1, r.snapshots["zone:c"].generation, 4)
			eq(savedQuests(r).q, progress("active", 2, { found = 2 }))
			eq(savedQuests(r)["receipt:e"], progress("claimed", 0))
			is(r.host.detach("c").ok, true, r.state.saves, 1)
			ans = nil
			local ret = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(ret.ok)
			is(ret.repaired, nil, #asked, 1, #r.pending, 1)
			eq(ret.quests.q.counts, { found = 2 })
			is(r.host.detach("c").ok, true, r.state.saves, 1)
			ans, r.faults.refuseSchedule = { found = 5 }, true
			strand(9)
			local ag = r.host.attach("zone", "c", "third", "third-acquisition")
			assert(ag.ok)
			eq(ag.repaired, { "q" })
			is(#r.pending, 1, r.host.detach("c").ok, true, r.state.saves, 2)
			is(r.snapshots["zone:c"].generation, 10)
			eq(savedQuests(r).q.counts, { found = 5 })
		end)
		spec("stops admitting writes after repeated failures while retaining a drainable record", function(r)
			dirty(r)
			r.state.saveFailures = 2
			is(not r.host.flush("c").ok, true, not r.host.flush("c").ok, true, r.host.phase("c"), "stopping")
			is(not r.host.markDirty("c", record("c", "later")), true, r.host.detach("c").ok, true)
			is(savedQuests(r).q.status, "active")
		end)
		spec("does not let old save or retry callbacks flush a replacement attachment", function(r)
			dirty(r, "c", "first")
			local stale = assert(r.pending[1])
			r.state.saveFailures = 1
			ok(not r.host.flush("c").ok)
			local retry = assert(r.pending[2])
			assert(r.host.detach("c").ok)
			attach(r, "c", "other", "other-acquisition")
			dirty(r, "c", "second")
			local saves = r.state.saves
			stale()
			retry()
			is(r.state.saves, saves, r.host.flush("c").ok, true)
		end)
		spec("retains updates accepted during an in-flight save", function(r)
			dirty(r, "c", "first")
			r.state.reenter = true
			is(r.host.flush("c").ok, true, savedQuests(r).first ~= nil, true, r.host.flush("c").ok, true)
			is(savedQuests(r).later ~= nil, true)
		end)
		Recovery(test, spec)
	end)
end
