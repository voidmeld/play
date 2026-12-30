--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("../../quest-durability")
local Scene = require("./quest-durability-scene")
local Spec = require("../../../../tools/fixtures/spec")

type Rig = Scene.Rig
type Register = (title: string, run: (Rig) -> (), recovery: Host.LapseRecovery?) -> ()
local RECOVERY, attach, advanceTo, dirty = Scene.RECOVERY, Scene.attach, Scene.advanceTo, Scene.dirty
local noop, outage, record, rig = Scene.noop, Scene.outage, Scene.record, Scene.rig
local savedQuests, storedLease, takeOver = Scene.savedQuests, Scene.storedLease, Scene.takeOver
local is = Spec.is

return function(test: Bdd.Bdd, spec: Register)
	local it, expect = test.it, test.expect
	local function ok(value: boolean)
		expect(value):toBe(true)
	end
	spec("keeps saving when its own renewal finishes while a save is running", function(r)
		dirty(r, "c", "first")
		r.state.clock = 5
		local co = coroutine.create(r.renewals[1])
		r.faults.onUpdate = function()
			r.faults.onUpdate = noop
			coroutine.yield()
		end
		assert(coroutine.resume(co))
		r.faults.onSave = function()
			r.faults.onSave = noop
			assert(coroutine.resume(co))
			r.state.clock = 6
		end
		r.pending[1]()
		is(coroutine.status(co), "dead", r.snapshots["zone:c"], nil, r.host.phase("c"), "active")
		is(#r.pending, 2)
		r.pending[2]()
		is(savedQuests(r).first ~= nil, true, r.host.detach("c").ok, true)
	end)
	spec("keeps unsaved progress when the store holds its own lease at a later revision that has expired", function(r)
		dirty(r, "c", "first")
		local m = table.clone(storedLease(r))
		m.revision, m.expiresAt = m.revision + 1, 1
		r.raw["lease:c"], r.state.clock = m, 2
		r.pending[1]()
		is(r.host.phase("c"), "active")
		r.state.clock = 21
		r.pending[2]()
		is(savedQuests(r).first ~= nil, true, r.host.detach("c").ok, true)
	end, RECOVERY)
	spec("keeps saving after a save that outlasted the save delay", function(r)
		dirty(r, "c", "first")
		is(#r.pending, 1)
		local ov: Host.Result? = nil
		r.faults.onSave = function()
			r.faults.onSave = noop
			dirty(r, "c", "second")
			is(#r.pending, 2)
			ov = r.host.flush("c")
		end
		r.pending[1]()
		is(assert(ov).reason, "save_in_progress", savedQuests(r).first ~= nil, true, #r.pending, 3)
		dirty(r, "c", "third")
		is(#r.pending, 3)
		r.pending[3]()
		ok(savedQuests(r).third ~= nil)
		dirty(r, "c", "fourth")
		is(#r.pending, 4)
		r.pending[2]()
		is(savedQuests(r).fourth ~= nil, true, r.state.saves, 3)
		local idle, ag: Host.Result? = rig(), nil
		attach(idle)
		dirty(idle, "c", "only")
		idle.faults.onSave = function()
			idle.faults.onSave = noop
			ag = idle.host.flush("c")
		end
		idle.pending[1]()
		is(assert(ag).reason, "save_in_progress", #idle.pending, 1)
	end)
	spec("tries a failing renewal again before the lease ends, however long it has backed off", function(r)
		is(storedLease(r).expiresAt, 20)
		r.state.leaseFailures = 1000
		advanceTo(r, 17.5)
		r.state.leaseFailures = 0
		is(storedLease(r).expiresAt, 20)
		advanceTo(r, 18.5)
		is(storedLease(r).expiresAt, 20)
		advanceTo(r, 19.5)
		is(storedLease(r).expiresAt, 39, r.host.canWrite("c"), true)
		advanceTo(r, 21)
		ok(r.host.markDirty("c", record("c", "kept")))
		advanceTo(r, 30)
		is(savedQuests(r).kept ~= nil, true, r.host.phase("c"), "active")
	end)
	spec("renews ownership and fences reacquisition against a divergent snapshot", function(r)
		r.state.clock = 5
		assert(r.renewals[1])()
		is(storedLease(r).expiresAt, 25)
		r.state.clock, r.state.diverge = 26, true
		is(not r.host.markDirty("c", record("c", "q")), true, r.host.phase("c"), "fenced")
	end)
	spec("resumes saving after an outage longer than the lease and stays writable", function(r)
		dirty(r)
		outage(r, "store_unavailable")
		advanceTo(r, 40)
		is(r.host.phase("c"), "active", not r.host.canWrite("c"), true, r.snapshots["zone:c"], nil)
		ok(not r.host.markDirty("c", record("c", "refused")))
		outage(r, "")
		advanceTo(r, 60)
		is(savedQuests(r).q.status, "active", savedQuests(r).refused, nil)
		is(r.host.markDirty("c", record("c", "later")), true)
		advanceTo(r, 200)
		is(savedQuests(r).later.status, "active", r.host.canWrite("c"), true, r.host.detach("c").ok, true)
		ok(r.host.attach("zone", "c", "session", "next").ok)
	end, RECOVERY)
	spec("settles a detach started in the outage without the retry wait", function(r)
		outage(r, "store_unavailable")
		dirty(r)
		advanceTo(r, 22)
		is(not r.host.detach("c").ok, true, r.host.phase("c"), "stopping")
		outage(r, "")
		is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active")
		is(r.host.attach("zone", "c", "session", "next").ok, true)
	end, RECOVERY)
	it("fences without writing when a successor took the lease in the outage", function()
		for _, dep in { false, true } do
			local r = rig(RECOVERY)
			attach(r)
			dirty(r, "c", "stale")
			outage(r, "store_unavailable")
			advanceTo(r, 30)
			is(r.host.phase("c"), "active")
			outage(r, "")
			takeOver(r, dep)
			local saves = r.state.saves
			advanceTo(r, 60)
			is(r.host.phase("c"), "fenced", not r.host.markDirty("c", record("c", "stale")), true)
			is(not r.host.flush("c").ok, true, not r.host.detach("c").ok, true, r.state.saves, saves)
			is(savedQuests(r).kept.status, "active", savedQuests(r).stale, nil)
		end
	end)
	spec("checks the snapshot again when an uncertain reacquisition committed after a successor left", function(r)
		dirty(r, "c", "stale")
		outage(r, "store_unavailable")
		advanceTo(r, 30)
		r.state.leaseFailures, r.faults.acquireReason = 0, ""
		takeOver(r, true)
		r.faults.acquireReason, r.faults.acquireCommits = "store_unavailable", true
		advanceTo(r, 36)
		is(not r.faults.acquireCommits, true, storedLease(r).sessionId, "session")
		r.faults.acquireReason = ""
		advanceTo(r, 60)
		is(r.host.phase("c"), "fenced", savedQuests(r).kept.status, "active", savedQuests(r).stale, nil)
	end, RECOVERY)
	it("fences at once on a refusal outside the recovery reasons and by default", function()
		for _, opt in { true, false } do
			local r = rig(if opt then RECOVERY else nil)
			attach(r)
			outage(r, if opt then "character_retired" else "store_unavailable")
			advanceTo(r, 40)
			is(r.host.phase("c"), "fenced", r.faults.acquires, 2)
			outage(r, "")
			advanceTo(r, 200)
			is(r.host.phase("c"), "fenced", r.faults.acquires, 2)
		end
	end)
	spec("spaces reacquisition by the backoff however often writes arrive and stops at the limit", function(r)
		dirty(r)
		outage(r, "store_unavailable")
		advanceTo(r, 20.5)
		for _ = 1, 50 do
			r.host.markDirty("c", record("c", "q"))
			r.host.flush("c")
		end
		is(r.faults.acquires, 2)
		advanceTo(r, 400)
		is(r.host.phase("c"), "fenced", r.faults.acquires, 5, #r.due, 0)
		outage(r, "")
		advanceTo(r, 500)
		is(r.faults.acquires, 5)
	end, { reasons = { store_unavailable = true }, maxAttempts = 4 })
	it("rejects an invalid attempt limit", function()
		for _, n in { 0, 1.5, -1 } do
			ok(not pcall(rig, { reasons = {}, maxAttempts = n }, nil, nil))
		end
	end)
	it("refuses a renewal cadence that leaves no room for one retry inside the lease", function()
		for _, sec in { 19, 20 } do
			expect(function()
				rig(nil, nil, sec)
			end):toThrow("invalid quest renewal cadence")
		end
		rig(nil, nil, 18)
	end)
end
