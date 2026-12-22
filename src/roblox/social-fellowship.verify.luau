--!strict

local Bdd = require("@verify/src/bdd")
local Fellowships = require("./social-fellowship")
local Formations = require("./social-formation")
local Groups = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("./social-host")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

local group = Groups.group({
	recoveryTtlSec = 100,
	relationsMaxAgeSec = 15,
	maxTickets = 4,
	maxRoster = 8,
	maxRevision = 10000,
	maxTime = 1000000000000,
	maxId = 128,
	maxFingerprint = 512,
})
local homes = Homes.guildhome({
	maxIdLength = 128,
	maxLabelLength = 32,
	maxSlots = 3,
	realms = { realm_a = true, realm_b = true },
})
local catalog = { slots = { { id = "home", hubId = "hub", realmId = "realm_a", label = "Home" } } }

local function rig(rejectFormation: boolean?)
	local corrupt: ((unknown) -> unknown)? = nil
	if rejectFormation then
		corrupt = function(value: unknown): unknown
			local raw = Value.raw(value)
			return if raw ~= nil and raw.phase == "forming" then nil else value
		end
	end
	local afterWrite: (() -> ())? = nil
	local function readback(value: unknown): unknown
		local run = afterWrite
		if run ~= nil then
			afterWrite = nil
			run()
		end
		return if corrupt ~= nil then corrupt(value) else value
	end
	local records, _values, counters = Social.rig(readback, { requiredFounders = 2, fee = 7 })
	local host = SocialHost.fellowships(records)
	local sequence = 0
	local balances: { [number]: number } = { [1] = 50 }
	local held: { [string]: boolean } = {}
	local committed: { [string]: boolean } = {}
	local refunded: { [string]: boolean } = {}
	local blocked: { [number]: { number } } = {}
	local commitFails = false
	local holdUncertain, refundFails = false, false
	local refundFailureReason = "save_failed"
	local function clock(): number
		return counters.clock
	end
	local function eventId(): string
		sequence += 1
		return "event-" .. sequence
	end
	local nameless: { [number]: boolean } = {}
	local function nameFor(id: number): string?
		return if nameless[id] then nil else "Member " .. id
	end
	local moved: { [number]: string } = {}
	local function realmFor(id: number): string?
		return moved[id] or if id == 3 then "realm_b" else "realm_a"
	end
	local unread: { [number]: boolean } = {}
	local ineligible: { [number]: boolean } = {}
	local function relationsFor(id: number, _others: { number }, at: number): Groups.Relations?
		if unread[id] then
			return nil
		end
		return {
			readAtSec = at,
			memberUserId = id,
			moderationEligible = not ineligible[id],
			blockedUserIds = blocked[id] or {},
			moderationDeniedUserIds = {},
			optedOutUserIds = {},
		}
	end
	local source: ((number, { number }, number) -> Groups.Relations?)? = relationsFor
	local deps = {
		fellowshipRecords = records,
		realmFor = realmFor,
		clock = clock,
		guildHomeCatalog = function(): unknown
			return catalog
		end,
		relationsFor = source,
	}
	local inviters: { unknown } = {}
	local guilds = Fellowships.configure({
		slots = homes.slots,
		slotFor = homes.slotFor,
		admit = function(
			admission: unknown,
			request: unknown,
			at: unknown,
			authority: Groups.Authority?
		): Groups.Decision
			local raw = Value.raw(request)
			table.insert(inviters, if raw ~= nil then raw.inviterUserId else nil)
			return group.admit(admission, request, at, authority)
		end,
		visibleRoster = group.visibleRoster,
		inviteTtlSec = 300,
		stewardAbsenceSec = 30 * 24 * 60 * 60,
		seenRefreshSec = 7,
		fellowshipId = function(id: string): string
			return "fellowship:" .. id
		end,
		memberFallback = function(id: number): string
			return "Member " .. id
		end,
	}).create(deps, host, nameFor, eventId, function(_id: string) end)
	local fee: Formations.FeePort = {
		hold = function(id: number, key: string): Transfer.Result
			if held[key] then
				return { ok = true, outcome = "replayed" }
			end
			if (balances[id] or 0) < 7 then
				return { ok = false, outcome = "rejected", reason = "coin_insufficient" }
			end
			balances[id] -= 7
			held[key] = true
			if holdUncertain then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			return { ok = true, outcome = "committed" }
		end,
		commit = function(_id: number, key: string): Transfer.Result
			if commitFails then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			committed[key] = true
			return { ok = true, outcome = "committed" }
		end,
		refund = function(id: number, key: string): Transfer.Result
			if refundFails then
				return { ok = false, outcome = "not_durable", reason = refundFailureReason }
			end
			if refunded[key] then
				return { ok = true, outcome = "replayed" }
			end
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			if committed[key] then
				return { ok = false, outcome = "rejected", reason = "fee_committed" }
			end
			balances[id] += 7
			refunded[key] = true
			return { ok = true, outcome = "committed" }
		end,
	}
	local formationDeps = table.clone(deps)
	local formations = Formations.configure({
		slotFor = homes.slotFor,
		admit = group.admit,
		requiredFounders = 2,
		fee = 7,
		proposerFallback = "Founder",
	}).create({
		fellowshipRecords = formationDeps.fellowshipRecords,
		realmFor = formationDeps.realmFor,
		clock = formationDeps.clock,
		guildHomeCatalog = formationDeps.guildHomeCatalog,
		relationsFor = formationDeps.relationsFor,
		guildFee = fee,
	}, host, nameFor, eventId, function(_id: string) end)
	return {
		guilds = guilds,
		formations = formations,
		records = records,
		counters = counters,
		balances = balances,
		blocked = blocked,
		inviters = inviters,
		moved = moved,
		unread = unread,
		ineligible = ineligible,
		dropRelations = function()
			deps.relationsFor = nil
		end,
		nameless = nameless,
		afterNextWrite = function(run: () -> ())
			afterWrite = run
		end,
		failCommit = function(value: boolean)
			commitFails = value
		end,
		uncertainHold = function(value: boolean)
			holdUncertain = value
		end,
		failRefund = function(value: boolean, reason: string?)
			refundFails = value
			refundFailureReason = reason or "save_failed"
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("fellowship host", function()
		it("creates a scoped guild and admits a member through durable records", function()
			local scene = rig()
			local created = scene.guilds.createFellowship(1, "group_a")
			assert(created.ok and created.state ~= nil)
			expect(scene.guilds.fellowshipInvite(1, 3).reason):toBe("realm_mismatch")
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(true)
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
			local membership = scene.guilds.bankMembership(2, true)
			assert(membership ~= nil)
			expect(membership.role):toBe("member")
			expect(membership.memberIds):toEqual({ 1, 2 })
		end)
		it("fails closed on privacy admission and expires pending invitations", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			scene.blocked[2] = { 1 }
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(false)
			scene.blocked[2] = nil
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(true)
			scene.counters.clock += 301
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("invite_unknown")
		end)
		it("uses the configured steward refresh interval without redundant writes", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			local writes = scene.counters.writes
			expect(scene.guilds.fellowshipSeen(1).ok):toBe(true)
			expect(scene.counters.writes):toBe(writes)
			scene.counters.clock += 8
			local seen = scene.guilds.fellowshipSeen(1)
			assert(seen.ok and seen.state ~= nil)
			expect(seen.state.stewardSeenAtSec):toBe(108)
		end)
		it(
			"refuses an accepted invitation without a display name as name_unavailable and keeps the invitation",
			function()
				local scene = rig()
				assert(scene.guilds.createFellowship(1, "group_a").ok)
				assert(scene.guilds.fellowshipInvite(1, 2).ok)
				scene.nameless[2] = true
				local writes = scene.counters.writes
				local refused = scene.guilds.answerFellowshipInvite(2, true)
				expect(refused.ok):toBe(false)
				expect(refused.reason):toBe("name_unavailable")
				expect(scene.counters.writes):toBe(writes)
				scene.nameless[2] = nil
				expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
			end
		)
		it("refuses an accepted invitation from a user who founded a fellowship meanwhile as already_member", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			assert(scene.guilds.createFellowship(2, "group_b").ok)
			local refused = scene.guilds.answerFellowshipInvite(2, true)
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("already_member")
			scene.nameless[2] = true
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("name_unavailable")
		end)
		it("refuses an accepted invitation after a member blocked the invited user and keeps the invitation", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			local invited = scene.guilds.fellowshipInvite(1, 2)
			assert(invited.ok and invited.state ~= nil)
			scene.blocked[1] = { 2 }
			local writes = scene.counters.writes
			local refused = scene.guilds.answerFellowshipInvite(2, true)
			expect(refused):toEqual({ ok = false, state = invited.state, replayed = false, reason = "blocked" })
			expect(scene.counters.writes):toBe(writes)
			expect(scene.guilds.bankMembership(2, true)):toBeNil()
			expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
			scene.blocked[1] = nil
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
		end)
		it("refuses an accepted invitation after the invited user blocked a member who did not invite them", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 4).ok)
			assert(scene.guilds.answerFellowshipInvite(4, true).ok)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			scene.blocked[2] = { 4 }
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
			scene.blocked[2] = nil
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
		end)
		it("accepts as the last release did when the inviter lost rank, left or cannot be read", function()
			local demoted = rig()
			assert(demoted.guilds.createFellowship(1, "group_a").ok)
			assert(demoted.guilds.fellowshipInvite(1, 4).ok)
			assert(demoted.guilds.answerFellowshipInvite(4, true).ok)
			assert(demoted.guilds.fellowshipInvite(1, 2).ok)
			assert(demoted.guilds.fellowshipMemberIntent(1, "transfer", 4).ok)
			expect(demoted.guilds.fellowshipInvite(1, 5).reason):toBe("admission_denied")
			expect(demoted.guilds.answerFellowshipInvite(2, true).ok):toBe(true)

			local departed = rig()
			assert(departed.guilds.createFellowship(1, "group_a").ok)
			assert(departed.guilds.fellowshipInvite(1, 4).ok)
			assert(departed.guilds.answerFellowshipInvite(4, true).ok)
			assert(departed.guilds.fellowshipInvite(1, 2).ok)
			assert(departed.guilds.fellowshipMemberIntent(1, "leave").ok)
			expect(departed.guilds.answerFellowshipInvite(2, true).ok):toBe(true)

			local away = rig()
			assert(away.guilds.createFellowship(1, "group_a").ok)
			assert(away.guilds.fellowshipInvite(1, 2).ok)
			away.unread[1] = true
			away.moved[1] = "realm_b"
			expect(away.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
		end)
		it("names the member who invited at accept, or a member it can read when it cannot read that one", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 4).ok)
			assert(scene.guilds.answerFellowshipInvite(4, true).ok)
			assert(scene.guilds.fellowshipMemberIntent(1, "promote", 4).ok)
			assert(scene.guilds.fellowshipInvite(4, 2).ok)
			table.clear(scene.inviters)
			scene.blocked[1] = { 2 }
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
			expect(scene.inviters):toEqual({ 4 })
			scene.unread[4] = true
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
			expect(scene.inviters):toEqual({ 4, 1 })
			scene.unread[1] = true
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
			expect(scene.inviters):toEqual({ 4, 1 })
		end)
		it(
			"refuses an accept by a user moderation denies or who blocked a member when no member can be read",
			function()
				local scene = rig()
				assert(scene.guilds.createFellowship(1, "group_a").ok)
				local invited = scene.guilds.fellowshipInvite(1, 2)
				assert(invited.ok and invited.state ~= nil)
				scene.unread[1] = true
				scene.ineligible[2] = true
				local writes = scene.counters.writes
				local denied = scene.guilds.answerFellowshipInvite(2, true)
				expect(denied):toEqual({
					ok = false,
					state = invited.state,
					replayed = false,
					reason = "moderation_denied",
				})
				expect(scene.counters.writes):toBe(writes)
				expect(scene.guilds.bankMembership(2, true)):toBeNil()
				expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				scene.ineligible[2] = nil
				scene.blocked[2] = { 1 }
				local blocked = scene.guilds.answerFellowshipInvite(2, true)
				expect(blocked.ok):toBe(false)
				expect(blocked.reason):toBe("blocked")
				expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				scene.blocked[2] = { 9 }
				expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)

				local partly = rig()
				assert(partly.guilds.createFellowship(1, "group_a").ok)
				assert(partly.guilds.fellowshipInvite(1, 4).ok)
				assert(partly.guilds.answerFellowshipInvite(4, true).ok)
				assert(partly.guilds.fellowshipInvite(1, 2).ok)
				partly.unread[4] = true
				partly.blocked[2] = { 4 }
				expect(partly.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
				partly.blocked[2] = nil
				expect(partly.guilds.answerFellowshipInvite(2, true).ok):toBe(true)

				local failed = rig()
				assert(failed.guilds.createFellowship(1, "group_a").ok)
				local standing = failed.guilds.fellowshipInvite(1, 2)
				assert(standing.ok and standing.state ~= nil)
				failed.unread[1] = true
				failed.unread[2] = true
				failed.ineligible[2] = true
				local before = failed.counters.writes
				local unread = failed.guilds.answerFellowshipInvite(2, true)
				expect(unread):toEqual({
					ok = false,
					state = standing.state,
					replayed = false,
					reason = "relations_missing",
				})
				expect(failed.counters.writes):toBe(before)
				expect(failed.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				failed.unread[2] = nil
				expect(failed.guilds.answerFellowshipInvite(2, true).reason):toBe("moderation_denied")
				failed.ineligible[2] = nil
				expect(failed.guilds.answerFellowshipInvite(2, true).ok):toBe(true)

				local sourceless = rig()
				assert(sourceless.guilds.createFellowship(1, "group_a").ok)
				assert(sourceless.guilds.fellowshipInvite(1, 2).ok)
				sourceless.dropRelations()
				expect(sourceless.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
				expect(sourceless.guilds.fellowshipInvite(1, 4).reason):toBe("relations_missing")
			end
		)
		it("refuses an invitation to a user whose own lists name a member it cannot read", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 4).ok)
			assert(scene.guilds.answerFellowshipInvite(4, true).ok)
			scene.unread[4] = true
			scene.blocked[2] = { 4 }
			local writes = scene.counters.writes
			local refused = scene.guilds.fellowshipInvite(1, 2)
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("blocked")
			expect(scene.counters.writes):toBe(writes)
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
			scene.blocked[2] = { 9 }
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(true)
		end)
		it("asks the members it can read when the inviter cannot be read at accept", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 4).ok)
			assert(scene.guilds.answerFellowshipInvite(4, true).ok)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			scene.unread[1] = true
			scene.blocked[4] = { 2 }
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
			scene.blocked[4] = nil
			scene.blocked[2] = { 4 }
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
			scene.blocked[2] = nil
			scene.unread[2] = true
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("relations_missing")
			scene.unread[2] = nil
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
		end)
		it("keeps realm_mismatch for an accepted invitation from a user who moved realm, blocked or not", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			scene.moved[2] = "realm_b"
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("realm_mismatch")
			scene.blocked[1] = { 2 }
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("realm_mismatch")
			scene.moved[2] = nil
			expect(scene.guilds.answerFellowshipInvite(2, true).reason):toBe("blocked")
		end)
		it("declines an invitation without asking the admission policy", function()
			local scene = rig()
			assert(scene.guilds.createFellowship(1, "group_a").ok)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			scene.blocked[1] = { 2 }
			expect(scene.guilds.answerFellowshipInvite(2, false).ok):toBe(true)
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
		end)
		it("keeps an invitation that arrived while an earlier one was being declined", function()
			local scene = rig()
			local first = scene.guilds.createFellowship(1, "group_a")
			local second = scene.guilds.createFellowship(4, "group_b")
			assert(first.ok and first.state ~= nil and second.ok and second.state ~= nil)
			assert(scene.guilds.fellowshipInvite(1, 2).ok)
			scene.afterNextWrite(function()
				assert(scene.guilds.fellowshipInvite(4, 2).ok)
			end)
			expect(scene.guilds.answerFellowshipInvite(2, false).ok):toBe(true)
			local pending = scene.guilds.pendingFellowshipInvite(2)
			assert(pending ~= false)
			expect(pending.fellowshipId):toBe(second.state.fellowshipId)
			expect(scene.guilds.answerFellowshipInvite(2, true).ok):toBe(true)
			local membership = scene.guilds.bankMembership(2, true)
			assert(membership ~= nil)
			expect(membership.fellowshipId):toBe(second.state.fellowshipId)
		end)
	end)
	describe("formation host", function()
		it("keeps an uncertain fee absence closed until the refund is confirmed", function()
			local scene = rig()
			scene.uncertainHold(true)
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			scene.uncertainHold(false)
			scene.failRefund(true, "fee_not_held")
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			expect(scene.balances[1]):toBe(43)
			scene.failRefund(false)
			expect(scene.formations.start(1, "group_a").ok):toBe(true)
			expect(scene.balances[1]):toBe(43)
		end)
		it("refunds an orphaned uncertain hold before accepting an immediate retry", function()
			local scene = rig()
			scene.uncertainHold(true)
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			expect(scene.balances[1]):toBe(43)
			scene.uncertainHold(false)
			local retried = scene.formations.start(1, "group_a")
			expect(retried.ok):toBe(true)
			expect(scene.balances[1]):toBe(43)
			local projected = scene.formations.projection(1)
			assert(projected ~= false)
			expect(projected.active):toBe(true)
		end)
		it("completes a two-founder charter with the configured fee exactly once", function()
			local scene = rig()
			expect(scene.formations.start(1, "group_a").ok):toBe(true)
			expect(scene.formations.invite(1, 2).ok):toBe(true)
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
			local completed = scene.formations.complete(1)
			assert(completed.ok and completed.fellowshipId ~= nil)
			expect(scene.balances[1]):toBe(43)
			expect(scene.records.read(completed.fellowshipId).ok):toBe(true)
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.balances[1]):toBe(43)
		end)
		it("retains a proposer pointer until fee commit can be reconciled", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.failCommit(true)
			assert(scene.formations.complete(1).ok)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.failCommit(false)
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.balances[1]):toBe(43)
		end)
		it("retains an uncertain fee hold until its refund is durable", function()
			local scene = rig()
			scene.uncertainHold(true)
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			expect(scene.balances[1]):toBe(43)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.failRefund(true)
			scene.formations.settle(1)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.failRefund(false)
			scene.formations.settle(1)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.balances[1]):toBe(50)
		end)
		it("keeps failed charter creation recoverable across an uncertain refund", function()
			local scene = rig(true)
			scene.failRefund(true)
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.counters.clock += 601
			scene.failRefund(false)
			scene.formations.settle(1)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.balances[1]):toBe(50)
		end)
	end)
end
