--!strict

local Bdd = require("@verify/src/bdd")
local Formations = require("./social-formation")
local Groups = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("./social-host")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Options = { withoutRecords: boolean?, withoutFee: boolean?, withoutCatalog: boolean?, withoutRelations: boolean? }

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

local function configure(requiredFounders: number, fee: number): Formations.API
	return Formations.configure({
		slotFor = homes.slotFor,
		admit = group.admit,
		requiredFounders = requiredFounders,
		fee = fee,
		proposerFallback = "Founder",
	})
end

local function rig(options: Options?)
	local settings: Options = options or {}
	local records, _values, counters = Social.rig(nil, { requiredFounders = 2, fee = 7 })
	local host = SocialHost.fellowships(records)
	local sequence = 0
	local balances: { [number]: number } = { [1] = 50, [4] = 50, [5] = 3 }
	local held: { [string]: boolean } = {}
	local committed: { [string]: boolean } = {}
	local refunded: { [string]: boolean } = {}
	local blocked: { [number]: { number } } = {}
	local realms: { [number]: string } =
		{ [1] = "realm_a", [2] = "realm_a", [3] = "realm_b", [4] = "realm_a", [5] = "realm_a", [7] = "realm_a" }
	local names: { [number]: string } =
		{ [1] = "One", [2] = "Two", [3] = "Three", [4] = "Four", [5] = "Five", [6] = "Six" }
	local ledger: { string } = {}
	local notified: { string } = {}
	local fee: Formations.FeePort = {
		hold = function(userId: number, key: string): Transfer.Result
			table.insert(ledger, `hold {userId} {key}`)
			if (balances[userId] or 0) < 7 then
				return { ok = false, outcome = "rejected", reason = "coin_insufficient" }
			end
			balances[userId] -= 7
			held[key] = true
			return { ok = true, outcome = "committed" }
		end,
		commit = function(userId: number, key: string): Transfer.Result
			table.insert(ledger, `commit {userId} {key}`)
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			committed[key] = true
			return { ok = true, outcome = "committed" }
		end,
		refund = function(userId: number, key: string): Transfer.Result
			table.insert(ledger, `refund {userId} {key}`)
			if refunded[key] then
				return { ok = true, outcome = "replayed" }
			end
			if not held[key] or committed[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			balances[userId] += 7
			refunded[key] = true
			return { ok = true, outcome = "committed" }
		end,
	}
	local formations = configure(2, 7).create(
		{
			fellowshipRecords = if settings.withoutRecords then nil else records,
			realmFor = function(userId: number): string?
				return realms[userId]
			end,
			clock = function(): number
				return counters.clock
			end,
			guildHomeCatalog = if settings.withoutCatalog
				then nil
				else function(): unknown
					return catalog
				end,
			relationsFor = if settings.withoutRelations
				then nil
				else function(userId: number, _others: { number }, at: number): Groups.Relations?
					return {
						readAtSec = at,
						memberUserId = userId,
						moderationEligible = true,
						blockedUserIds = blocked[userId] or {},
						moderationDeniedUserIds = {},
						optedOutUserIds = {},
					}
				end,
			guildFee = if settings.withoutFee then nil else fee,
		},
		host,
		function(userId: number): string?
			return names[userId]
		end,
		function(): string
			sequence += 1
			return `event-{sequence}`
		end,
		function(fellowshipId: string)
			table.insert(notified, fellowshipId)
		end
	)
	return {
		formations = formations,
		records = records,
		host = host,
		counters = counters,
		balances = balances,
		blocked = blocked,
		realms = realms,
		names = names,
		ledger = ledger,
		notified = notified,
	}
end

local function refusal(reason: string)
	return { ok = false, state = nil, replayed = false, reason = reason }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("formation host configuration", function()
		it("refuses a founder bound below one and a negative or fractional fee", function()
			for _, founders in { 0, -1, 1.5 } do
				expect(function()
					configure(founders, 7)
				end):toThrowMatching("invalid founder bound")
			end
			for _, fee in { -1, 0.5 } do
				expect(function()
					configure(2, fee)
				end):toThrowMatching("invalid formation fee")
			end
			expect(table.isfrozen(configure(1, 0))):toBe(true)
		end)
		it("is unavailable for every operation without records or without a fee port", function()
			local cases: { Options } = { { withoutRecords = true }, { withoutFee = true } }
			for _, options in cases do
				local scene = rig(options)
				local unavailable = refusal("formation_unavailable")
				expect(scene.formations.start(1, "group_a")):toEqual(unavailable)
				expect(scene.formations.invite(1, 2)):toEqual(unavailable)
				expect(scene.formations.answer(2, "consent")):toEqual(unavailable)
				expect(scene.formations.complete(1)):toEqual(unavailable)
				expect(scene.formations.settle(1)):toEqual(unavailable)
				expect(scene.formations.projection(1)):toBe(false)
				expect(scene.ledger):toEqual({})
			end
		end)
	end)
	describe("formation host start", function()
		it("holds the fee under the formation id and opens a forming charter", function()
			local scene = rig()
			local started = scene.formations.start(1, "group_a")
			assert(started.ok and started.state ~= nil)
			expect(started.state.phase):toBe("forming")
			expect(started.state.feeState):toBe("held")
			expect(started.state.homeSlotId):toBe("home")
			expect(started.state.expiresAtSec):toBe(700)
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.balances[1]):toBe(43)
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
			expect(scene.notified):toEqual({})
		end)
		it("projects the proposer's charter as a frozen view", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			local projected = scene.formations.projection(1)
			expect(projected):toEqual({
				active = true,
				phase = "forming",
				formationId = "event-1",
				nameId = "group_a",
				founders = { { userId = 1, displayName = "One" } },
				invitedCount = 0,
				needed = 1,
				expiresAtSec = 700,
				feeCopper = 7,
				feeState = "held",
				isProposer = true,
				canComplete = false,
				incoming = false,
			})
			assert(projected ~= false)
			expect(table.isfrozen(projected)):toBe(true)
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
		end)
		it("denies creation without a realm or a name before touching the fee", function()
			local scene = rig()
			expect(scene.formations.start(8, "group_a")):toEqual(refusal("creation_denied"))
			expect(scene.formations.start(6, "group_a")):toEqual(refusal("creation_denied"))
			expect(scene.formations.start(7, "group_a")):toEqual(refusal("creation_denied"))
			expect(scene.ledger):toEqual({})
		end)
		it("requires a home slot for the proposer's realm", function()
			local scene = rig()
			scene.balances[3] = 50
			expect(scene.formations.start(3, "group_a")):toEqual(refusal("charter_requires_home_hub"))
			local bare = rig({ withoutCatalog = true })
			expect(bare.formations.start(1, "group_a")):toEqual(refusal("charter_requires_home_hub"))
			expect(scene.ledger):toEqual({})
			expect(bare.ledger):toEqual({})
		end)
		it("refuses a second charter while one is forming without a second hold", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			expect(scene.formations.start(1, "group_b")):toEqual(refusal("formation_active"))
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.balances[1]):toBe(43)
		end)
		it("reports a rejected hold and leaves no pointer behind", function()
			local scene = rig()
			expect(scene.formations.start(5, "group_a")):toEqual(refusal("coin_insufficient"))
			expect(scene.balances[5]):toBe(3)
			expect(scene.records.readProposerFormation(5).formationId):toBeNil()
			expect(scene.formations.projection(5)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			scene.balances[5] = 7
			expect(scene.formations.start(5, "group_a").ok):toBe(true)
			expect(scene.balances[5]):toBe(0)
		end)
		it("refunds the hold and clears the pointer when the charter record is refused", function()
			local scene = rig()
			local started = scene.formations.start(1, "group_unlisted")
			expect(started.ok):toBe(false)
			expect(started.reason):toBe("invalid_request")
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
		end)
	end)
	describe("formation host invitations", function()
		it("records an invitation and shows it to the invited user", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			local invited = scene.formations.invite(1, 2)
			assert(invited.ok and invited.state ~= nil)
			expect(invited.state.invited):toEqual({ 2 })
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-1", nameId = "group_a", proposerName = "One" },
				feeCopper = 7,
			})
			scene.names[1] = nil
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-1", nameId = "group_a", proposerName = "Founder" },
				feeCopper = 7,
			})
		end)
		it("refuses an invitation from a user with no forming charter", function()
			local scene = rig()
			expect(scene.formations.invite(1, 2)):toEqual(refusal("formation_unknown"))
			assert(scene.formations.start(1, "group_a").ok)
			expect(scene.formations.invite(2, 4)):toEqual(refusal("formation_unknown"))
		end)
		it("refuses targets in another realm, unplaced or unnamed", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			for _, target in { 3, 6, 7, 8 } do
				expect(scene.formations.invite(1, target)):toEqual(refusal("realm_mismatch"))
			end
		end)
		it("refuses a target the relations forbid and admits them once the block lifts", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.blocked[2] = { 1 }
			expect(scene.formations.invite(1, 2)):toEqual(refusal("blocked"))
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			scene.blocked[2] = nil
			expect(scene.formations.invite(1, 2).ok):toBe(true)
		end)
		it("fails closed when no relations source is bound", function()
			local scene = rig({ withoutRelations = true })
			assert(scene.formations.start(1, "group_a").ok)
			expect(scene.formations.invite(1, 2)):toEqual(refusal("relations_missing"))
		end)
		it("refuses a repeated invitation and one beyond the founder bound", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			expect(scene.formations.invite(1, 2).reason):toBe("already_listed")
			expect(scene.formations.invite(1, 4).reason):toBe("formation_full")
			expect(scene.formations.invite(1, 1).ok):toBe(false)
			expect(scene.formations.projection(4)):toEqual({ active = false, incoming = false, feeCopper = 7 })
		end)
		it("refuses a target who already belongs to a fellowship", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.formations.complete(1).ok)
			assert(scene.formations.start(4, "group_b").ok)
			expect(scene.formations.invite(4, 2)):toEqual(refusal("already_member"))
			expect(scene.formations.start(2, "group_c")):toEqual(refusal("creation_denied"))
		end)
	end)
	describe("formation host answers", function()
		it("refuses an answer from a user with no invitation", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			for _, kind in { "consent", "decline", "withdraw" } do
				expect(scene.formations.answer(2, kind)):toEqual(refusal("invite_unknown"))
			end
		end)
		it("makes a consenting user a founder and readies the proposer to complete", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			local consented = scene.formations.answer(2, "consent")
			assert(consented.ok and consented.state ~= nil)
			expect(consented.state.founders):toEqual({ { userId = 1, name = "One" }, { userId = 2, name = "Two" } })
			expect(scene.formations.projection(2)):toEqual({
				active = true,
				phase = "forming",
				formationId = "event-1",
				nameId = "group_a",
				founders = { { userId = 1, displayName = "One" }, { userId = 2, displayName = "Two" } },
				invitedCount = 0,
				needed = 0,
				expiresAtSec = 700,
				feeCopper = 7,
				feeState = "held",
				isProposer = false,
				canComplete = false,
				incoming = false,
			})
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("invite_unknown"))
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
		end)
		it("refuses consent from a user who lost their name and keeps the invitation", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.names[2] = nil
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("already_member"))
			scene.names[2] = "Two"
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("refuses consent from a user who moved realm", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.realms[2] = "realm_b"
			expect(scene.formations.answer(2, "consent").reason):toBe("realm_mismatch")
			scene.realms[2] = "realm_a"
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("cancels the charter on a decline, refunds the fee once and frees the proposer", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			local declined = scene.formations.answer(2, "decline")
			assert(declined.ok and declined.state ~= nil)
			expect(declined.state.phase):toBe("cancelled")
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.formations.projection(1)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.settle(1)):toEqual({ ok = true, state = nil, replayed = false, reason = nil })
			expect(scene.balances[1]):toBe(50)
			expect(scene.formations.start(1, "group_b").ok):toBe(true)
		end)
		it("cancels and refunds when a consenting founder or the proposer withdraws", function()
			for _, leaver in { 1, 2 } do
				local scene = rig()
				assert(scene.formations.start(1, "group_a").ok)
				assert(scene.formations.invite(1, 2).ok)
				assert(scene.formations.answer(2, "consent").ok)
				local withdrawn = scene.formations.answer(leaver, "withdraw")
				assert(withdrawn.ok and withdrawn.state ~= nil)
				expect(withdrawn.state.phase):toBe("cancelled")
				expect(scene.balances[1]):toBe(50)
				expect(scene.records.readProposerFormation(1).formationId):toBeNil()
				expect(scene.formations.complete(1)):toEqual(refusal("formation_unknown"))
			end
		end)
		it("refuses a withdrawal from a user who was only invited and an unknown answer kind", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			expect(scene.formations.answer(2, "withdraw").reason):toBe("forged_membership")
			expect(scene.formations.answer(2, "applaud").reason):toBe("invalid_event")
			expect(scene.balances[1]):toBe(43)
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
	end)
	describe("formation host completion", function()
		it("refuses completion without a charter or before every founder consents", function()
			local scene = rig()
			expect(scene.formations.complete(1)):toEqual(refusal("formation_unknown"))
			assert(scene.formations.start(1, "group_a").ok)
			expect(scene.formations.complete(1)):toEqual(refusal("founders_missing"))
			assert(scene.formations.invite(1, 2).ok)
			expect(scene.formations.complete(1)):toEqual(refusal("founders_missing"))
			expect(scene.formations.complete(2)):toEqual(refusal("formation_unknown"))
			expect(scene.notified):toEqual({})
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
		end)
		it("founds the fellowship, adopts every founder, commits the fee and notifies once", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			local completed = scene.formations.complete(1)
			assert(completed.ok and completed.state ~= nil)
			expect(completed.fellowshipId):toBe("fellowship:event-1")
			expect(completed.state.phase):toBe("completed")
			expect(completed.state.feeState):toBe("consumed")
			expect(scene.notified):toEqual({ "fellowship:event-1" })
			expect(scene.ledger):toEqual({ "hold 1 event-1", "commit 1 event-1" })
			for _, userId in { 1, 2 } do
				local membership = scene.host.cachedMembership(userId)
				assert(membership ~= nil)
				expect(membership.fellowshipId):toBe("fellowship:event-1")
				expect(membership.pending):toBe(false)
			end
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.formations.complete(1)):toEqual(refusal("formation_unknown"))
			expect(scene.notified):toEqual({ "fellowship:event-1" })
		end)
		it("releases earlier claims when a founder is claimed elsewhere", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.records.claimMembership(2, "fellowship:elsewhere").ok)
			expect(scene.formations.complete(1)):toEqual(refusal("founder_unavailable"))
			expect(scene.records.readMembership(1).membership):toBeNil()
			expect(scene.notified):toEqual({})
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
		end)
	end)
	describe("formation host settlement", function()
		it("reports nothing to settle for a user with no charter", function()
			local scene = rig()
			expect(scene.formations.settle(1)):toEqual({ ok = true, state = nil, replayed = false, reason = nil })
			expect(scene.ledger):toEqual({})
		end)
		it("keeps a charter forming until its expiry second, then cancels and refunds it", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 699
			local early = scene.formations.settle(1)
			assert(early.ok and early.state ~= nil)
			expect(early.state.phase):toBe("forming")
			expect(scene.balances[1]):toBe(43)
			scene.counters.clock = 700
			local swept = scene.formations.settle(1)
			assert(swept.ok and swept.state ~= nil)
			expect(swept.state.phase):toBe("cancelled")
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.formations.settle(1)):toEqual({ ok = true, state = nil, replayed = false, reason = nil })
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
		end)
		it("settles an expired charter when the proposer starts again", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 700
			local restarted = scene.formations.start(1, "group_b")
			assert(restarted.ok and restarted.state ~= nil)
			expect(restarted.state.nameId):toBe("group_b")
			expect(scene.ledger[2]):toBe("refund 1 event-1")
			expect(scene.balances[1]):toBe(43)
		end)
		it("answers an invitation sent at expiry with a cancelled charter that still awaits settlement", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 700
			local invited = scene.formations.invite(1, 2)
			assert(invited.ok and invited.state ~= nil)
			expect(invited.state.phase):toBe("cancelled")
			expect(invited.state.invited):toEqual({})
			expect(scene.balances[1]):toBe(43)
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
		end)
	end)
end
