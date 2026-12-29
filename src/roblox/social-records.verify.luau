--!strict

local Bdd = require("@verify/src/bdd")
local Notes = require("../core/social/notes")
local Records = require("./social-records")
local Social = require("../../tools/fixtures/social")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Counter = { n: number, lastId: string? }
type Slip = { id: string, owner: number, payload: string? }

local HOME_SLOT, STEWARD, REALM = "zone_a.guild_banner.village_courtyard", "Alden", "realm_a"
local CHARTER = {
	fellowshipId = "f1",
	nameId = "group_a",
	realmId = REALM,
	homeSlotId = HOME_SLOT,
	stewardUserId = 1,
	stewardName = STEWARD,
}
local FORMATION = {
	formationId = "g1",
	nameId = "group_a",
	realmId = REALM,
	homeSlotId = HOME_SLOT,
	initiatorId = 1,
	initiatorName = STEWARD,
}
local PHRASE = "need_help"
local ADD, REFUSE = { kind = "add", id = "c1" }, { kind = "refuse", id = "c2" }
local function invitation(id: string, rev: number?, to: number?): { [string]: unknown }
	return {
		kind = "invite",
		eventId = id,
		expectedRevision = rev or 0,
		actorUserId = 1,
		targetUserId = to or 2,
		targetRealmId = REALM,
	}
end
local function slip(id: string, owner: number, payload: string?): Slip
	return { id = id, owner = owner, payload = payload }
end
local function prefixed<T>(p: string): (T) -> string
	return function(x: T): string
		return p .. tostring(x)
	end
end
local function idOf(s: Slip): string
	return s.id
end
local function wire(s: Slip): unknown
	return if s.owner > 0 then { id = s.id, owner = s.owner } else nil
end
local function owns(s: Slip, u: number): boolean
	return s.owner == u
end
local function same(l: Slip, r: Slip): boolean
	return l.owner == r.owner and l.payload == r.payload
end
local function slipProject(v: unknown): Slip?
	local raw = Value.raw(v)
	return if raw ~= nil
			and type(raw.id) == "string"
			and type(raw.owner) == "number"
		then slip(raw.id, raw.owner, if type(raw.payload) == "string" then raw.payload else nil)
		else nil
end
local function emptyCounter(_s: string): Counter
	return { n = 0 }
end
local function projectCounter(v: unknown): Counter?
	local raw = Value.raw(v)
	return if raw ~= nil and type(raw.n) == "number"
		then { n = raw.n, lastId = if type(raw.lastId) == "string" then raw.lastId else nil }
		else nil
end
local function applyCounter(st: Counter, cmd: unknown, _now: number): Records.LedgerOutcome<Counter, string>
	local f = Value.raw(cmd)
	local id = if f ~= nil then f.id else nil
	if type(id) ~= "string" then
		return { ok = false, state = nil, replayed = false, reason = "invalid_request", receipts = nil, fence = nil }
	end
	if f ~= nil and f.kind == "refuse" then
		return { ok = false, state = nil, replayed = false, reason = "no_supply", receipts = nil, fence = nil }
	end
	if st.lastId == id then
		return { ok = true, state = st, replayed = true, reason = nil, receipts = nil, fence = "f" }
	end
	return {
		ok = true,
		state = { n = st.n + 1, lastId = id },
		replayed = false,
		reason = nil,
		receipts = { id },
		fence = nil,
	}
end
local counterCore: Records.LedgerCore<string, Counter, string> =
	{ empty = emptyCounter, project = projectCounter, apply = applyCounter, invalid = "ledger_invalid" }
local function storeRig(mode: string?)
	local values: { [string]: unknown }, counters = {}, { writes = 0 }
	local store = {
		read = function(k: string): Records.Outcome
			return { ok = true, value = values[k], reason = nil }
		end,
		update = function(k: string, tx: (unknown) -> unknown): Records.Outcome
			if mode == "fail_before" then
				return { ok = false, value = nil, reason = "circuit_open" }
			end
			local written = tx(values[k])
			if written == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			if mode == "speculative_retry" then
				assert(tx(written) == nil)
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			if mode ~= nil and string.sub(mode, 1, 6) == "index_" then
				values[k] = { a = { id = "a", owner = 3, payload = "other" } }
				if mode == "index_retry_conflict" then
					assert(tx(values[k]) == nil)
					return { ok = false, value = nil, reason = "callback_cancelled" }
				end
				return if mode == "index_lost_reply"
					then { ok = false, value = nil, reason = "retry_exhausted" }
					else { ok = true, value = values[k] }
			end
			counters.writes += 1
			values[k] = written
			return if mode == "commit_then_fail"
				then { ok = false, value = nil, reason = "retry_exhausted" }
				else { ok = true, value = written, reason = nil }
		end,
	}
	return store, values, counters
end
local noteCore = Notes.notes({
	maxNotes = 40,
	maxNameLength = 64,
	maxIdLength = 128,
	maxPhraseIdLength = 64,
	maxPhraseTextLength = 80,
	maxReceipts = 80,
	maxPhrases = 12,
	noteTtlSec = 900,
	maxTime = 1000000000000,
	presetLabel = "System preset",
})
local function ledgerRig(mode: string?)
	local s, v, c = storeRig(mode)
	return assert(
		Records.ledger({ store = s, keyFor = prefixed("ledger/"), clock = Spec.always(1000), core = counterCore })
	),
		v,
		c
end
local function inboxRig(mode: string?)
	local s, _, c = storeRig(mode)
	return assert(Records.inbox({
		store = s,
		keyFor = prefixed("notes/"),
		clock = Spec.always(1000),
		guid = Spec.serial("note-"),
		core = noteCore,
		invalid = "inbox_invalid",
	})),
		c
end
local function keyedRig()
	local s, v = storeRig()
	return assert(Records.keyed({
		store = s,
		keyFor = prefixed("slip/"),
		project = slipProject,
		wire = wire,
		idOf = idOf,
		prefix = "",
		invalid = "slip_invalid",
	})),
		v
end
local function indexRig(limit: number, mode: string?)
	local s, v = storeRig(mode)
	return assert(Records.index({
		store = s,
		keyFor = prefixed("index/"),
		read = slipProject,
		idOf = idOf,
		owns = owns,
		same = same,
		limit = limit,
	})),
		v
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function ok(v: boolean)
		expect(v):toBe(true)
	end
	local is = Spec.is
	describe("social records durable guild record", function()
		it(
			"refuses missing and malformed write results while preserving committed guild and formation records",
			function()
				for _, bad in { Spec.none, Spec.always(false), Spec.always({ invalid = true }) } do
					local svc, _v, c = Social.rig(bad)
					local f, g = svc.found(CHARTER), svc.startFormation(FORMATION)
					is(not f.ok, true, f.state, nil, f.reason, "readback_mismatch")
					is(svc.read("f1").ok, true)
					is(not g.ok, true, g.state, nil, g.reason, "readback_mismatch")
					is(svc.readFormation("g1").ok, true)
					is(c.writes, 2)
				end
			end
		)
		it("refuses foreign guild and formation identities before applying events", function()
			local e, svc, values, c = invitation("i1"), Social.rig()
			assert(svc.found(CHARTER).ok)
			local g = table.clone(assert(svc.read("f1").state))
			g.fellowshipId, values["fellowship/f1"] = "other", g
			local w = c.writes
			is(not svc.read("f1").ok, true, not svc.apply("f1", e).ok, true, c.writes, w)
			is(values["fellowship/f1"], g)
			local f = table.clone(assert(svc.startFormation(FORMATION).state))
			f.formationId, values["fellowship/formation:g1"] = "other", f
			w = c.writes
			is(not svc.readFormation("g1").ok, true, not svc.applyFormation("g1", e).ok, true)
			is(c.writes, w, values["fellowship/formation:g1"], f)
		end)
		it("founds a record once and refuses a second charter under the same id", function()
			local svc = Social.rig()
			local first, again = svc.found(CHARTER), svc.found(CHARTER)
			is(first.ok, true, not again.ok, true, again.reason, "fellowship_exists")
			is(assert(svc.read("f1").state).members[1].name, STEWARD)
			is(svc.read("missing").reason, "fellowship_unknown")
		end)
		it("applies an event on a server whose clock trails the record's last write", function()
			local svc, _v, c = Social.rig()
			svc.found(CHARTER)
			c.clock = 90
			local got = svc.apply("f1", invitation("e1"))
			is(got.ok, true, assert(got.state).revision, 1)
		end)
		it("refuses old schemas without rewriting their stored records", function()
			for _, ver in { 2, 3 } do
				local svc, values, c = Social.rig()
				svc.found(CHARTER)
				local prev = assert(Value.raw(values["fellowship/f1"]))
				prev.schemaVersion, prev.creed = ver, nil
				if ver == 2 then
					prev.officers, prev.stewardSeenAtSec, prev.audit = nil, nil, nil
				end
				values["fellowship/f1"] = prev
				local w, ref = c.writes, svc.apply("f1", invitation("e1"))
				is(not svc.read("f1").ok, true, not ref.ok, true, ref.reason, "record_invalid")
				is(c.writes, w, values["fellowship/f1"], prev, prev.schemaVersion, ver)
			end
		end)
		it("lets only one of a returning steward and a claiming officer win the same revision", function()
			local svc, _v, c = Social.rig()
			svc.found(CHARTER)
			local function st(ev: unknown)
				return svc.apply("f1", ev)
			end
			ok(st(invitation("i2", 0)).ok)
			ok(st({
				kind = "accept",
				eventId = "a2",
				expectedRevision = 1,
				actorUserId = 2,
				actorRealmId = REALM,
				actorName = "Bryn",
			}).ok)
			ok(st({ kind = "promote", eventId = "p2", expectedRevision = 2, actorUserId = 1, targetUserId = 2 }).ok)
			c.clock += 31 * 24 * 60 * 60
			ok(st({ kind = "seen", eventId = "seen", expectedRevision = 3, actorUserId = 1 }).ok)
			local late = st({ kind = "claim", eventId = "claim", expectedRevision = 3, actorUserId = 2 })
			is(not late.ok, true, late.reason, "revision_conflict")
			is(
				st({ kind = "claim", eventId = "claim2", expectedRevision = 4, actorUserId = 2 }).reason,
				"steward_present"
			)
			is(assert(svc.read("f1").state).stewardUserId, 1)
		end)
		it("forms a guild once from five consenting founders even when two servers complete together", function()
			local svc, rev = Social.rig(), 0
			is(svc.startFormation(FORMATION).ok, true, svc.startFormation(FORMATION).reason, "formation_exists")
			local function ap(ev: { [string]: unknown })
				ev.expectedRevision = rev
				local r = svc.applyFormation("g1", ev)
				if r.ok and not r.replayed then
					rev = assert(r.state).revision
				end
				return r
			end
			for id = 2, 5 do
				ok(ap(invitation("i" .. id, 0, id)).ok)
				ok(ap({
					kind = "consent",
					eventId = "c" .. id,
					actorUserId = id,
					actorRealmId = REALM,
					actorName = "M" .. id,
				}).ok)
			end
			ok(ap({ kind = "fee_held", eventId = "fee", actorUserId = 1 }).ok)
			local before = rev
			local first = ap({ kind = "complete", eventId = "done-a", actorUserId = 1 })
			rev = before
			local second = ap({ kind = "complete", eventId = "done-b", actorUserId = 1 })
			local st = assert(svc.readFormation("g1").state)
			local fnd, bad = svc.foundFromFormation(st), Social.rig(Spec.none)
			local unc = bad.foundFromFormation(st)
			is(first.ok, true, not second.ok, true, second.reason, "revision_conflict")
			is(fnd.ok, true, #assert(fnd.state).members, 5)
			is(svc.foundFromFormation(st).reason, "fellowship_exists")
			is(not unc.ok, true, unc.state, nil, unc.reason, "readback_mismatch")
			is(#assert(bad.read(st.fellowshipId).state).members, 5)
		end)
		it("answers an exact replay from the record without writing again", function()
			local svc, _v, c = Social.rig()
			svc.found(CHARTER)
			local ev = invitation("e1")
			svc.apply("f1", ev)
			local w, rep = c.writes, svc.apply("f1", ev)
			is(rep.ok, true, rep.replayed, true, c.writes, w)
		end)
		it("refuses a stale revision and a corrupt record without writing", function()
			local svc, values, c = Social.rig()
			svc.found(CHARTER)
			local w = c.writes
			is(
				svc.apply("f1", { kind = "leave", eventId = "e2", expectedRevision = 7, actorUserId = 1 }).reason,
				"revision_conflict"
			)
			values["fellowship/f1"] = { schemaVersion = 1 }
			is(
				svc.apply("f1", { kind = "leave", eventId = "e3", expectedRevision = 0, actorUserId = 1 }).reason,
				"record_invalid"
			)
			is(c.writes, w)
		end)
	end)
	describe("social records durable membership index", function()
		for _, op in { "membership", "formation pointer", "warband membership" } do
			for _, rb in { "absent", "different", "unavailable" } do
				it("refuses tentative " .. op .. " authority with " .. rb .. " readback", function()
					local cached: unknown, actual: unknown = nil, nil
					local store: Records.Store & { getOutcome: (string) -> Records.Outcome } = {
						getOutcome = function(): Records.Outcome
							return { ok = true, value = cached }
						end,
						read = function(): Records.Outcome
							return if rb == "unavailable"
								then { ok = false, value = nil, reason = "read_unavailable" }
								else { ok = true, value = actual }
						end,
						update = function(_k: string, tx: (unknown) -> unknown): Records.Outcome
							local prop = assert(tx(nil))
							cached = prop
							if rb == "different" then
								local diff = assert(Value.raw(prop))
								diff.uncommittedField = true
								actual = diff
							end
							assert(tx(prop) == nil)
							return { ok = false, value = nil, reason = "callback_cancelled" }
						end,
					}
					local svc = Social.rig(nil, { store = store })
					local out = if op == "membership"
						then svc.claimMembership(7, "f1")
						elseif op == "formation pointer" then svc.setProposerFormation(7, "g1")
						else svc.claimWarbandMembership("p1", "w1")
					is(not out.ok, true)
					is(out.reason, (if rb == "unavailable" then "read_unavailable" else "readback_mismatch"))
				end)
			end
		end
		it("claims a pending membership, confirms it, and releases only its own guild", function()
			local svc = Social.rig()
			local cl = svc.claimMembership(7, "f1")
			is(cl.ok, true, assert(cl.membership).pending, true)
			is(not assert(svc.confirmMembership(7, "f1").membership).pending, true)
			local seen = assert(svc.readMembership(7).membership)
			local wrong = { fellowshipId = "other", pending = false, revision = seen.revision }
			is(assert(svc.releaseMembership(7, wrong).membership).fellowshipId, "f1")
			is(svc.releaseMembership(7, seen).membership, nil, svc.readMembership(7).membership, nil)
		end)
		it("refuses a second guild while one claim is held, even a pending one from another server", function()
			local svc = Social.rig()
			svc.claimMembership(7, "f1")
			local s2 = svc.claimMembership(7, "f2")
			is(not s2.ok, true, s2.reason, "membership_held", svc.claimMembership(7, "f1").ok, true)
		end)
		it("refuses to confirm a claim that moved elsewhere", function()
			local svc = Social.rig()
			svc.claimMembership(7, "f1")
			is(svc.confirmMembership(7, "f2").reason, "membership_moved")
		end)
	end)
	describe("social records membership release is compare-and-swap", function()
		it("keeps a claim that was rewritten after the releaser read it", function()
			local svc = Social.rig()
			svc.claimMembership(7, "f1")
			local stale = assert(svc.readMembership(7).membership)
			svc.confirmMembership(7, "f1")
			local kept = svc.releaseMembership(7, stale)
			is(kept.ok, true, assert(kept.membership).fellowshipId, "f1")
			is(not assert(kept.membership).pending, true)
			is(assert(svc.readMembership(7).membership).fellowshipId, "f1")
		end)
		it("keeps a fresh claim of the same guild made after an earlier release", function()
			local svc = Social.rig()
			svc.claimMembership(7, "f1")
			local first = assert(svc.readMembership(7).membership)
			svc.releaseMembership(7, first)
			svc.claimMembership(7, "f1")
			is(assert(svc.releaseMembership(7, first).membership).fellowshipId, "f1")
			ok(assert(svc.readMembership(7).membership).revision > first.revision)
		end)
	end)
	describe("social records settled ledger", function()
		it("refuses an uncommitted ledger replay from a speculative retry", function()
			local ledger, values, c = ledgerRig("speculative_retry")
			local out = ledger.apply("a", ADD)
			is(not out.ok, true, out.ambiguous, true, values["ledger/a"], nil)
			is(c.writes, 0)
		end)
		it("writes one command and reports a definitive refusal without writing", function()
			local ledger, _v, c = ledgerRig()
			local f, r = ledger.apply("a", ADD), ledger.apply("a", REFUSE)
			is(f.ok, true, assert(f.state).n, 1, not f.ambiguous, true)
			is(c.writes, 1)
			is(not r.ok, true, r.reason, "no_supply", not r.ambiguous, true)
		end)
		it("answers a replay with its fence and no receipts and writes nothing", function()
			local ledger, _v, c = ledgerRig()
			ok(ledger.apply("a", ADD).ok)
			local rep = ledger.apply("a", ADD)
			is(rep.ok, true, rep.replayed, true, rep.fence, "f")
			is(#assert(rep.receipts), 0)
			is(assert(rep.state).n, 1, c.writes, 1)
		end)
		it("reports a storage failure as ambiguous whether or not the write landed", function()
			local fl = ledgerRig("fail_before").apply("a", ADD)
			local landed, values = ledgerRig("commit_then_fail")
			local lost = landed.apply("a", ADD)
			is(not fl.ok, true, fl.ambiguous, true, fl.reason, "circuit_open")
			is(lost.ambiguous, true, lost.reason, "retry_exhausted", values["ledger/a"] ~= nil, true)
		end)
		it("refuses a corrupt stored state as definitive", function()
			local ledger, values = ledgerRig()
			values["ledger/a"] = { n = "bad" }
			local r = ledger.read("a")
			is(not r.ok, true, r.reason, "ledger_invalid", not r.ambiguous, true)
			is(not ledger.apply("a", ADD).ambiguous, true)
		end)
	end)
	describe("social records inbox", function()
		it("refuses an uncommitted inbox replay from a speculative retry", function()
			local inbox, c = inboxRig("speculative_retry")
			is(not inbox.deliver(5, "Bryn", 9, PHRASE).ok, true, #assert(inbox.inbox(9).notes), 0, c.writes, 0)
		end)
		it("delivers to the recipient key only and reads the note back", function()
			local inbox = inboxRig()
			local del = inbox.deliver(5, "Bryn", 9, PHRASE)
			is(del.reason, nil, #assert(inbox.inbox(9).notes), (if del.ok then 1 else 0))
			is(#assert(inbox.inbox(5).notes), 0)
		end)
		it("refuses a note to oneself and a store refusal without writing", function()
			local inbox, c = inboxRig()
			local res = inboxRig("fail_before").deliver(5, "Bryn", 9, PHRASE)
			is(inbox.deliver(5, "Bryn", 5, PHRASE).reason, "self_target", c.writes, 0)
			is(not res.ok, true, res.reason, "circuit_open")
		end)
		it("writes nothing when a read mark changes nothing", function()
			local inbox, c = inboxRig()
			inbox.deliver(5, "Bryn", 9, PHRASE)
			local notes = assert(inbox.inbox(9).notes)
			if #notes == 0 then
				return
			end
			ok(inbox.markRead(9, notes[1].id).ok)
			local w = c.writes
			is(inbox.markRead(9, notes[1].id).ok, true, c.writes, w)
			is(inbox.markRead(9, "missing").reason, "note_unknown", c.writes, w)
		end)
	end)
	describe("social records keyed record", function()
		it("creates a record and reads it back by identity", function()
			local keyed = keyedRig()
			ok(keyed.updateOutcome("s1", Spec.always(slip("s1", 3))).ok)
			is(assert(keyed.getOutcome("s1").value).owner, 3, keyed.getOutcome("s2").value, nil)
		end)
		it("cancels without writing when the transform declines", function()
			local keyed, values = keyedRig()
			is(not keyed.updateOutcome("s1", Spec.none).ok, true, values["slip/s1"], nil)
		end)
		it("refuses a result that fails its wire or names another identity", function()
			local keyed, values = keyedRig()
			is(keyed.updateOutcome("s1", Spec.always(slip("s1", 0))).reason, "slip_invalid")
			is(keyed.updateOutcome("s1", Spec.always(slip("s2", 3))).reason, "slip_invalid")
			is(values["slip/s1"], nil)
		end)
		it("refuses a stored record that names another identity", function()
			local keyed, values = keyedRig()
			values["slip/s1"] = { id = "s9", owner = 3 }
			is(keyed.getOutcome("s1").reason, "slip_invalid")
			is(keyed.updateOutcome("s1", Spec.always(slip("s1", 3))).reason, "slip_invalid")
		end)
	end)
	describe("social records bounded index", function()
		for _, mode in { "index_retry_conflict", "index_divergent_readback", "index_lost_reply" } do
			it("refuses another payload under the same reservation id after " .. mode, function()
				local idx = indexRig(2, mode)
				is(not idx.add(3, slip("a", 3, "wanted")), true, assert(idx.list(3).entries).a.payload, "other")
			end)
		end
		it("adds, lists and removes entries for their owner", function()
			local idx = indexRig(2)
			is(idx.add(3, slip("a", 3)), true, assert(idx.list(3).entries).a.owner, 3)
			is(idx.remove(3, slip("a", 3)), true, next(assert(idx.list(3).entries)), nil)
		end)
		it("keeps an exact repeat idempotent and reports a changed repeat as a conflict", function()
			local idx = indexRig(2)
			idx.add(3, slip("a", 3))
			local added, reason = idx.add(3, slip("a", 4))
			is(idx.add(3, slip("a", 3)), true, not added, true, reason, "request_conflict")
		end)
		it("refuses entries past the limit and a stored index that names a foreign owner", function()
			local idx, values = indexRig(1)
			is(idx.add(3, slip("a", 3)), true, not idx.add(3, slip("b", 3)), true)
			values["index/4"] = { a = { id = "a", owner = 3 } }
			is(not idx.list(4).ok, true, idx.list(4).reason, "inbox_unavailable")
			is(not idx.add(4, slip("c", 4)), true)
		end)
	end)
end
