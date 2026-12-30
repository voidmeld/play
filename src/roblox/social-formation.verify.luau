--!strict

local Bdd = require("@verify/src/bdd")
local Scene = require("./internal/specs/formation-scene")
local SocialHost = require("./social-host")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type S = Scene.World

local rig, inviters, charter, pointer, membership =
	Scene.rig, Scene.inviters, Scene.charter, Scene.pointer, Scene.membership
local no, incoming, forming, failKey, settled = Scene.no, Scene.incoming, Scene.forming, Scene.failKey, Scene.settled
local CHARTER_KEY, FELLOWSHIP_KEY = "fellowship/formation:event-1", "fellowship/fellowship:event-1"
local EMPTY = { active = false, incoming = false, feeCopper = 7 }
local OK_EMPTY = { ok = true, state = nil, replayed = false, reason = nil }
local HELD, REFUNDED, COMMITTED =
	{ "hold 1 event-1" }, { "hold 1 event-1", "refund 1 event-1" }, { "hold 1 event-1", "commit 1 event-1" }
local FOUNDED = { "fellowship:event-1" }
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function ok(v: boolean)
		expect(v):toBe(true)
	end
	local is, eq = Spec.is, Spec.equal
	local function spec(title: string, mode: string, fn: (S) -> (), founders: number?)
		it(title, function()
			local s = rig(founders)
			if mode ~= "" then
				assert(s.service.start(1, "group_a").ok)
			end
			if mode == "o" or mode == "c" or mode == "o4" or mode == "c4" then
				assert(s.service.invite(1, 2).ok)
			end
			if mode == "o4" or mode == "c4" then
				assert(s.service.invite(1, 4).ok)
			end
			if mode == "c" or mode == "c4" then
				assert(s.service.answer(2, "consent").ok)
			end
			fn(s)
		end)
	end
	describe("formation host start", function()
		spec("cancels the charter and refunds at once when the fee mark is refused", "", function(s)
			failKey(s, CHARTER_KEY, 2)
			eq(s.service.start(1, "group_a"), no("store_unavailable"))
			eq(s.ledger, REFUNDED)
			eq(s.service.projection(1), EMPTY)
			is(s.balances[1], 50, pointer(s, 1), nil, charter(s).phase, "cancelled")
			is(charter(s).feeState, "none")
			local ret = settled(s.service.start(1, "group_b"))
			is(ret.feeState, "held", s.balances[1], 43)
		end)
		spec("opens the charter when the fee mark landed and only its answer was lost", "", function(s)
			s.faults.lost = function(k: string, n: number): boolean
				return k == CHARTER_KEY and n == 2
			end
			local st = settled(s.service.start(1, "group_a"))
			eq(s.ledger, HELD)
			is(st.phase, "forming", st.feeState, "held", s.balances[1], 43)
			is(s.service.invite(1, 2).ok, true, s.service.answer(2, "consent").ok, true)
			is(s.service.answer(1, "withdraw").ok, true, s.balances[1], 50)
		end)
		spec("keeps the refusal and the hold when the fee mark fails and the charter cannot be read", "", function(s)
			failKey(s, CHARTER_KEY, 2, CHARTER_KEY)
			eq(s.service.start(1, "group_a"), no("store_unavailable"))
			eq(s.ledger, HELD)
			s.unreadable[CHARTER_KEY], s.faults.before = nil, nil
			eq(s.service.start(1, "group_b"), no("formation_active"))
			is(s.service.answer(1, "withdraw").ok, true, s.balances[1], 50)
		end)
	end)
	describe("formation host invitations", function()
		spec("refuses a target in the realm whose display name is unavailable by that reason", "s", function(s)
			eq(s.service.invite(1, 7), no("name_unavailable"))
			eq(s.service.projection(7), EMPTY)
			s.users.names[7] = "Seven"
			ok(s.service.invite(1, 7).ok)
		end)
		spec("invites until the second before expiry", "s", function(s)
			s.counters.clock = 699
			is(s.service.invite(1, 2).ok, true, s.balances[1], 43)
			eq(s.service.projection(2), incoming("event-1", "group_a", "One"))
		end)
		spec("refuses an invitation at expiry, records no invitation and refunds the fee at once", "s", function(s)
			s.counters.clock = 700
			eq(s.service.invite(1, 2), no("formation_expired"))
			eq(s.ledger, REFUNDED)
			eq({ s.service.projection(1), s.service.projection(2) }, { EMPTY, EMPTY })
			eq(s.service.answer(2, "consent"), no("invite_unknown"))
			eq(s.service.settle(1), OK_EMPTY)
			eq(s.ledger, REFUNDED)
			is(s.balances[1], 50, pointer(s, 1), nil, charter(s).feeState, "refunded")
			is(s.service.start(1, "group_b").ok, true)
		end)
	end)
	describe("formation host answers", function()
		spec("refuses consent without a display name as name_unavailable and keeps the invitation", "o", function(s)
			s.users.names[2] = nil
			eq(s.service.answer(2, "consent"), no("name_unavailable"))
			s.users.names[2] = "Two"
			ok(s.service.answer(2, "consent").ok)
		end)
		spec(
			"refuses consent from a user who joined a fellowship after the invitation as already_member",
			"o",
			function(s)
				assert(
					s.service.start(2, "group_b").ok and s.service.invite(2, 4).ok and s.service.answer(4, "consent").ok
				)
				assert(s.service.complete(2).ok)
				eq(s.service.answer(2, "consent"), no("already_member"))
				s.users.names[2] = nil
				eq(s.service.answer(2, "consent"), no("name_unavailable"))
				is(s.balances[1], 43)
			end
		)
		spec(
			"refuses consent after a founder blocked the invited user and keeps the invitation and the hold",
			"o",
			function(s)
				s.users.blocked[1] = { 2 }
				eq(s.service.answer(2, "consent"), no("blocked"))
				eq(
					{ charter(s).invited, charter(s).founders, s.ledger },
					{ { 2 }, { { userId = 1, name = "One" } }, HELD }
				)
				eq(s.service.projection(2), incoming("event-1", "group_a", "One"))
				s.users.blocked[1] = nil
				ok(s.service.answer(2, "consent").ok)
			end
		)
		spec("refuses consent after the invited user blocked a founder and still lets them decline", "o", function(s)
			s.users.blocked[2] = { 1 }
			eq(s.service.answer(2, "consent"), no("blocked"))
			is(s.service.answer(2, "decline").ok, true, s.balances[1], 50)
		end)
		spec("consents as the last release did when the proposer moved realm or cannot be read", "o", function(m)
			m.users.realms[1] = "realm_b"
			eq(m.service.invite(1, 4), no("admission_denied"))
			local a = rig()
			assert(a.service.start(1, "group_a").ok and a.service.invite(1, 2).ok)
			a.users.unread[1], a.users.blocked[1] = true, { 2 }
			is(m.service.answer(2, "consent").ok, true, a.service.answer(2, "consent").ok, true)
		end)
		spec(
			"names the proposer at consent, or a founder it can read when it cannot read the proposer",
			"o4",
			function(s)
				table.clear(inviters)
				assert(s.service.answer(2, "consent").ok)
				eq(inviters, { 1 })
				s.users.blocked[2] = { 4 }
				eq(s.service.answer(4, "consent"), no("blocked"))
				eq(inviters, { 1, 1 })
				s.users.unread[1] = true
				eq(s.service.answer(4, "consent"), no("blocked"))
				eq(inviters, { 1, 1, 2 })
				s.users.unread[2] = true
				ok(s.service.answer(4, "consent").ok)
				eq(inviters, { 1, 1, 2 })
			end,
			3
		)
		spec("fails closed at consent when it can read a founder but not the consenting user", "o", function(s)
			s.users.unread[2] = true
			eq(s.service.answer(2, "consent"), no("relations_missing"))
			s.users.unread[2] = nil
			ok(s.service.answer(2, "consent").ok)
		end)
		spec(
			"refuses consent by a user moderation denies or who blocked a founder when no founder can be read",
			"o",
			function(s)
				s.users.unread[1], s.users.ineligible[2] = true, true
				eq(s.service.answer(2, "consent"), no("moderation_denied"))
				eq({ charter(s).invited, charter(s).founders }, { { 2 }, { { userId = 1, name = "One" } } })
				ok(not s.service.complete(1).ok)
				s.users.ineligible[2], s.users.blocked[2] = nil, { 1 }
				eq(s.service.answer(2, "consent"), no("blocked"))
				eq(charter(s).invited, { 2 })
				s.users.blocked[2] = { 9 }
				ok(s.service.answer(2, "consent").ok)
				local proposer, unreadable, detached = rig(3), rig(), rig()
				assert(
					proposer.service.start(1, "group_a").ok
						and proposer.service.invite(1, 2).ok
						and proposer.service.invite(1, 4).ok
						and proposer.service.answer(2, "consent").ok
				)
				proposer.users.unread[2], proposer.users.blocked[4] = true, { 2 }
				eq(proposer.service.answer(4, "consent"), no("blocked"))
				proposer.users.blocked[4] = nil
				ok(proposer.service.answer(4, "consent").ok)
				assert(unreadable.service.start(1, "group_a").ok and unreadable.service.invite(1, 2).ok)
				unreadable.users.unread[1], unreadable.users.unread[2], unreadable.users.ineligible[2] =
					true, true, true
				eq(unreadable.service.answer(2, "consent"), no("relations_missing"))
				eq({ charter(unreadable).invited, unreadable.ledger }, { { 2 }, HELD })
				unreadable.users.unread[2] = nil
				eq(unreadable.service.answer(2, "consent"), no("moderation_denied"))
				unreadable.users.ineligible[2] = nil
				assert(detached.service.start(1, "group_a").ok and detached.service.invite(1, 2).ok)
				detached.deps.relationsFor = nil
				is(unreadable.service.answer(2, "consent").ok, true, detached.service.answer(2, "consent").ok, true)
			end
		)
		spec("refuses an invitation to a user whose own lists name a founder it cannot read", "c", function(s)
			s.users.unread[2], s.users.blocked[4] = true, { 2 }
			eq(s.service.invite(1, 4), no("blocked"))
			eq(charter(s).invited, {})
			s.users.blocked[4] = { 9 }
			ok(s.service.invite(1, 4).ok)
		end, 3)
		spec("keeps the formation rules' reason for a consent already recorded, blocked or not", "s", function(s)
			local iv = settled(s.service.invite(1, 2))
			local ev = {
				kind = "consent",
				eventId = "elsewhere",
				expectedRevision = iv.revision,
				actorUserId = 2,
				actorRealmId = "realm_a",
				actorName = "Two",
			}
			assert(s.records.applyFormation("event-1", ev).ok)
			is(s.service.answer(2, "consent").reason, "already_consented")
			s.users.blocked[1] = { 2 }
			is(s.service.answer(2, "consent").reason, "already_consented")
		end)
		spec("keeps realm_mismatch for a consenting user who moved realm, blocked or not", "o", function(s)
			s.users.realms[2], s.users.blocked[1] = "realm_b", { 2 }
			is(s.service.answer(2, "consent").reason, "realm_mismatch")
		end)
		spec("refuses consent at expiry, makes no founder and refunds the proposer at once", "o", function(s)
			s.counters.clock = 700
			eq(s.service.answer(2, "consent"), no("formation_expired"))
			eq({ s.ledger, s.service.projection(2) }, { REFUNDED, EMPTY })
			eq(
				{ s.service.answer(2, "withdraw"), s.service.answer(2, "consent") },
				{ no("invite_unknown"), no("invite_unknown") }
			)
			is(s.balances[1], 50, pointer(s, 1), nil)
		end)
		it("answers a decline or a withdrawal at expiry with the cancelled, refunded charter", function()
			for _, a in { { u = 2, k = "decline" }, { u = 1, k = "withdraw" } } do
				local s = rig()
				assert(s.service.start(1, "group_a").ok and s.service.invite(1, 2).ok)
				s.counters.clock = 700
				local e = settled(s.service.answer(a.u, a.k))
				is(e.phase, "cancelled", e.feeState, "refunded", s.balances[1], 50)
				is(pointer(s, 1), nil)
			end
		end)
		spec("cancels the charter on a decline, refunds the fee once and frees the proposer", "o", function(s)
			local d = settled(s.service.answer(2, "decline"))
			eq(
				{ s.ledger, s.service.projection(1), s.service.projection(2), s.service.settle(1) },
				{ REFUNDED, EMPTY, EMPTY, OK_EMPTY }
			)
			is(d.phase, "cancelled", d.feeState, "refunded", d.formationId, "event-1")
			is(s.balances[1], 50, pointer(s, 1), nil, s.service.start(1, "group_b").ok, true)
		end)
		it("cancels and refunds when a consenting founder or the proposer withdraws", function()
			for _, leaver in { 1, 2 } do
				local s = rig()
				assert(
					s.service.start(1, "group_a").ok and s.service.invite(1, 2).ok and s.service.answer(2, "consent").ok
				)
				local w = settled(s.service.answer(leaver, "withdraw"))
				is(w.phase, "cancelled", w.feeState, "refunded", s.balances[1], 50)
				is(pointer(s, 1), nil)
				eq(s.service.complete(1), no("formation_unknown"))
			end
		end)
		spec("keeps the invitation and the hold when a decline cannot be recorded", "o", function(s)
			failKey(s, CHARTER_KEY)
			eq(s.service.answer(2, "decline"), no("store_unavailable"))
			eq(s.service.projection(2), incoming("event-1", "group_a", "One"))
			is(s.balances[1], 43)
		end)
		spec("lets the proposer withdraw on a host that never saw the charter start", "s", function(s)
			local o = s.serviceFor(SocialHost.fellowships(s.records))
			eq(o.answer(2, "withdraw"), no("invite_unknown"))
			local w = settled(o.answer(1, "withdraw"))
			eq(s.ledger, REFUNDED)
			is(w.phase, "cancelled", s.balances[1], 50, pointer(s, 1), nil)
		end)
		spec("keeps a founder's own charter when they decline another charter's invitation", "c", function(s)
			assert(s.service.start(4, "group_b").ok and s.service.invite(4, 2).ok)
			local d = settled(s.service.answer(2, "decline"))
			eq(s.service.projection(2), forming("event-1", "group_a", 1, "One"))
			is(d.formationId, "event-5", s.balances[4], 50, s.service.answer(2, "withdraw").ok, true)
			is(s.balances[1], 50)
		end)
		spec("keeps another charter's invitation when the invited founder withdraws from their own", "c", function(s)
			assert(s.service.start(4, "group_b").ok and s.service.invite(4, 2).ok)
			local w = settled(s.service.answer(2, "withdraw"))
			eq(s.service.projection(2), incoming("event-5", "group_b", "Four"))
			is(w.formationId, "event-1", s.balances[1], 50, s.service.answer(2, "consent").ok, true)
		end)
		spec("leaves a founder's newer charter in view when an older charter of theirs settles", "c", function(s)
			assert(s.service.start(4, "group_b").ok and s.service.invite(4, 2).ok and s.service.answer(2, "consent").ok)
			assert(s.service.answer(1, "withdraw").ok)
			eq(s.service.projection(2), forming("event-5", "group_b", 4, "Four"))
		end)
	end)
	describe("formation host completion", function()
		spec("founds the fellowship, adopts every founder, commits the fee and notifies once", "c", function(s)
			local c = s.service.complete(1)
			assert(c.ok and c.state ~= nil)
			eq({ s.notified, s.ledger }, { FOUNDED, COMMITTED })
			is(c.fellowshipId, FOUNDED[1], c.founderUserId, nil, c.state.phase, "completed")
			is(c.state.feeState, "consumed")
			for _, u in { 1, 2 } do
				local m = assert(s.host.cachedMembership(u))
				is(m.fellowshipId, FOUNDED[1], not m.pending, true)
			end
			is(pointer(s, 1), nil)
			eq({ s.service.complete(1), s.notified }, { no("formation_unknown"), FOUNDED })
		end)
		spec("names the unavailable founder, releases earlier claims and keeps the charter forming", "c", function(s)
			local els = s.records.claimMembership(2, "fellowship:elsewhere")
			assert(els.ok and els.membership ~= nil)
			eq(
				s.service.complete(1),
				{ ok = false, state = nil, replayed = false, reason = "founder_unavailable", founderUserId = 2 }
			)
			eq({ s.notified, s.ledger }, { {}, HELD })
			is(membership(s, 1), nil, pointer(s, 1), "event-1", charter(s).phase, "forming")
			is(charter(s).feeState, "held")
			assert(s.records.releaseMembership(2, els.membership).ok)
			local ret = s.service.complete(1)
			is(ret.ok, true, ret.fellowshipId, FOUNDED[1])
		end)
		spec("names the first unavailable founder and releases nothing it did not claim", "c", function(s)
			assert(s.records.claimMembership(1, "fellowship:elsewhere").ok)
			local r = s.service.complete(1)
			is(r.reason, "founder_unavailable", r.founderUserId, 1)
			is(assert(membership(s, 1)).fellowshipId, "fellowship:elsewhere", membership(s, 2), nil)
		end)
		spec("leaves a membership a founder gained elsewhere while a later founder's claim failed", "c", function(s)
			s.faults.before = function(k: string): string?
				if k ~= "member/2" then
					return nil
				end
				s.faults.before = nil
				local c = assert(membership(s, 1))
				assert(c.fellowshipId == FOUNDED[1] and c.pending)
				assert(s.records.releaseMembership(1, c).ok and s.records.claimMembership(1, "fellowship:elsewhere").ok)
				return "store_unavailable"
			end
			local r = s.service.complete(1)
			is(r.reason, "founder_unavailable", r.founderUserId, 2)
			is(assert(membership(s, 1)).fellowshipId, "fellowship:elsewhere")
		end)
		spec("refuses completion at expiry, releases every claim and refunds the fee at once", "c", function(s)
			s.counters.clock = 700
			eq(s.service.complete(1), no("formation_expired"))
			eq(
				{ s.ledger, s.notified, s.service.projection(2), s.service.complete(1) },
				{ REFUNDED, {}, EMPTY, no("formation_unknown") }
			)
			is(membership(s, 1), nil, membership(s, 2), nil, s.balances[1], 50)
			is(pointer(s, 1), nil)
		end)
		spec("releases every claim when the charter changed under the completion", "c", function(s)
			local rev = charter(s).revision
			s.faults.before = function(k: string): string?
				if k == CHARTER_KEY then
					s.faults.before = nil
					local ev = { kind = "withdraw", eventId = "elsewhere-1", expectedRevision = rev, actorUserId = 2 }
					assert(s.records.applyFormation("event-1", ev).ok)
				end
				return nil
			end
			eq(
				{ s.service.complete(1), s.notified, s.service.complete(1) },
				{ no("revision_conflict"), {}, no("formation_closed") }
			)
			is(membership(s, 1), nil, membership(s, 2), nil, s.service.settle(1).ok, true)
			is(s.balances[1], 50)
		end)
		spec("keeps the claims for a retry when the completion fails and the charter cannot be read", "c", function(s)
			failKey(s, CHARTER_KEY, nil, CHARTER_KEY)
			eq(s.service.complete(1), no("store_unavailable"))
			for _, u in { 1, 2 } do
				local c = assert(membership(s, u))
				is(c.fellowshipId, FOUNDED[1], c.pending, true)
			end
			s.faults.before, s.unreadable[CHARTER_KEY] = nil, nil
			ok(s.service.complete(1).ok)
			eq(s.notified, FOUNDED)
		end)
		spec("founds the fellowship when the completion landed and only its answer was lost", "c", function(s)
			s.faults.lost = function(k: string): boolean
				if k == CHARTER_KEY then
					s.faults.lost = nil
					return true
				end
				return false
			end
			local c = s.service.complete(1)
			assert(c.ok and c.state ~= nil)
			eq({ s.notified, s.ledger }, { FOUNDED, COMMITTED })
			is(c.fellowshipId, FOUNDED[1], c.state.phase, "completed")
			is(not assert(s.host.cachedMembership(2)).pending, true)
		end)
		spec("claims again for a founder whose claim was released before a retried completion", "c", function(s)
			failKey(s, FELLOWSHIP_KEY)
			eq({ s.service.complete(1), s.notified }, { no("store_unavailable"), {} })
			is(s.host.settle(2), nil, membership(s, 2), nil)
			s.faults.before = nil
			ok(s.service.complete(1).ok)
			for _, u in { 1, 2 } do
				local m, st = assert(s.host.cachedMembership(u)), assert(membership(s, u))
				is(m.fellowshipId, FOUNDED[1], not m.pending, true, not st.pending, true)
			end
		end)
	end)
	describe("formation host settlement", function()
		spec("keeps a charter forming until its expiry second, then cancels and refunds it", "s", function(s)
			s.counters.clock = 699
			local e = settled(s.service.settle(1))
			is(e.phase, "forming", s.balances[1], 43)
			s.counters.clock = 700
			local sw = settled(s.service.settle(1))
			eq({ s.ledger, s.service.settle(1), s.ledger }, { REFUNDED, OK_EMPTY, REFUNDED })
			is(sw.phase, "cancelled", sw.feeState, "refunded", s.balances[1], 50)
			is(pointer(s, 1), nil)
		end)
		spec(
			"commits no fee and keeps the pointer while the fellowship cannot be written, then founds it",
			"c",
			function(s)
				failKey(s, FELLOWSHIP_KEY)
				eq(
					{ s.service.complete(1), s.service.settle(1), s.ledger },
					{ no("store_unavailable"), no("store_unavailable"), HELD }
				)
				eq({ s.service.start(1, "group_b"), s.notified }, { no("formation_settling"), {} })
				is(pointer(s, 1), "event-1", membership(s, 1), nil)
				s.faults.before = nil
				local st = settled(s.service.settle(1))
				eq({ s.ledger, s.notified }, { COMMITTED, FOUNDED })
				is(st.phase, "completed", s.records.read(FOUNDED[1]).ok, true, pointer(s, 1), nil)
				for _, u in { 1, 2 } do
					local m, a = assert(membership(s, u)), assert(s.host.cachedMembership(u))
					is(m.fellowshipId, FOUNDED[1], not m.pending, true, not a.pending, true)
				end
				eq({ s.service.settle(1), s.notified }, { OK_EMPTY, FOUNDED })
			end
		)
		spec("commits no fee while it cannot read whether the fellowship exists", "c", function(s)
			failKey(s, FELLOWSHIP_KEY)
			eq(s.service.complete(1), no("store_unavailable"))
			s.faults.before, s.unreadable[FELLOWSHIP_KEY] = nil, true
			eq({ s.service.settle(1), s.ledger }, { no("store_unavailable"), HELD })
			is(pointer(s, 1), "event-1")
			s.unreadable[FELLOWSHIP_KEY] = nil
			is(s.service.settle(1).ok, true, s.records.read(FOUNDED[1]).ok, true, pointer(s, 1), nil)
			eq(s.ledger, COMMITTED)
		end)
		spec("settles a completed charter whose fellowship was founded elsewhere meanwhile", "c", function(s)
			failKey(s, FELLOWSHIP_KEY)
			eq(s.service.complete(1), no("store_unavailable"))
			s.faults.before = function(k: string): string?
				if k == FELLOWSHIP_KEY then
					s.faults.before = nil
					assert(s.records.foundFromFormation(charter(s)).ok)
				end
				return nil
			end
			is(s.service.settle(1).ok, true, pointer(s, 1), nil)
			eq(s.ledger, COMMITTED)
		end)
		spec("keeps the proposer pointer until the refund is recorded on the charter", "s", function(s)
			s.counters.clock = 700
			failKey(s, CHARTER_KEY, 4)
			local sw = settled(s.service.settle(1))
			is(sw.phase, "cancelled", sw.feeState, "held", s.balances[1], 50)
			is(pointer(s, 1), "event-1")
			s.faults.before = nil
			local st = settled(s.service.settle(1))
			is(st.feeState, "refunded", s.balances[1], 50, pointer(s, 1), nil)
		end)
	end)
end
