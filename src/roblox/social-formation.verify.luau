--!strict

local Bdd = require("@verify/src/bdd")
local Formations = require("./social-formation")
local Groups = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Records = require("./social-records")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("./social-host")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Options = {
	withoutRecords: boolean?,
	withoutFee: boolean?,
	withoutCatalog: boolean?,
	withoutRelations: boolean?,
	founders: number?,
}
type Faults = {
	before: ((string, number) -> string?)?,
	lost: ((string, number) -> boolean)?,
	unreadable: { [string]: boolean },
	onHold: (() -> ())?,
}

local CHARTER = "fellowship/formation:event-1"
local FOUNDED = "fellowship/fellowship:event-1"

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

local inviters: { unknown } = {}
local function configure(requiredFounders: number, fee: number): Formations.API
	return Formations.configure({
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
		requiredFounders = requiredFounders,
		fee = fee,
		proposerFallback = "Founder",
	})
end

local function rig(options: Options?)
	local settings: Options = options or {}
	local values: { [string]: unknown } = {}
	local updates: { [string]: number } = {}
	local faults: Faults = { unreadable = {} }
	local store: Records.Store = {
		read = function(key: string): Records.Outcome
			if faults.unreadable[key] then
				return { ok = false, value = nil, reason = "store_unavailable" }
			end
			return { ok = true, value = values[key], reason = nil }
		end,
		update = function(key: string, transform: (unknown) -> unknown): Records.Outcome
			local count = (updates[key] or 0) + 1
			updates[key] = count
			local refused = if faults.before ~= nil then faults.before(key, count) else nil
			if refused ~= nil then
				return { ok = false, value = nil, reason = refused }
			end
			local nextValue = transform(values[key])
			if nextValue == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			values[key] = nextValue
			if faults.lost ~= nil and faults.lost(key, count) then
				return { ok = false, value = nil, reason = "store_unavailable" }
			end
			return { ok = true, value = nextValue, reason = nil }
		end,
	}
	local founders = settings.founders or 2
	local records, _values, counters = Social.rig(nil, { requiredFounders = founders, fee = 7, store = store })
	local host = SocialHost.fellowships(records)
	local sequence = 0
	local balances: { [number]: number } = { [1] = 50, [2] = 50, [4] = 50, [5] = 3 }
	local held: { [string]: boolean } = {}
	local committed: { [string]: boolean } = {}
	local refunded: { [string]: boolean } = {}
	local blocked: { [number]: { number } } = {}
	local unread: { [number]: boolean } = {}
	local ineligible: { [number]: boolean } = {}
	local realms: { [number]: string } =
		{ [1] = "realm_a", [2] = "realm_a", [3] = "realm_b", [4] = "realm_a", [5] = "realm_a", [7] = "realm_a" }
	local names: { [number]: string } =
		{ [1] = "One", [2] = "Two", [3] = "Three", [4] = "Four", [5] = "Five", [6] = "Six" }
	local ledger: { string } = {}
	local notified: { string } = {}
	local fee: Formations.FeePort = {
		hold = function(userId: number, key: string): Transfer.Result
			table.insert(ledger, `hold {userId} {key}`)
			if faults.onHold ~= nil then
				faults.onHold()
			end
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
	local deps = {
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
				if unread[userId] then
					return nil
				end
				return {
					readAtSec = at,
					memberUserId = userId,
					moderationEligible = not ineligible[userId],
					blockedUserIds = blocked[userId] or {},
					moderationDeniedUserIds = {},
					optedOutUserIds = {},
				}
			end,
		guildFee = if settings.withoutFee then nil else fee,
	}
	local function serve(servedBy: SocialHost.Host): Formations.Service
		return configure(founders, 7).create(deps, servedBy, function(userId: number): string?
			return names[userId]
		end, function(): string
			sequence += 1
			return `event-{sequence}`
		end, function(fellowshipId: string)
			table.insert(notified, fellowshipId)
		end)
	end
	return {
		formations = serve(host),
		elsewhere = function(): Formations.Service
			return serve(SocialHost.fellowships(records))
		end,
		records = records,
		host = host,
		faults = faults,
		counters = counters,
		balances = balances,
		blocked = blocked,
		unread = unread,
		ineligible = ineligible,
		dropRelations = function()
			deps.relationsFor = nil
		end,
		realms = realms,
		names = names,
		ledger = ledger,
		notified = notified,
	}
end

local function refusal(reason: string)
	return { ok = false, state = nil, replayed = false, reason = reason }
end

local function charter(records: Records.Service, formationId: string)
	local read = records.readFormation(formationId)
	assert(read.ok)
	return read.state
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
		it("answers social_busy to every serialized operation that re-enters for the same actor", function()
			local scene = rig()
			local busy: { Formations.FormationResponse } = {}
			scene.faults.onHold = function()
				scene.faults.onHold = nil
				table.insert(busy, scene.formations.start(1, "group_b"))
				table.insert(busy, scene.formations.invite(1, 2))
				table.insert(busy, scene.formations.answer(1, "withdraw"))
				table.insert(busy, scene.formations.complete(1))
				expect(scene.formations.invite(4, 2)):toEqual(refusal("formation_unknown"))
			end
			expect(scene.formations.start(1, "group_a").ok):toBe(true)
			expect(busy):toEqual({
				refusal("social_busy"),
				refusal("social_busy"),
				refusal("social_busy"),
				refusal("social_busy"),
			})
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.formations.invite(1, 2).ok):toBe(true)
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
		it("cancels the charter and refunds at once when the fee mark is refused", function()
			local scene = rig()
			scene.faults.before = function(key: string, count: number): string?
				return if key == CHARTER and count == 2 then "store_unavailable" else nil
			end
			expect(scene.formations.start(1, "group_a")):toEqual(refusal("store_unavailable"))
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(charter(scene.records, "event-1").phase):toBe("cancelled")
			expect(charter(scene.records, "event-1").feeState):toBe("none")
			expect(scene.formations.projection(1)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			local retried = scene.formations.start(1, "group_b")
			assert(retried.ok and retried.state ~= nil)
			expect(retried.state.feeState):toBe("held")
			expect(scene.balances[1]):toBe(43)
		end)
		it("opens the charter when the fee mark landed and only its answer was lost", function()
			local scene = rig()
			scene.faults.lost = function(key: string, count: number): boolean
				return key == CHARTER and count == 2
			end
			local started = scene.formations.start(1, "group_a")
			assert(started.ok and started.state ~= nil)
			expect(started.state.phase):toBe("forming")
			expect(started.state.feeState):toBe("held")
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.balances[1]):toBe(43)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			expect(scene.formations.answer(1, "withdraw").ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
		end)
		it("keeps the refusal and the hold when the fee mark fails and the charter cannot be read", function()
			local scene = rig()
			scene.faults.before = function(key: string, count: number): string?
				if key == CHARTER and count == 2 then
					scene.faults.unreadable[CHARTER] = true
					return "store_unavailable"
				end
				return nil
			end
			expect(scene.formations.start(1, "group_a")):toEqual(refusal("store_unavailable"))
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			scene.faults.unreadable[CHARTER] = nil
			scene.faults.before = nil
			expect(scene.formations.start(1, "group_b")):toEqual(refusal("formation_active"))
			expect(scene.formations.answer(1, "withdraw").ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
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
		it("refuses targets in another realm or unplaced as a realm mismatch", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			for _, target in { 3, 6, 8 } do
				expect(scene.formations.invite(1, target)):toEqual(refusal("realm_mismatch"))
			end
		end)
		it("refuses a target in the realm whose display name is unavailable by that reason", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			expect(scene.formations.invite(1, 7)):toEqual(refusal("name_unavailable"))
			expect(scene.formations.projection(7)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			scene.names[7] = "Seven"
			expect(scene.formations.invite(1, 7).ok):toBe(true)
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
		it("invites until the second before expiry", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 699
			expect(scene.formations.invite(1, 2).ok):toBe(true)
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-1", nameId = "group_a", proposerName = "One" },
				feeCopper = 7,
			})
			expect(scene.balances[1]):toBe(43)
		end)
		it("refuses an invitation at expiry, records no invitation and refunds the fee at once", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 700
			expect(scene.formations.invite(1, 2)):toEqual(refusal("formation_expired"))
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(charter(scene.records, "event-1").feeState):toBe("refunded")
			expect(scene.formations.projection(1)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("invite_unknown"))
			expect(scene.formations.settle(1)):toEqual({ ok = true, state = nil, replayed = false, reason = nil })
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.formations.start(1, "group_b").ok):toBe(true)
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
		it("refuses consent without a display name as name_unavailable and keeps the invitation", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.names[2] = nil
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("name_unavailable"))
			scene.names[2] = "Two"
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("refuses consent from a user who joined a fellowship after the invitation as already_member", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.start(2, "group_b").ok)
			assert(scene.formations.invite(2, 4).ok)
			assert(scene.formations.answer(4, "consent").ok)
			assert(scene.formations.complete(2).ok)
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("already_member"))
			scene.names[2] = nil
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("name_unavailable"))
			expect(scene.balances[1]):toBe(43)
		end)
		it("refuses consent after a founder blocked the invited user and keeps the invitation and the hold", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.blocked[1] = { 2 }
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("blocked"))
			expect(charter(scene.records, "event-1").invited):toEqual({ 2 })
			expect(charter(scene.records, "event-1").founders):toEqual({ { userId = 1, name = "One" } })
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-1", nameId = "group_a", proposerName = "One" },
				feeCopper = 7,
			})
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			scene.blocked[1] = nil
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("refuses consent after the invited user blocked a founder and still lets them decline", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.blocked[2] = { 1 }
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("blocked"))
			expect(scene.formations.answer(2, "decline").ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
		end)
		it("consents as the last release did when the proposer moved realm or cannot be read", function()
			local moved = rig()
			assert(moved.formations.start(1, "group_a").ok)
			assert(moved.formations.invite(1, 2).ok)
			moved.realms[1] = "realm_b"
			expect(moved.formations.invite(1, 4)):toEqual(refusal("admission_denied"))
			expect(moved.formations.answer(2, "consent").ok):toBe(true)
			local away = rig()
			assert(away.formations.start(1, "group_a").ok)
			assert(away.formations.invite(1, 2).ok)
			away.unread[1] = true
			away.blocked[1] = { 2 }
			expect(away.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("names the proposer at consent, or a founder it can read when it cannot read the proposer", function()
			local scene = rig({ founders = 3 })
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.invite(1, 4).ok)
			table.clear(inviters)
			assert(scene.formations.answer(2, "consent").ok)
			expect(inviters):toEqual({ 1 })
			scene.blocked[2] = { 4 }
			expect(scene.formations.answer(4, "consent")):toEqual(refusal("blocked"))
			expect(inviters):toEqual({ 1, 1 })
			scene.unread[1] = true
			expect(scene.formations.answer(4, "consent")):toEqual(refusal("blocked"))
			expect(inviters):toEqual({ 1, 1, 2 })
			scene.unread[2] = true
			expect(scene.formations.answer(4, "consent").ok):toBe(true)
			expect(inviters):toEqual({ 1, 1, 2 })
		end)
		it("fails closed at consent when it can read a founder but not the consenting user", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.unread[2] = true
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("relations_missing"))
			scene.unread[2] = nil
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it(
			"refuses consent by a user moderation denies or who blocked a founder when no founder can be read",
			function()
				local scene = rig()
				assert(scene.formations.start(1, "group_a").ok)
				assert(scene.formations.invite(1, 2).ok)
				scene.unread[1] = true
				scene.ineligible[2] = true
				expect(scene.formations.answer(2, "consent")):toEqual(refusal("moderation_denied"))
				expect(charter(scene.records, "event-1").invited):toEqual({ 2 })
				expect(charter(scene.records, "event-1").founders):toEqual({ { userId = 1, name = "One" } })
				expect(scene.formations.complete(1).ok):toBe(false)
				scene.ineligible[2] = nil
				scene.blocked[2] = { 1 }
				expect(scene.formations.answer(2, "consent")):toEqual(refusal("blocked"))
				expect(charter(scene.records, "event-1").invited):toEqual({ 2 })
				scene.blocked[2] = { 9 }
				expect(scene.formations.answer(2, "consent").ok):toBe(true)

				local partly = rig({ founders = 3 })
				assert(partly.formations.start(1, "group_a").ok)
				assert(partly.formations.invite(1, 2).ok)
				assert(partly.formations.invite(1, 4).ok)
				assert(partly.formations.answer(2, "consent").ok)
				partly.unread[2] = true
				partly.blocked[4] = { 2 }
				expect(partly.formations.answer(4, "consent")):toEqual(refusal("blocked"))
				partly.blocked[4] = nil
				expect(partly.formations.answer(4, "consent").ok):toBe(true)

				local failed = rig()
				assert(failed.formations.start(1, "group_a").ok)
				assert(failed.formations.invite(1, 2).ok)
				failed.unread[1] = true
				failed.unread[2] = true
				failed.ineligible[2] = true
				expect(failed.formations.answer(2, "consent")):toEqual(refusal("relations_missing"))
				expect(charter(failed.records, "event-1").invited):toEqual({ 2 })
				expect(failed.ledger):toEqual({ "hold 1 event-1" })
				failed.unread[2] = nil
				expect(failed.formations.answer(2, "consent")):toEqual(refusal("moderation_denied"))
				failed.ineligible[2] = nil
				expect(failed.formations.answer(2, "consent").ok):toBe(true)

				local sourceless = rig()
				assert(sourceless.formations.start(1, "group_a").ok)
				assert(sourceless.formations.invite(1, 2).ok)
				sourceless.dropRelations()
				expect(sourceless.formations.answer(2, "consent").ok):toBe(true)
			end
		)
		it("refuses an invitation to a user whose own lists name a founder it cannot read", function()
			local scene = rig({ founders = 3 })
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.unread[2] = true
			scene.blocked[4] = { 2 }
			expect(scene.formations.invite(1, 4)):toEqual(refusal("blocked"))
			expect(charter(scene.records, "event-1").invited):toEqual({})
			scene.blocked[4] = { 9 }
			expect(scene.formations.invite(1, 4).ok):toBe(true)
		end)
		it("keeps the formation rules' reason for a consent already recorded, blocked or not", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			local invited = scene.formations.invite(1, 2)
			assert(invited.ok and invited.state ~= nil)
			assert(scene.records.applyFormation("event-1", {
				kind = "consent",
				eventId = "elsewhere",
				expectedRevision = invited.state.revision,
				actorUserId = 2,
				actorRealmId = "realm_a",
				actorName = "Two",
			}).ok)
			expect(scene.formations.answer(2, "consent").reason):toBe("already_consented")
			scene.blocked[1] = { 2 }
			expect(scene.formations.answer(2, "consent").reason):toBe("already_consented")
		end)
		it("keeps realm_mismatch for a consenting user who moved realm, blocked or not", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.realms[2] = "realm_b"
			scene.blocked[1] = { 2 }
			expect(scene.formations.answer(2, "consent").reason):toBe("realm_mismatch")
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
		it("refuses consent at expiry, makes no founder and refunds the proposer at once", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.counters.clock = 700
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("formation_expired"))
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.answer(2, "withdraw")):toEqual(refusal("invite_unknown"))
			expect(scene.formations.answer(2, "consent")):toEqual(refusal("invite_unknown"))
		end)
		it("answers a decline or a withdrawal at expiry with the cancelled, refunded charter", function()
			for _, answer in { { userId = 2, kind = "decline" }, { userId = 1, kind = "withdraw" } } do
				local scene = rig()
				assert(scene.formations.start(1, "group_a").ok)
				assert(scene.formations.invite(1, 2).ok)
				scene.counters.clock = 700
				local ended = scene.formations.answer(answer.userId, answer.kind)
				assert(ended.ok and ended.state ~= nil)
				expect(ended.state.phase):toBe("cancelled")
				expect(ended.state.feeState):toBe("refunded")
				expect(scene.balances[1]):toBe(50)
				expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			end
		end)
		it("cancels the charter on a decline, refunds the fee once and frees the proposer", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			local declined = scene.formations.answer(2, "decline")
			assert(declined.ok and declined.state ~= nil)
			expect(declined.state.phase):toBe("cancelled")
			expect(declined.state.feeState):toBe("refunded")
			expect(declined.state.formationId):toBe("event-1")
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
				expect(withdrawn.state.feeState):toBe("refunded")
				expect(scene.balances[1]):toBe(50)
				expect(scene.records.readProposerFormation(1).formationId):toBeNil()
				expect(scene.formations.complete(1)):toEqual(refusal("formation_unknown"))
			end
		end)
		it("keeps the invitation and the hold when a decline cannot be recorded", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			scene.faults.before = function(key: string, _count: number): string?
				return if key == CHARTER then "store_unavailable" else nil
			end
			expect(scene.formations.answer(2, "decline")):toEqual(refusal("store_unavailable"))
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-1", nameId = "group_a", proposerName = "One" },
				feeCopper = 7,
			})
			expect(scene.balances[1]):toBe(43)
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
		it("lets the proposer withdraw on a host that never saw the charter start", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			local elsewhere = scene.elsewhere()
			expect(elsewhere.answer(2, "withdraw")):toEqual(refusal("invite_unknown"))
			local withdrawn = elsewhere.answer(1, "withdraw")
			assert(withdrawn.ok and withdrawn.state ~= nil)
			expect(withdrawn.state.phase):toBe("cancelled")
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
		end)
		it("keeps a founder's own charter when they decline another charter's invitation", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.formations.start(4, "group_b").ok)
			assert(scene.formations.invite(4, 2).ok)
			local declined = scene.formations.answer(2, "decline")
			assert(declined.ok and declined.state ~= nil)
			expect(declined.state.formationId):toBe("event-5")
			expect(scene.balances[4]):toBe(50)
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
			expect(scene.formations.answer(2, "withdraw").ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
		end)
		it("keeps another charter's invitation when the invited founder withdraws from their own", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.formations.start(4, "group_b").ok)
			assert(scene.formations.invite(4, 2).ok)
			local withdrawn = scene.formations.answer(2, "withdraw")
			assert(withdrawn.ok and withdrawn.state ~= nil)
			expect(withdrawn.state.formationId):toBe("event-1")
			expect(scene.balances[1]):toBe(50)
			expect(scene.formations.projection(2)):toEqual({
				active = false,
				incoming = { formationId = "event-5", nameId = "group_b", proposerName = "Four" },
				feeCopper = 7,
			})
			expect(scene.formations.answer(2, "consent").ok):toBe(true)
		end)
		it("leaves a founder's newer charter in view when an older charter of theirs settles", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.formations.start(4, "group_b").ok)
			assert(scene.formations.invite(4, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.formations.answer(1, "withdraw").ok)
			expect(scene.formations.projection(2)):toEqual({
				active = true,
				phase = "forming",
				formationId = "event-5",
				nameId = "group_b",
				founders = { { userId = 4, displayName = "Four" }, { userId = 2, displayName = "Two" } },
				invitedCount = 0,
				needed = 0,
				expiresAtSec = 700,
				feeCopper = 7,
				feeState = "held",
				isProposer = false,
				canComplete = false,
				incoming = false,
			})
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
			expect(completed.founderUserId):toBeNil()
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
		it("names the unavailable founder, releases earlier claims and keeps the charter forming", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			local elsewhere = scene.records.claimMembership(2, "fellowship:elsewhere")
			assert(elsewhere.ok and elsewhere.membership ~= nil)
			expect(scene.formations.complete(1)):toEqual({
				ok = false,
				state = nil,
				replayed = false,
				reason = "founder_unavailable",
				founderUserId = 2,
			})
			expect(scene.records.readMembership(1).membership):toBeNil()
			expect(scene.notified):toEqual({})
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
			expect(charter(scene.records, "event-1").phase):toBe("forming")
			expect(charter(scene.records, "event-1").feeState):toBe("held")
			assert(scene.records.releaseMembership(2, elsewhere.membership).ok)
			local retried = scene.formations.complete(1)
			expect(retried.ok):toBe(true)
			expect(retried.fellowshipId):toBe("fellowship:event-1")
		end)
		it("names the first unavailable founder and releases nothing it did not claim", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			assert(scene.records.claimMembership(1, "fellowship:elsewhere").ok)
			local refused = scene.formations.complete(1)
			expect(refused.reason):toBe("founder_unavailable")
			expect(refused.founderUserId):toBe(1)
			local kept = scene.records.readMembership(1).membership
			assert(kept ~= nil)
			expect(kept.fellowshipId):toBe("fellowship:elsewhere")
			expect(scene.records.readMembership(2).membership):toBeNil()
		end)
		it("leaves a membership a founder gained elsewhere while a later founder's claim failed", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				if key ~= "member/2" then
					return nil
				end
				scene.faults.before = nil
				local claimed = scene.records.readMembership(1).membership
				assert(claimed ~= nil and claimed.fellowshipId == "fellowship:event-1" and claimed.pending)
				assert(scene.records.releaseMembership(1, claimed).ok)
				assert(scene.records.claimMembership(1, "fellowship:elsewhere").ok)
				return "store_unavailable"
			end
			local refused = scene.formations.complete(1)
			expect(refused.reason):toBe("founder_unavailable")
			expect(refused.founderUserId):toBe(2)
			local kept = scene.records.readMembership(1).membership
			assert(kept ~= nil)
			expect(kept.fellowshipId):toBe("fellowship:elsewhere")
		end)
		it("refuses completion at expiry, releases every claim and refunds the fee at once", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.counters.clock = 700
			expect(scene.formations.complete(1)):toEqual(refusal("formation_expired"))
			expect(scene.records.readMembership(1).membership):toBeNil()
			expect(scene.records.readMembership(2).membership):toBeNil()
			expect(scene.ledger):toEqual({ "hold 1 event-1", "refund 1 event-1" })
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.notified):toEqual({})
			expect(scene.formations.projection(2)):toEqual({ active = false, incoming = false, feeCopper = 7 })
			expect(scene.formations.complete(1)):toEqual(refusal("formation_unknown"))
		end)
		it("releases every claim when the charter changed under the completion", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			local forming = charter(scene.records, "event-1")
			scene.faults.before = function(key: string, _count: number): string?
				if key == CHARTER then
					scene.faults.before = nil
					assert(scene.records.applyFormation("event-1", {
						kind = "withdraw",
						eventId = "elsewhere-1",
						expectedRevision = forming.revision,
						actorUserId = 2,
					}).ok)
				end
				return nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("revision_conflict"))
			expect(scene.records.readMembership(1).membership):toBeNil()
			expect(scene.records.readMembership(2).membership):toBeNil()
			expect(scene.notified):toEqual({})
			expect(scene.formations.complete(1)):toEqual(refusal("formation_closed"))
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.balances[1]):toBe(50)
		end)
		it("keeps the claims for a retry when the completion fails and the charter cannot be read", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				if key == CHARTER then
					scene.faults.unreadable[CHARTER] = true
					return "store_unavailable"
				end
				return nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("store_unavailable"))
			for _, userId in { 1, 2 } do
				local claimed = scene.records.readMembership(userId).membership
				assert(claimed ~= nil)
				expect(claimed.fellowshipId):toBe("fellowship:event-1")
				expect(claimed.pending):toBe(true)
			end
			scene.faults.before = nil
			scene.faults.unreadable[CHARTER] = nil
			expect(scene.formations.complete(1).ok):toBe(true)
			expect(scene.notified):toEqual({ "fellowship:event-1" })
		end)
		it("founds the fellowship when the completion landed and only its answer was lost", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.lost = function(key: string, _count: number): boolean
				if key == CHARTER then
					scene.faults.lost = nil
					return true
				end
				return false
			end
			local completed = scene.formations.complete(1)
			assert(completed.ok and completed.state ~= nil)
			expect(completed.fellowshipId):toBe("fellowship:event-1")
			expect(completed.state.phase):toBe("completed")
			expect(scene.notified):toEqual({ "fellowship:event-1" })
			expect(scene.ledger):toEqual({ "hold 1 event-1", "commit 1 event-1" })
			local membership = scene.host.cachedMembership(2)
			assert(membership ~= nil)
			expect(membership.pending):toBe(false)
		end)
		it("claims again for a founder whose claim was released before a retried completion", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				return if key == FOUNDED then "store_unavailable" else nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("store_unavailable"))
			expect(scene.notified):toEqual({})
			expect(scene.host.settle(2)):toBeNil()
			expect(scene.records.readMembership(2).membership):toBeNil()
			scene.faults.before = nil
			local completed = scene.formations.complete(1)
			expect(completed.ok):toBe(true)
			for _, userId in { 1, 2 } do
				local membership = scene.host.cachedMembership(userId)
				assert(membership ~= nil)
				expect(membership.fellowshipId):toBe("fellowship:event-1")
				expect(membership.pending):toBe(false)
				local stored = scene.records.readMembership(userId).membership
				assert(stored ~= nil)
				expect(stored.pending):toBe(false)
			end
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
			expect(swept.state.feeState):toBe("refunded")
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
		it("commits no fee and keeps the pointer while the fellowship cannot be written, then founds it", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				return if key == FOUNDED then "store_unavailable" else nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("store_unavailable"))
			expect(scene.formations.settle(1)):toEqual(refusal("store_unavailable"))
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
			expect(scene.formations.start(1, "group_b")):toEqual(refusal("formation_settling"))
			expect(scene.records.readMembership(1).membership):toBeNil()
			expect(scene.notified):toEqual({})
			scene.faults.before = nil
			local settled = scene.formations.settle(1)
			assert(settled.ok and settled.state ~= nil)
			expect(settled.state.phase):toBe("completed")
			expect(scene.records.read("fellowship:event-1").ok):toBe(true)
			expect(scene.ledger):toEqual({ "hold 1 event-1", "commit 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
			expect(scene.notified):toEqual({ "fellowship:event-1" })
			for _, userId in { 1, 2 } do
				local stored = scene.records.readMembership(userId).membership
				assert(stored ~= nil)
				expect(stored.fellowshipId):toBe("fellowship:event-1")
				expect(stored.pending):toBe(false)
				local adopted = scene.host.cachedMembership(userId)
				assert(adopted ~= nil)
				expect(adopted.pending):toBe(false)
			end
			expect(scene.formations.settle(1)):toEqual({ ok = true, state = nil, replayed = false, reason = nil })
			expect(scene.notified):toEqual({ "fellowship:event-1" })
		end)
		it("commits no fee while it cannot read whether the fellowship exists", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				return if key == FOUNDED then "store_unavailable" else nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("store_unavailable"))
			scene.faults.before = nil
			scene.faults.unreadable[FOUNDED] = true
			expect(scene.formations.settle(1)):toEqual(refusal("store_unavailable"))
			expect(scene.ledger):toEqual({ "hold 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
			scene.faults.unreadable[FOUNDED] = nil
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.records.read("fellowship:event-1").ok):toBe(true)
			expect(scene.ledger):toEqual({ "hold 1 event-1", "commit 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
		end)
		it("settles a completed charter whose fellowship was founded elsewhere meanwhile", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			assert(scene.formations.invite(1, 2).ok)
			assert(scene.formations.answer(2, "consent").ok)
			scene.faults.before = function(key: string, _count: number): string?
				return if key == FOUNDED then "store_unavailable" else nil
			end
			expect(scene.formations.complete(1)):toEqual(refusal("store_unavailable"))
			scene.faults.before = function(key: string, _count: number): string?
				if key == FOUNDED then
					scene.faults.before = nil
					assert(scene.records.foundFromFormation(charter(scene.records, "event-1")).ok)
				end
				return nil
			end
			expect(scene.formations.settle(1).ok):toBe(true)
			expect(scene.ledger):toEqual({ "hold 1 event-1", "commit 1 event-1" })
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
		end)
		it("keeps the proposer pointer until the refund is recorded on the charter", function()
			local scene = rig()
			assert(scene.formations.start(1, "group_a").ok)
			scene.counters.clock = 700
			scene.faults.before = function(key: string, count: number): string?
				return if key == CHARTER and count == 4 then "store_unavailable" else nil
			end
			local swept = scene.formations.settle(1)
			assert(swept.ok and swept.state ~= nil)
			expect(swept.state.phase):toBe("cancelled")
			expect(swept.state.feeState):toBe("held")
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBe("event-1")
			scene.faults.before = nil
			local settled = scene.formations.settle(1)
			assert(settled.ok and settled.state ~= nil)
			expect(settled.state.feeState):toBe("refunded")
			expect(scene.balances[1]):toBe(50)
			expect(scene.records.readProposerFormation(1).formationId):toBeNil()
		end)
	end)
end
