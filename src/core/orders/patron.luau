--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Order = {
	orderId: string,
	realmId: string,
	itemId: string,
	count: number,
	payout: number,
	label: string,
}

export type Catalog = {
	weeklyCoinCap: number,
	orders: { [string]: Order },
	ordered: { Order },
}

type Receipt = { turnInId: string, payout: number }

export type State = {
	schemaVersion: number,
	weekIndex: number,
	paidThisWeek: number,
	carry: number,
	receiptOrder: { { turnInId: string, payout: number } },
}

export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	payout: number,
	consume: number,
	itemId: string?,
}

export type Config = {
	weekSec: number,
	weekAnchorSec: number,
	receiptWindow: number,
	maxId: number,
	maxOrders: number,
	maxCount: number,
	maxCoin: number,
	maxTime: number,
	realms: { [string]: boolean },
}

local SCHEMA_VERSION = 1
local ORDER_FIELDS = Fields.set("orderId", "realmId", "itemId", "count", "payout", "label")
local STATE_FIELDS = Fields.set("schemaVersion", "weekIndex", "paidThisWeek", "carry", "receiptOrder")
local RECEIPT_FIELDS = Fields.set("turnInId", "payout")
local TURN_IN_FIELDS = Fields.set("turnInId", "orderId", "realmId", "held", "atSec")

local freezeDeep, need = Value.freezeDeep, Read.need

local function outcome(state: State?, replayed: boolean, reason: string?, order: Order?): Result
	local result: Result = {
		ok = reason == nil,
		state = state,
		replayed = replayed,
		reason = reason,
		payout = if order ~= nil then order.payout else 0,
		consume = if order ~= nil then order.count else 0,
		itemId = if order ~= nil then order.itemId else nil,
	}
	return freezeDeep(result)
end

local function refused(reason: string): Result
	return outcome(nil, false, reason, nil)
end

local function rolled(state: State, catalog: Catalog, week: number): State
	if week <= state.weekIndex then
		return state
	end
	local cap = catalog.weeklyCoinCap
	if state.weekIndex ~= 0 or state.paidThisWeek ~= 0 or state.carry ~= 0 then
		state.carry = if week == state.weekIndex + 1
			then math.clamp(cap + state.carry - state.paidThisWeek, 0, cap)
			else cap
	end
	state.weekIndex = week
	state.paidThisWeek = 0
	return state
end

local System = {}

function System.patron(config: Config)
	local WEEK_SEC = config.weekSec
	local WEEK_ANCHOR_SEC = config.weekAnchorSec
	local RECEIPT_WINDOW = config.receiptWindow
	local MAX_ID = config.maxId
	local MAX_ORDERS = config.maxOrders
	local MAX_COUNT = config.maxCount
	local MAX_COIN = config.maxCoin
	local MAX_TIME = config.maxTime
	local REALMS = config.realms
	local MAX_WEEK = math.floor(MAX_TIME / WEEK_SEC)

	local function identity(value: unknown): string?
		return Value.opaque(value, MAX_ID)
	end

	local function readReceipt(value: unknown): Receipt
		local raw = need(Value.record(value, RECEIPT_FIELDS, false, false))
		return {
			turnInId = need(identity(raw.turnInId)),
			payout = need(Value.whole(raw.payout, 1, MAX_COIN)),
		}
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			Read.check(raw.schemaVersion == SCHEMA_VERSION)
			return {
				schemaVersion = SCHEMA_VERSION,
				weekIndex = need(Value.whole(raw.weekIndex, 0, MAX_WEEK)),
				paidThisWeek = need(Value.whole(raw.paidThisWeek, 0, MAX_COIN * 2)),
				carry = need(Value.whole(raw.carry, 0, MAX_COIN)),
				receiptOrder = need(
					Read.uniqueArrayOf(
						raw.receiptOrder,
						RECEIPT_WINDOW,
						readReceipt,
						function(receipt: Receipt): unknown
							return receipt.turnInId
						end,
						false
					)
				),
			}
		end)
	end

	local PatronOrderCore = {}

	function PatronOrderCore.catalog(value: unknown): (Catalog?, string?)
		local raw: Value.Raw = Value.raw(value) or {}
		local weeklyCoinCap = Value.whole(raw.weeklyCoinCap, 1, MAX_COIN)
		local rows = Value.dense(raw.orders, MAX_ORDERS)
		if weeklyCoinCap == nil or rows == nil or #rows == 0 then
			return nil, "catalog_invalid"
		end
		local ordered = Read.uniqueArrayOf(raw.orders, MAX_ORDERS, function(row: unknown): Order?
			return Read.from(Value.record(row, ORDER_FIELDS, false, false), function(order): Order
				return {
					orderId = need(identity(order.orderId)),
					realmId = need(Read.known(REALMS, order.realmId)),
					itemId = need(identity(order.itemId)),
					count = need(Value.whole(order.count, 1, MAX_COUNT)),
					payout = need(Value.whole(order.payout, 1, weeklyCoinCap)),
					label = need(identity(order.label)),
				}
			end)
		end, function(order: Order): unknown
			return order.orderId
		end)
		if ordered == nil then
			return nil, "order_invalid"
		end
		local orders: { [string]: Order } = {}
		for _, order in ordered do
			orders[order.orderId] = order
		end
		return freezeDeep({ weeklyCoinCap = weeklyCoinCap, orders = orders, ordered = ordered }), nil
	end

	function PatronOrderCore.emptyState(): State
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			weekIndex = 0,
			paidThisWeek = 0,
			carry = 0,
			receiptOrder = {},
		})
	end

	function PatronOrderCore.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	function PatronOrderCore.weekOf(atSec: number): number
		return math.max(0, math.floor((atSec - WEEK_ANCHOR_SEC) / WEEK_SEC))
	end

	function PatronOrderCore.allowance(value: unknown, catalogValue: Catalog, atSec: number): number?
		local state = copyState(value)
		if state == nil or type(catalogValue) ~= "table" or not Shape.whole(atSec, 0, MAX_TIME) then
			return nil
		end
		local current = rolled(state, catalogValue, PatronOrderCore.weekOf(atSec))
		return math.max(0, catalogValue.weeklyCoinCap + current.carry - current.paidThisWeek)
	end

	function PatronOrderCore.turnIn(previous: unknown, catalog: Catalog, turnInValue: unknown): Result
		local state = copyState(previous)
		if state == nil or type(catalog) ~= "table" then
			return refused("state_invalid")
		end
		local turnIn = Value.record(turnInValue, TURN_IN_FIELDS, true)
		if turnIn == nil then
			return refused("turn_in_invalid")
		end
		local turnInId = identity(turnIn.turnInId)
		local held = Value.whole(turnIn.held, 0, MAX_COIN)
		local atSec = Value.whole(turnIn.atSec, 0, MAX_TIME)
		if turnInId == nil or held == nil or atSec == nil then
			return refused("turn_in_invalid")
		end
		for _, receipt in state.receiptOrder do
			if receipt.turnInId == turnInId then
				return outcome(state, true, nil, nil)
			end
		end
		local order = catalog.orders[assert(Shape.string(turnIn.orderId))]
		if order == nil then
			return refused("order_unknown")
		end
		if order.realmId ~= turnIn.realmId then
			return refused("realm_foreign")
		end
		if held < order.count then
			return refused("goods_insufficient")
		end
		rolled(state, catalog, PatronOrderCore.weekOf(atSec))
		if state.paidThisWeek + order.payout > catalog.weeklyCoinCap + state.carry then
			return refused("weekly_cap_reached")
		end
		state.paidThisWeek += order.payout
		Receipts.push(state.receiptOrder, { turnInId = turnInId, payout = order.payout }, RECEIPT_WINDOW)
		return outcome(state, false, nil, order)
	end

	return freezeDeep(PatronOrderCore)
end

return table.freeze(System)
