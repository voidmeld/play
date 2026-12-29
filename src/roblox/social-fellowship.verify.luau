--!strict

local Bdd = require("@verify/src/bdd")
local Fellowship = require("../core/social/fellowship")
local Fellowships = require("./social-fellowship")
local Formations = require("./social-formation")
local Groups = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("./social-host")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

local group = Groups.group(Social.group)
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
	local balances: { [number]: number } = { [1] = 50 }
	local held: { [string]: boolean } = {}
	local committed: { [string]: boolean } = {}
	local refunded: { [string]: boolean } = {}
	local blocked: { [number]: { number } } = {}
	local faults: { hold: boolean, commit: boolean, refund: string? } = { hold = false, commit = false }
	local eventId = Spec.serial("event-")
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
		return Social.relations(id, at, blocked[id], not ineligible[id])
	end
	local source: ((number, { number }, number) -> Groups.Relations?)? = relationsFor
	local deps = {
		fellowshipRecords = records,
		realmFor = realmFor,
		clock = function(): number
			return counters.clock
		end,
		guildHomeCatalog = Spec.always(catalog),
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
			if faults.hold then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			return { ok = true, outcome = "committed" }
		end,
		commit = function(_id: number, key: string): Transfer.Result
			if faults.commit then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			committed[key] = true
			return { ok = true, outcome = "committed" }
		end,
		refund = function(id: number, key: string): Transfer.Result
			if faults.refund ~= nil then
				return { ok = false, outcome = "not_durable", reason = faults.refund }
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
	local formations = Formations.configure({
		slotFor = homes.slotFor,
		admit = group.admit,
		requiredFounders = 2,
		fee = 7,
		proposerFallback = "Founder",
	}).create({
		fellowshipRecords = deps.fellowshipRecords,
		realmFor = deps.realmFor,
		clock = deps.clock,
		guildHomeCatalog = deps.guildHomeCatalog,
		relationsFor = deps.relationsFor,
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
		faults = faults,
	}
end

type Scene = typeof(rig())

local function founded(): Scene
	local scene = rig()
	assert(scene.guilds.createFellowship(1, "group_a").ok)
	return scene
end

local function invite(scene: Scene, userId: number, inviterId: number?): Fellowship.State
	local invited = scene.guilds.fellowshipInvite(inviterId or 1, userId)
	assert(invited.ok)
	return assert(invited.state)
end

local function answer(scene: Scene)
	return scene.guilds.answerFellowshipInvite(2, true)
end

local function refusal(scene: Scene): string?
	local answered = answer(scene)
	assert(not answered.ok, "expected refusal")
	return answered.reason
end

local function joined(userId: number): Scene
	local scene = founded()
	invite(scene, userId)
	assert(scene.guilds.answerFellowshipInvite(userId, true).ok)
	return scene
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
			Spec.is(scene.guilds.fellowshipInvite(1, 2).ok, true, answer(scene).ok, true)
			local membership = scene.guilds.bankMembership(2, true)
			assert(membership ~= nil)
			expect(membership.role):toBe("member")
			expect(membership.memberIds):toEqual({ 1, 2 })
		end)
		it("fails closed on privacy admission and expires pending invitations", function()
			local scene = founded()
			scene.blocked[2] = { 1 }
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(false)
			scene.blocked[2] = nil
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(true)
			scene.counters.clock += 301
			Spec.is(scene.guilds.pendingFellowshipInvite(2), false, refusal(scene), "invite_unknown")
		end)
		it("uses the configured steward refresh interval without redundant writes", function()
			local scene = founded()
			local writes = scene.counters.writes
			Spec.is(scene.guilds.fellowshipSeen(1).ok, true, scene.counters.writes, writes)
			scene.counters.clock += 8
			local seen = scene.guilds.fellowshipSeen(1)
			assert(seen.ok and seen.state ~= nil)
			expect(seen.state.stewardSeenAtSec):toBe(108)
		end)
		it(
			"refuses an accepted invitation without a display name as name_unavailable and keeps the invitation",
			function()
				local scene = founded()
				invite(scene, 2)
				scene.nameless[2] = true
				local writes = scene.counters.writes
				Spec.is(refusal(scene), "name_unavailable", scene.counters.writes, writes)
				scene.nameless[2] = nil
				Spec.is(scene.guilds.pendingFellowshipInvite(2) ~= false, true, answer(scene).ok, true)
			end
		)
		it("refuses an accepted invitation from a user who founded a fellowship meanwhile as already_member", function()
			local scene = founded()
			invite(scene, 2)
			assert(scene.guilds.createFellowship(2, "group_b").ok)
			expect(refusal(scene)):toBe("already_member")
			scene.nameless[2] = true
			expect(refusal(scene)):toBe("name_unavailable")
		end)
		it("refuses an accepted invitation after a member blocked the invited user and keeps the invitation", function()
			local scene = founded()
			local invited = invite(scene, 2)
			scene.blocked[1] = { 2 }
			local writes = scene.counters.writes
			expect(answer(scene)):toEqual({ ok = false, state = invited, replayed = false, reason = "blocked" })
			Spec.is(scene.counters.writes, writes, scene.guilds.bankMembership(2, true), nil)
			expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
			scene.blocked[1] = nil
			Spec.is(answer(scene).ok, true, scene.guilds.pendingFellowshipInvite(2), false)
		end)
		it("refuses an accepted invitation after the invited user blocked a member who did not invite them", function()
			local scene = joined(4)
			invite(scene, 2)
			scene.blocked[2] = { 4 }
			expect(refusal(scene)):toBe("blocked")
			scene.blocked[2] = nil
			expect(answer(scene).ok):toBe(true)
		end)
		it("accepts as the last release did when the inviter lost rank, left or cannot be read", function()
			local demoted = joined(4)
			invite(demoted, 2)
			assert(demoted.guilds.fellowshipMemberIntent(1, "transfer", 4).ok)
			expect(demoted.guilds.fellowshipInvite(1, 5).reason):toBe("admission_denied")
			expect(answer(demoted).ok):toBe(true)

			local departed = joined(4)
			invite(departed, 2)
			assert(departed.guilds.fellowshipMemberIntent(1, "leave").ok)
			expect(answer(departed).ok):toBe(true)

			local away = founded()
			invite(away, 2)
			away.unread[1] = true
			away.moved[1] = "realm_b"
			expect(answer(away).ok):toBe(true)
		end)
		it("names the member who invited at accept, or a member it can read when it cannot read that one", function()
			local scene = joined(4)
			assert(scene.guilds.fellowshipMemberIntent(1, "promote", 4).ok)
			invite(scene, 2, 4)
			table.clear(scene.inviters)
			scene.blocked[1] = { 2 }
			expect(refusal(scene)):toBe("blocked")
			expect(scene.inviters):toEqual({ 4 })
			scene.unread[4] = true
			expect(refusal(scene)):toBe("blocked")
			expect(scene.inviters):toEqual({ 4, 1 })
			scene.unread[1] = true
			expect(answer(scene).ok):toBe(true)
			expect(scene.inviters):toEqual({ 4, 1 })
		end)
		it(
			"refuses an accept by a user moderation denies or who blocked a member when no member can be read",
			function()
				local scene = founded()
				local invited = invite(scene, 2)
				scene.unread[1] = true
				scene.ineligible[2] = true
				local writes = scene.counters.writes
				expect(answer(scene)):toEqual({
					ok = false,
					state = invited,
					replayed = false,
					reason = "moderation_denied",
				})
				Spec.is(scene.counters.writes, writes, scene.guilds.bankMembership(2, true), nil)
				expect(scene.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				scene.ineligible[2] = nil
				scene.blocked[2] = { 1 }
				Spec.is(refusal(scene), "blocked", scene.guilds.pendingFellowshipInvite(2) ~= false, true)
				scene.blocked[2] = { 9 }
				expect(answer(scene).ok):toBe(true)

				local partly = joined(4)
				invite(partly, 2)
				partly.unread[4] = true
				partly.blocked[2] = { 4 }
				expect(refusal(partly)):toBe("blocked")
				partly.blocked[2] = nil
				expect(answer(partly).ok):toBe(true)

				local failed = founded()
				local standing = invite(failed, 2)
				failed.unread[1] = true
				failed.unread[2] = true
				failed.ineligible[2] = true
				local before = failed.counters.writes
				expect(answer(failed)):toEqual({
					ok = false,
					state = standing,
					replayed = false,
					reason = "relations_missing",
				})
				expect(failed.counters.writes):toBe(before)
				expect(failed.guilds.pendingFellowshipInvite(2) ~= false):toBe(true)
				failed.unread[2] = nil
				expect(refusal(failed)):toBe("moderation_denied")
				failed.ineligible[2] = nil
				expect(answer(failed).ok):toBe(true)

				local sourceless = founded()
				invite(sourceless, 2)
				sourceless.dropRelations()
				expect(answer(sourceless).ok):toBe(true)
				expect(sourceless.guilds.fellowshipInvite(1, 4).reason):toBe("relations_missing")
			end
		)
		it("refuses an invitation to a user whose own lists name a member it cannot read", function()
			local scene = joined(4)
			scene.unread[4] = true
			scene.blocked[2] = { 4 }
			local writes = scene.counters.writes
			local refused = scene.guilds.fellowshipInvite(1, 2)
			Spec.is(refused.ok, false, refused.reason, "blocked", scene.counters.writes, writes)
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
			scene.blocked[2] = { 9 }
			expect(scene.guilds.fellowshipInvite(1, 2).ok):toBe(true)
		end)
		it("asks the members it can read when the inviter cannot be read at accept", function()
			local scene = joined(4)
			invite(scene, 2)
			scene.unread[1] = true
			scene.blocked[4] = { 2 }
			expect(refusal(scene)):toBe("blocked")
			scene.blocked[4] = nil
			scene.blocked[2] = { 4 }
			expect(refusal(scene)):toBe("blocked")
			scene.blocked[2] = nil
			scene.unread[2] = true
			expect(refusal(scene)):toBe("relations_missing")
			scene.unread[2] = nil
			expect(answer(scene).ok):toBe(true)
		end)
		it("keeps realm_mismatch for an accepted invitation from a user who moved realm, blocked or not", function()
			local scene = founded()
			invite(scene, 2)
			scene.moved[2] = "realm_b"
			expect(refusal(scene)):toBe("realm_mismatch")
			scene.blocked[1] = { 2 }
			expect(refusal(scene)):toBe("realm_mismatch")
			scene.moved[2] = nil
			expect(refusal(scene)):toBe("blocked")
		end)
		it("declines an invitation without asking the admission policy", function()
			local scene = founded()
			invite(scene, 2)
			scene.blocked[1] = { 2 }
			expect(scene.guilds.answerFellowshipInvite(2, false).ok):toBe(true)
			expect(scene.guilds.pendingFellowshipInvite(2)):toBe(false)
		end)
		it("keeps an invitation that arrived while an earlier one was being declined", function()
			local scene = rig()
			local first = scene.guilds.createFellowship(1, "group_a")
			local second = scene.guilds.createFellowship(4, "group_b")
			assert(first.ok and first.state ~= nil and second.ok and second.state ~= nil)
			invite(scene, 2)
			scene.afterNextWrite(function()
				invite(scene, 2, 4)
			end)
			expect(scene.guilds.answerFellowshipInvite(2, false).ok):toBe(true)
			local pending = scene.guilds.pendingFellowshipInvite(2)
			assert(pending ~= false)
			Spec.is(pending.fellowshipId, second.state.fellowshipId, answer(scene).ok, true)
			local membership = scene.guilds.bankMembership(2, true)
			assert(membership ~= nil)
			expect(membership.fellowshipId):toBe(second.state.fellowshipId)
		end)
	end)
	describe("formation host", function()
		it("keeps an uncertain fee absence closed until the refund is confirmed", function()
			local scene = rig()
			scene.faults.hold = true
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			scene.faults.hold = false
			scene.faults.refund = "fee_not_held"
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			Spec.is(scene.records.readProposerFormation(1).formationId ~= nil, true, scene.balances[1], 43)
			scene.faults.refund = nil
			Spec.is(scene.formations.start(1, "group_a").ok, true, scene.balances[1], 43)
		end)
		it("refunds an orphaned uncertain hold before accepting an immediate retry", function()
			local scene = rig()
			scene.faults.hold = true
			Spec.is(scene.formations.start(1, "group_a").ok, false, scene.balances[1], 43)
			scene.faults.hold = false
			local retried = scene.formations.start(1, "group_a")
			Spec.is(retried.ok, true, scene.balances[1], 43)
			local projected = scene.formations.projection(1)
			assert(projected ~= false)
			expect(projected.active):toBe(true)
		end)
		it("completes a two-founder charter with the configured fee exactly once", function()
			local scene = rig()
			Spec.is(scene.formations.start(1, "group_a").ok, true, scene.formations.invite(1, 2).ok, true)
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
			local completed = scene.formations.complete(1)
			assert(completed.ok and completed.fellowshipId ~= nil)
			Spec.is(scene.balances[1], 43, scene.records.read(completed.fellowshipId).ok, true)
			Spec.is(scene.formations.settle(1).ok, true, scene.balances[1], 43)
		end)
		it("retains a proposer pointer until fee commit can be reconciled", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.commit = true
			assert(scene.formations.complete(1).ok)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.faults.commit = false
			expect(scene.formations.settle(1).ok):toBe(true)
			Spec.is(scene.records.readProposerFormation(1).formationId, nil, scene.balances[1], 43)
		end)
		it("retains an uncertain fee hold until its refund is durable", function()
			local scene = rig()
			scene.faults.hold = true
			Spec.is(scene.formations.start(1, "group_a").ok, false, scene.balances[1], 43)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.faults.refund = "save_failed"
			scene.formations.settle(1)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.faults.refund = nil
			scene.formations.settle(1)
			Spec.is(scene.records.readProposerFormation(1).formationId, nil, scene.balances[1], 50)
		end)
		it("keeps failed charter creation recoverable across an uncertain refund", function()
			local scene = rig(true)
			scene.faults.refund = "save_failed"
			expect(scene.formations.start(1, "group_a").ok):toBe(false)
			expect(scene.records.readProposerFormation(1).formationId ~= nil):toBe(true)
			scene.counters.clock += 601
			scene.faults.refund = nil
			scene.formations.settle(1)
			Spec.is(scene.records.readProposerFormation(1).formationId, nil, scene.balances[1], 50)
		end)
	end)
end
