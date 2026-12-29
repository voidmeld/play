--!strict
local Bdd = require("@verify/src/bdd")
local Membership = require("./membership")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")
type Operation = (unknown, unknown) -> (Membership.Result?, string?)
type Command = { operation: Operation, request: unknown }

local function configured(maxMembers: number)
	return Membership.membership({
		maxMembers = maxMembers,
		minimumPartyMembers = 2,
		disconnectGraceSec = 30,
		leaderSuccessionSec = 10,
		leaderTransferTtlSec = 5,
		inviteTtlSec = 10,
		maxText = 128,
		maxAt = 100000,
		realms = { realm = true, other = true },
		defaultLootMode = "need_greed",
	})
end
local Core = configured(3)
local function invitation(accountId: string, invitedBy: string, at: number, realmId: string?, grouped: boolean?)
	return {
		accountId = accountId,
		invitedBy = invitedBy,
		targetRealmId = realmId or "realm",
		targetGrouped = grouped == true,
		at = at,
	}
end
local function open(): Membership.State
	local result =
		assert(Core.open({ partyId = "party", realmId = "realm", founderId = "a", founderCharacterId = "ca", at = 0 }))
	return result.state
end
local function invite(state: Membership.State, accountId: string, at: number): Membership.State
	return assert(Core.invite(state, invitation(accountId, "a", at))).state
end
local function accept(state: Membership.State, accountId: string, at: number): Membership.State
	local result = assert(
		Core.accept(state, { accountId = accountId, characterId = "c" .. accountId, accepterGrouped = false, at = at })
	)
	return result.state
end
local function grown(members: { string }, core: Membership.Core?): Membership.State
	local system = core or Core
	local state = assert(system.open({ partyId = "party", realmId = "realm", founderId = members[1], at = 0 })).state
	for index = 2, #members do
		local id = members[index]
		state = assert(system.invite(state, invitation(id, state.leaderId, index * 2))).state
		state = assert(
			system.accept(
				state,
				{ accountId = id, characterId = "c" .. id, accepterGrouped = false, at = index * 2 + 1 }
			)
		).state
	end
	return state
end
local function ids(state: Membership.State): { string }
	local result = {}
	for _, member in state.members do
		table.insert(result, member.accountId)
	end
	return result
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function refuses(expected: string, result: Membership.Result?, reason: string?)
		Spec.is(result, nil, reason, expected)
	end
	describe("party membership", function()
		it("reserves invitation capacity and admits only the named same-realm recipient", function()
			local state = invite(invite(open(), "b", 1), "c", 1)
			refuses("party_full", Core.invite(state, invitation("d", "a", 2)))
			state = accept(state, "b", 2)
			Spec.is(#state.members, 2, #state.invites, 1)
			local unauthorized = Core.invite(state, invitation("d", "b", 3))
			expect(unauthorized):toBeNil()
			refuses("realm_mismatch", Core.invite(open(), invitation("b", "a", 1, "other")))
		end)
		it(
			"keeps the absent seat while transferring leadership and does not restore an old leader on return",
			function()
				local state = accept(invite(open(), "b", 1), "b", 2)
				local absent = assert(Core.markAbsent(state, { accountId = "a", at = 3 }))
				local repeated = assert(Core.markAbsent(absent.state, { accountId = "a", at = 7 }))
				expect(repeated.state.members[1].absentSince):toBe(3)
				local swept = assert(Core.sweep(repeated.state, { at = 13 }))
				Spec.is(swept.state.leaderId, "b", #swept.state.members, 2)
				local returned = assert(Core.markPresent(swept.state, { accountId = "a", characterId = "ca", at = 14 }))
				expect(returned.state.leaderId):toBe("b")
				refuses("time_regressed", Core.sweep(returned.state, { at = 12 }))
			end
		)
		it("requires the transfer recipient and preserves a disband tombstone against late intents", function()
			local state = accept(invite(open(), "b", 1), "b", 2)
			local proposed = assert(Core.transferLeader(state, { accountId = "b", by = "a", at = 3 }))
			local wrong = Core.acceptLeaderTransfer(proposed.state, { accountId = "a", at = 4 })
			expect(wrong):toBeNil()
			local accepted = assert(Core.acceptLeaderTransfer(proposed.state, { accountId = "b", at = 4 }))
			expect(accepted.state.leaderId):toBe("b")
			local left = assert(Core.leave(accepted.state, { accountId = "b", at = 5 }))
			expect(left.state.disbandedAt):toBe(5)
			refuses("party_disbanded", Core.accept(left.state, { accountId = "b", accepterGrouped = false, at = 6 }))
		end)
		it("rejects extra admission fields and acceptance without an invitation", function()
			refuses(
				"request_shape_invalid",
				Core.open({ partyId = "party", realmId = "realm", founderId = "a", at = 0, extra = true })
			)
			refuses("invite_unknown", Core.accept(open(), { accountId = "b", accepterGrouped = false, at = 1 }))
		end)
		it("replays invitations and declines without duplicating a reservation", function()
			local state = invite(open(), "b", 1)
			local replay = assert(Core.invite(state, invitation("b", "a", 2)))
			expect(replay.replayed):toBe(true)
			expect(replay.state):toEqual(state)
			expect(#replay.state.invites):toBe(1)
			local first = assert(Core.decline(state, { accountId = "b", at = 2 }))
			Spec.is(first.replayed, false, #first.state.invites, 0)
			expect(assert(Core.decline(first.state, { accountId = "b", at = 3 })).replayed):toBe(true)
			expect(#state.invites):toBe(1)
		end)
		it("rechecks grouped custody and refuses invitations to self or existing members", function()
			for _, row in
				{
					{ state = open(), id = "b", grouped = true, reason = "already_grouped" },
					{ state = grown({ "a", "b" }), id = "b", grouped = false, reason = "already_member" },
					{ state = open(), id = "a", grouped = false, reason = "self_target" },
				}
			do
				refuses(row.reason, Core.invite(row.state, invitation(row.id, "a", 100, "realm", row.grouped)))
			end
			refuses(
				"already_grouped",
				Core.accept(invite(open(), "b", 1), { accountId = "b", accepterGrouped = true, at = 2 })
			)
		end)
		it("preserves ordered succession and closes below the configured minimum", function()
			local state = grown({ "a", "b", "c" })
			local departed = assert(Core.leave(state, { accountId = "a", at = 100 })).state
			expect(departed.leaderId):toBe("b")
			expect(ids(departed)):toEqual({ "b", "c" })
			expect(departed.disbandedAt):toBeNil()
			local shrunk = assert(Core.leave(state, { accountId = "c", at = 100 })).state
			expect(ids(shrunk)):toEqual({ "a", "b" })
			expect(shrunk.disbandedAt):toBeNil()
			local closed = assert(Core.leave(shrunk, { accountId = "b", at = 101 })).state
			Spec.is(closed.disbandedAt, 101, #closed.members, 0, #closed.invites, 0)
			local commands: { Command } = {
				{ operation = Core.invite, request = invitation("c", "a", 102) },
				{ operation = Core.leave, request = { accountId = "a", at = 102 } },
				{ operation = Core.transferLeader, request = { accountId = "b", by = "a", at = 102 } },
			}
			for _, row in commands do
				refuses("party_disbanded", row.operation(closed, row.request))
			end
			expect(ids(state)):toEqual({ "a", "b", "c" })
		end)
		it("restricts kicks and transfer offers to current non-self members", function()
			local state = grown({ "a", "b" })
			state = invite(state, "c", 100)
			local operations: { Operation } = { Core.kick, Core.transferLeader }
			for _, operation in operations do
				for _, row in
					{
						{ accountId = "b", by = "b", reason = "not_leader" },
						{ accountId = "a", by = "a", reason = "self_target" },
						{ accountId = "z", by = "a", reason = "not_member" },
						{ accountId = "c", by = "a", reason = "not_member" },
					}
				do
					refuses(row.reason, operation(state, { accountId = row.accountId, by = row.by, at = 101 }))
				end
			end
		end)
		it("transfers authority without changing the roster, reservations or loot state", function()
			local state = invite(grown({ "a", "b" }), "c", 100)
			local proposal = assert(Core.transferLeader(state, { accountId = "b", by = "a", at = 101 })).state
			Spec.is(proposal.leaderId, "a", assert(proposal.leaderTransfer).accountId, "b")
			local moved = assert(Core.acceptLeaderTransfer(proposal, { accountId = "b", at = 102 })).state
			expect(moved.leaderId):toBe("b")
			Spec.equal(moved.members, state.members, moved.invites, state.invites)
			Spec.is(moved.lootMode, state.lootMode, moved.lootCursor, state.lootCursor)
			expect(moved.disbandedAt):toBeNil()
			local commands: { Command } = {
				{ operation = Core.invite, request = invitation("c", "a", 103) },
				{ operation = Core.kick, request = { accountId = "b", by = "a", at = 103 } },
				{ operation = Core.disband, request = { by = "a", at = 103 } },
				{ operation = Core.transferLeader, request = { accountId = "a", by = "a", at = 103 } },
				{ operation = Core.setLootMode, request = { by = "a", lootMode = "round_robin", at = 103 } },
			}
			for _, row in commands do
				refuses("not_leader", row.operation(moved, row.request))
				local request = assert(Value.raw(row.request))
				if request.invitedBy ~= nil then
					request.invitedBy = "b"
				else
					request.by = "b"
				end
				refuses("not_leader", row.operation(state, request))
			end
			local changed = assert(Core.setLootMode(moved, { by = "b", lootMode = "round_robin", at = 103 }))
			expect(changed.state.lootMode):toBe("round_robin")
			expect(assert(Core.setLootMode(changed.state, { by = "b", lootMode = "round_robin", at = 104 })).replayed):toBe(
				true
			)
			local trio = grown({ "a", "b", "c" })
			local offer = assert(Core.transferLeader(trio, { accountId = "c", by = "a", at = 100 })).state
			local transferred = assert(Core.acceptLeaderTransfer(offer, { accountId = "c", at = 101 })).state
			local departed = assert(Core.leave(transferred, { accountId = "c", at = 102 })).state
			expect(departed.leaderId):toBe("a")
			expect(ids(departed)):toEqual({ "a", "b" })
			expect(ids(assert(Core.kick(trio, { accountId = "c", by = "a", at = 100 })).state)):toEqual({ "a", "b" })
			expect(assert(Core.disband(trio, { by = "a", at = 100 })).state.disbandedAt):toBe(100)
		end)
		it("keeps duplicate transfer deadlines fixed and invalidates offers when custody changes", function()
			local state = grown({ "a", "b", "c" })
			local offer = assert(Core.transferLeader(state, { accountId = "b", by = "a", at = 100 })).state
			local duplicate = assert(Core.transferLeader(offer, { accountId = "b", by = "a", at = 104 }))
			Spec.is(duplicate.replayed, true, assert(duplicate.state.leaderTransfer).at, 100)
			refuses(
				"leader_transfer_unknown",
				Core.acceptLeaderTransfer(duplicate.state, { accountId = "b", at = 105 })
			)
			for _, id in { "a", "b" } do
				expect(assert(Core.markAbsent(offer, { accountId = id, at = 101 })).state.leaderTransfer):toBeNil()
			end
			expect(assert(Core.leave(offer, { accountId = "b", at = 101 })).state.leaderTransfer):toBeNil()
			local absent = assert(Core.markAbsent(state, { accountId = "b", at = 100 })).state
			refuses("member_absent", Core.transferLeader(absent, { accountId = "b", by = "a", at = 101 }))
		end)
		it("chooses connected successors by join order and stable character identity", function()
			local system = configured(4)
			local state = assert(Value.raw(grown({ "a", "b", "c", "d" }, system)))
			state.members = {
				{ accountId = "a", characterId = "leader", joinedAt = 0, absentSince = 100 },
				{ accountId = "b", characterId = "first", joinedAt = 1, absentSince = 100 },
				{ accountId = "c", characterId = "z", joinedAt = 2 },
				{ accountId = "d", characterId = "a", joinedAt = 2 },
			}
			state.lastAt = 100
			local succeeded = assert(system.sweep(state, { at = 110 })).state
			Spec.is(succeeded.leaderId, "d", #succeeded.members, 4)
			local trio = grown({ "a", "b", "c" })
			local absent = assert(Core.markAbsent(trio, { accountId = "b", at = 100 })).state
			expect(assert(Core.leave(absent, { accountId = "a", at = 101 })).state.leaderId):toBe("c")
			local pair = grown({ "a", "b" })
			pair = assert(Core.markAbsent(pair, { accountId = "a", at = 100 })).state
			pair = assert(Core.markAbsent(pair, { accountId = "b", at = 100 })).state
			expect(assert(Core.sweep(pair, { at = 110 })).state.leaderId):toBe("a")
		end)
		it("fences returning characters and preserves the original absence deadline", function()
			local state = grown({ "a", "b" })
			local absent = assert(Core.markAbsent(state, { accountId = "b", at = 100 })).state
			local repeated = assert(Core.markAbsent(absent, { accountId = "b", at = 120 })).state
			expect(repeated.members[2].absentSince):toBe(100)
			expect(ids(assert(Core.sweep(repeated, { at = 130 })).state)):toEqual({ "a" })
			refuses(
				"character_mismatch",
				Core.markPresent(repeated, { accountId = "b", characterId = "replacement", at = 121 })
			)
			local returned = assert(Core.markPresent(repeated, { accountId = "b", characterId = "cb", at = 129 })).state
			expect(returned.members[2].absentSince):toBeNil()
			expect(#assert(Core.sweep(returned, { at = 130 })).state.members):toBe(2)
			local leader = assert(Core.markAbsent(state, { accountId = "a", at = 100 })).state
			local departed = assert(Core.sweep(leader, { at = 130 })).state
			expect(departed.leaderId):toBe("b")
			expect(ids(departed)):toEqual({ "b" })
			local everyone = assert(Core.markAbsent(leader, { accountId = "b", at = 100 })).state
			local closed = assert(Core.sweep(everyone, { at = 130 })).state
			Spec.is(closed.disbandedAt, 130, #closed.members, 0)
			local reserved = invite(open(), "b", 1)
			expect(#assert(Core.sweep(reserved, { at = 11 })).state.invites):toBe(0)
			refuses("time_regressed", Core.sweep(reserved, { at = 0 }))
		end)
	end)
end
