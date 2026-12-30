--!strict

local Receipt = require("../../../core/trade/receipt")
local Spec = require("../../../../tools/fixtures/spec")
local Trade = require("../../trade")
local TradeHost = require("../../../../tools/fixtures/trade-host")
local Transfer = require("../../profile-transfer")

export type Profile = TradeHost.Profile
export type Change = (Receipt.Projected?) -> Receipt.Projected?
export type Dependencies = {
	profiles: {
		profileOf: (Trade.Context) -> Profile?,
		update: (Trade.Context, (Profile) -> Profile?) -> (),
		save: (Trade.Context) -> boolean,
	},
	receipts: {
		getOutcome: (string) -> Trade.ReceiptOutcome,
		updateOutcome: (string, Change) -> Trade.ReceiptOutcome,
	},
	contextFor: (number) -> Trade.Context?,
	playerFor: (number) -> Trade.Subject?,
	positionFor: (number) -> Trade.Location?,
	allowed: (number) -> boolean,
	tradeable: (number, Profile, string, number) -> boolean,
	newId: () -> string,
	clock: () -> number,
	schedule: ((number, () -> ()) -> ())?,
}
export type World = {
	now: number,
	sequence: number,
	profiles: { [number]: Profile },
	durable: { [number]: Profile },
	contexts: { [number]: Trade.Context? },
	players: { [number]: Trade.Subject? },
	positions: { [number]: { x: number, y: number, z: number } },
	receipts: { [string]: Receipt.Projected },
	failSave: { [number]: boolean? },
	unconfirmed: boolean,
	ambiguous: boolean,
	readBlocked: boolean,
	onSave: ((number) -> ())?,
	onReceiptWrite: ((Receipt.Projected) -> ())?,
	scheduled: { () -> () },
	deps: Dependencies,
	hub: Trade.Hub,
}

local UNREAD: Trade.ReceiptOutcome = table.freeze({ ok = false, value = nil })

local function copy(profile: Profile): Profile
	local account = table.clone(profile.account)
	local pending: { [string]: Receipt.Pointer } = account.pending or {}
	account.inventory, account.pending = table.clone(account.inventory), table.clone(pending)
	return { account = account, recorded = table.clone(profile.recorded), group = profile.group }
end

local function hub(deps: Dependencies): Trade.Hub
	return TradeHost.host.hub({
		profiles = deps.profiles,
		receipts = deps.receipts,
		contextFor = deps.contextFor,
		playerFor = deps.playerFor,
		positionFor = deps.positionFor,
		allowed = function(id: number): boolean
			return deps.allowed(id)
		end,
		tradeable = deps.tradeable,
		itemFor = function(itemId: string): { read label: string }?
			return { label = itemId }
		end,
		nameFor = function(id: number): string?
			return "Player " .. id
		end,
		clock = function(): number
			return deps.clock()
		end,
		newId = deps.newId,
		schedule = deps.schedule,
	})
end

local function world(): World
	local w: World
	local function leased(context: Trade.Context): boolean
		return Transfer.sameSession(w.contexts[context.userId], context)
	end
	local deps: Dependencies = {
		profiles = {
			profileOf = function(context: Trade.Context): Profile?
				return if leased(context) then w.profiles[context.userId] else nil
			end,
			update = function(context: Trade.Context, apply: (Profile) -> Profile?)
				assert(leased(context), "stale lease must not update")
				w.profiles[context.userId] = apply(w.profiles[context.userId]) or w.profiles[context.userId]
			end,
			save = function(context: Trade.Context): boolean
				if w.failSave[context.userId] then
					return false
				end
				w.durable[context.userId] = copy(w.profiles[context.userId])
				local hook = w.onSave
				if hook ~= nil then
					hook(context.userId)
				end
				return not w.unconfirmed
			end,
		},
		receipts = {
			getOutcome = function(key: string): Trade.ReceiptOutcome
				return if w.readBlocked then UNREAD else { ok = true, value = w.receipts[key] }
			end,
			updateOutcome = function(key: string, apply: Change): Trade.ReceiptOutcome
				local nextValue = apply(w.receipts[key])
				if nextValue == nil then
					return { ok = false, value = nil, reason = "callback_cancelled" }
				end
				w.receipts[key] = nextValue
				local hook = w.onReceiptWrite
				if hook ~= nil then
					hook(nextValue)
				end
				if w.ambiguous then
					w.ambiguous = false
					return { ok = false, value = nil, reason = "ambiguous" }
				end
				return { ok = true, value = nextValue }
			end,
		},
		contextFor = function(userId: number): Trade.Context?
			return w.contexts[userId]
		end,
		playerFor = function(userId: number): Trade.Subject?
			return w.players[userId]
		end,
		positionFor = function(userId: number): Trade.Location?
			return w.positions[userId]
		end,
		allowed = Spec.always(true),
		tradeable = function(_userId: number, _profile: Profile, itemId: string, _count: number): boolean
			return itemId == "ore" or itemId == "wood"
		end,
		newId = function(): string
			w.sequence += 1
			return "exchange-" .. w.sequence
		end,
		clock = function(): number
			return w.now
		end,
		schedule = function(_seconds: number, callback: () -> ())
			table.insert(w.scheduled, callback)
		end,
	}
	local built: World = {
		now = 100,
		sequence = 0,
		profiles = { [11] = TradeHost.profile(100, { ore = 3 }), [20] = TradeHost.profile(100, { wood = 2 }) },
		durable = {},
		contexts = { [11] = Spec.context(11), [20] = Spec.context(20) },
		players = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		positions = { [11] = { x = 0, y = 0, z = 0 }, [20] = { x = 6, y = 0, z = 0 } },
		receipts = {},
		failSave = {},
		unconfirmed = false,
		ambiguous = false,
		readBlocked = false,
		scheduled = {},
		deps = deps,
		hub = hub(deps),
	}
	w = built
	return built
end

return table.freeze({ UNREAD = UNREAD, copy = copy, world = world, hub = hub })
