--!strict

local Economy = require("./internal/economy-host")
local Exchange = require("../core/trade/exchange")
local Fields = require("../core/internal/fields")
local HubSession = require("./internal/hub-session")
local RateWindow = require("../core/internal/rate-window")
local Read = require("../core/internal/read")
local ReceiptTypes = require("../core/trade/receipt")
local Receipts = require("../core/internal/receipts")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")

export type Subject = { read UserId: number }
export type Location = { read x: number, read y: number, read z: number }
export type Context = Transfer.Identity
export type Account = {
	coin: number,
	inventory: { [string]: number },
	pending: { [string]: ReceiptTypes.Pointer }?,
}
export type State = Exchange.State & { sessions: { [number]: Context }?, characters: { [number]: string }? }
export type ReceiptOutcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Dependencies<P, Surface> = {
	read profiles: Surface,
	read receipts: {
		read getOutcome: (string) -> ReceiptOutcome,
		read updateOutcome: (string, (ReceiptTypes.Projected?) -> ReceiptTypes.Projected?) -> ReceiptOutcome,
	},
	read contextFor: (number) -> Context?,
	read playerFor: (number) -> Subject?,
	read positionFor: (number) -> Location?,
	read allowed: (number) -> boolean,
	read tradeable: (number, P, string, number) -> boolean,
	read newId: () -> string,
	read clock: () -> number,
	read identity: ((Subject) -> unknown)?,
	read schedule: ((number, () -> ()) -> ())?,
}
export type Result = {
	ok: boolean,
	reason: string?,
	pending: boolean?,
	tradeId: string?,
	state: State?,
	outcomes: { [string]: Result }?,
}
export type Service = {
	read intent: (Subject, unknown) -> Result,
	read recover: (string, number?) -> Result,
	read admit: (number) -> Result,
	read playerRemoving: (Subject) -> Result,
	read sweepExpired: () -> number,
	read state: (string) -> State?,
	read stateFor: (number) -> State?,
}
export type ExchangeOps = {
	read offer: (unknown) -> Exchange.Offer?,
	read empty: (string, number, number) -> Exchange.State?,
	read step: (Exchange.State, number, unknown) -> (Exchange.State?, string?),
	read settled: (Exchange.State) -> Exchange.State?,
}
export type ReceiptOps = {
	read project: (unknown) -> ReceiptTypes.Projected?,
	read wire: (unknown) -> ReceiptTypes.Wire?,
}
export type Effect<P> = (P) -> (P?, string?)
export type Config<P, Surface> = {
	read exchange: ExchangeOps,
	read receipts: ReceiptOps,
	read account: (P) -> Account,
	read withAccount: (P, Account) -> P,
	read capacity: (P) -> number,
	read entries: ({ [string]: number }) -> number,
	read unboundCount: (P, string) -> number,
	read related: (P, P) -> boolean,
	read recorded: (P, string) -> boolean,
	read profileFor: (Surface, (number) -> Context?, number) -> (P?, Context?),
	read commit: (Surface, Context, string, Effect<P>) -> Transfer.Result,
	read receiptKey: (string) -> string,
	read transactionId: (string, string, number) -> string,
	read maxCoin: number,
	read maxUserId: number,
	read maxStack: number,
	read maxDistance: number,
	read idLimit: number,
	read maxRecoverySlots: number,
	read maxCompleted: number,
	read rateWindowSec: number,
	read rateLimit: number,
	read tradeTtlSec: number,
	read intentRemote: string?,
}
export type Host<P, Surface> = {
	read create: (Dependencies<P, Surface>) -> (Service?, string?),
	read mount: (MountDependencies<P, Surface>) -> (Mounted?, string?),
	read hub: (HubDependencies<P, Surface>) -> Hub,
	read MAX_DISTANCE: number,
	read RATE_LIMIT: number,
	read TRADE_TTL_SEC: number,
}
export type Bus = {
	read serve: (string, (Subject, unknown) -> ()) -> () -> (),
}
export type MountDependencies<P, Surface> = Dependencies<P, Surface> & {
	read bus: Bus,
	read result: (Subject, Result) -> (),
	read onProfileAdmitted: ((number) -> Result) -> () -> (),
	read onPlayerRemoving: ((Subject) -> Result) -> () -> (),
	read paused: (() -> boolean)?,
}
export type Mounted = { read service: Service, read dispose: () -> () }
export type HubItem = { itemId: string, label: string, count: number }
export type HubOffer = { coin: number, items: { HubItem } }
export type HubReply = { ok: boolean, pending: boolean?, reason: string?, phase: string? }
export type HubParticipant = { userId: number, displayName: string }
export type HubState = {
	tradeId: string,
	revision: number,
	phase: string,
	expiresAt: number?,
	players: { HubParticipant },
	offers: { [string]: HubOffer },
	locks: { [string]: boolean },
	confirms: { [string]: boolean },
}
export type View = {
	viewerUserId: number,
	coin: number,
	items: { HubItem },
	state: HubState | false,
	pendingId: string | false,
	reply: HubReply | false,
}
export type HubDependencies<P, Surface> = Dependencies<P, Surface> & {
	read itemFor: (string) -> { read label: string }?,
	read nameFor: ((number) -> string?)?,
	read absentName: string?,
	read unknownItem: string?,
}
export type Hub = {
	read projection: (number) -> View?,
	read intent: (Subject, unknown) -> Result,
	read forget: (number, Subject) -> (),
}

local INTENT_FIELDS = Fields.set("kind", "targetUserId", "tradeId", "revision", "offer")
local OPEN_FIELDS = Fields.set("kind", "targetUserId")

local function configure<P, Surface>(config: Config<P, Surface>): Host<P, Surface>
	config = table.freeze(table.clone(config))
	assert(
		config.intentRemote == nil or (type(config.intentRemote) == "string" and config.intentRemote ~= ""),
		"invalid trade remote"
	)
	Economy.bounds(
		"invalid trade bound",
		config.maxUserId,
		config.maxStack,
		config.idLimit,
		config.maxRecoverySlots,
		config.maxCompleted,
		config.rateLimit
	)
	assert(Value.whole(config.maxCoin, 0, 9007199254740991) ~= nil, "invalid trade coin bound")
	assert(Value.finite(config.maxDistance) and config.maxDistance >= 0, "invalid trade distance")
	assert(Value.finite(config.rateWindowSec) and config.rateWindowSec > 0, "invalid trade rate window")
	assert(Value.finite(config.tradeTtlSec) and config.tradeTtlSec > 0, "invalid trade lifetime")
	type Profile = P
	type Deps = Dependencies<P, Surface>
	type Offer = Exchange.Offer
	type TradeReceipt = ReceiptTypes.Projected
	type CommitResult = Transfer.Result
	type ProfileEffect = Effect<P>
	local TradeCore = config.exchange
	local Receipt = config.receipts
	local accountOf = config.account
	local sameSession = Transfer.sameSession
	local MAX_GOLD = config.maxCoin
	local MAX_USER_ID = config.maxUserId
	local MAX_STACK = config.maxStack
	local TRADE_TTL_SEC = config.tradeTtlSec

	local function withPointers(profile: Profile, pointers: { [string]: ReceiptTypes.Pointer }): Profile
		local account = table.clone(accountOf(profile))
		account.pending = pointers
		return config.withAccount(profile, account)
	end

	local function withoutPointer(target: Profile, source: Profile, tradeId: string): Profile
		local pointers = table.clone(accountOf(source).pending or {})
		pointers[tradeId] = nil
		return withPointers(target, pointers)
	end

	local function refused(reason: string?, pending: boolean?): Result
		return { ok = false, pending = pending, reason = reason }
	end

	local function hosted(state: Exchange.State, prior: State?): State
		return {
			tradeId = state.tradeId,
			expiresAt = state.expiresAt,
			players = state.players,
			phase = state.phase,
			revision = state.revision,
			offers = state.offers,
			locks = state.locks,
			confirms = state.confirms,
			sessions = if prior ~= nil then prior.sessions else nil,
			characters = if prior ~= nil then prior.characters else nil,
		}
	end

	local function itemCount(inventory: unknown, itemId: string): number?
		local raw = Value.raw(inventory)
		return if raw == nil then nil else Value.whole(raw[itemId] or 0, 0, MAX_STACK)
	end

	local function profileFor(deps: Deps, userId: number): (Profile?, Context?)
		return config.profileFor(deps.profiles, deps.contextFor, userId)
	end

	local function itemRoom(profile: Profile, outgoing: Offer, incoming: Offer): boolean
		local inventory = accountOf(profile).inventory
		if type(inventory) ~= "table" then
			return false
		end
		local deltas: { [string]: number } = {}
		for _, stack in outgoing.items do
			deltas[stack.itemId] = (deltas[stack.itemId] or 0) - stack.count
		end
		for _, stack in incoming.items do
			deltas[stack.itemId] = (deltas[stack.itemId] or 0) + stack.count
		end
		local entries = 0
		for itemId, count in inventory do
			if type(itemId) ~= "string" or Value.whole(count, 1, MAX_STACK) == nil then
				return false
			end
			entries += 1
		end
		for itemId, delta in deltas do
			local before = itemCount(inventory, itemId)
			if before == nil then
				return false
			end
			local after = before + delta
			if after < 0 or after > MAX_STACK then
				return false
			end
			if before == 0 and after > 0 then
				entries += 1
			elseif before > 0 and after == 0 then
				entries -= 1
			end
		end
		return entries <= math.max(config.capacity(profile), config.entries(accountOf(profile).inventory))
	end

	local function debit(profile: Profile, offer: Offer): (Profile?, string?)
		if
			type(accountOf(profile).inventory) ~= "table"
			or Value.whole(accountOf(profile).coin, 0, MAX_GOLD) == nil
			or accountOf(profile).coin < offer.coin
		then
			return nil, "coin_insufficient"
		end
		local inventory = table.clone(accountOf(profile).inventory)
		for _, stack in offer.items do
			local before = itemCount(inventory, stack.itemId)
			if before == nil or before < stack.count or config.unboundCount(profile, stack.itemId) < stack.count then
				return nil, "goods_insufficient"
			end
			inventory[stack.itemId] = if before == stack.count then nil else before - stack.count
		end
		local updated = table.clone(accountOf(profile))
		updated.coin = accountOf(profile).coin - offer.coin
		updated.inventory = inventory
		return config.withAccount(profile, updated), nil
	end

	local function credit(profile: Profile, offer: Offer): (Profile?, string?)
		if
			type(accountOf(profile).inventory) ~= "table"
			or Value.whole(accountOf(profile).coin, 0, MAX_GOLD) == nil
			or accountOf(profile).coin + offer.coin > MAX_GOLD
		then
			return nil, "coin_overflow"
		end
		local inventory = table.clone(accountOf(profile).inventory)
		local entries = Read.count(inventory)
		for _, stack in offer.items do
			local before = itemCount(inventory, stack.itemId)
			if before == nil or before + stack.count > MAX_STACK then
				return nil, "goods_overflow"
			end
			if before == 0 then
				entries += 1
			end
			inventory[stack.itemId] = before + stack.count
		end
		if entries > config.maxRecoverySlots then
			return nil, "inventory_full"
		end
		local updated = table.clone(accountOf(profile))
		updated.coin = accountOf(profile).coin + offer.coin
		updated.inventory = inventory
		return config.withAccount(profile, updated), nil
	end

	local function holdWithPointer(profile: Profile, offer: Offer, receipt: TradeReceipt): (Profile?, string?)
		local pending = accountOf(profile).pending
		if pending ~= nil and type(pending) ~= "table" then
			return nil, "pending_trade_invalid"
		end
		for otherId in pending or {} do
			if otherId ~= receipt.tradeId then
				return nil, "pending_trade"
			end
		end
		local updated, reason = debit(profile, offer)
		if updated == nil then
			return nil, reason
		end
		local pointers = table.clone(pending or {})
		pointers[receipt.tradeId] = { tradeId = receipt.tradeId, receipt = assert(Receipt.wire(receipt)) }
		return withPointers(updated, pointers), nil
	end

	local function receiptRead(deps: Deps, tradeId: string): (TradeReceipt?, boolean, string?)
		local ok, result = pcall(deps.receipts.getOutcome, config.receiptKey(tradeId))
		if not ok or result.ok ~= true then
			return nil,
				false,
				if ok and result.reason == "receipt_invalid" then "receipt_invalid" else "receipt_unavailable"
		end
		local receipt = Receipt.project(result.value)
		if result.value ~= nil and receipt == nil then
			return nil, false, "receipt_invalid"
		end
		return receipt, true, nil
	end

	local function enter(from: string, phase: "committed" | "resolved" | "cancelled"): (TradeReceipt?) -> TradeReceipt?
		return function(current: TradeReceipt?): TradeReceipt?
			if current == nil or current.phase ~= from then
				return nil
			end
			local nextReceipt = table.clone(current)
			nextReceipt.phase = phase
			return nextReceipt
		end
	end

	local function receiptWrite(
		deps: Deps,
		tradeId: string,
		phase: string,
		make: (TradeReceipt?) -> TradeReceipt?
	): TradeReceipt?
		local key = config.receiptKey(tradeId)
		local ok, result = pcall(function()
			return deps.receipts.updateOutcome(key, function(raw: unknown): TradeReceipt?
				local current = if raw ~= nil then Receipt.project(raw) else nil
				return if raw ~= nil and current == nil then nil else make(current)
			end)
		end)
		local readback = if ok and result.ok then Receipt.project(result.value) else nil
		if readback ~= nil and readback.phase == phase then
			return readback
		end
		local read = receiptRead(deps, tradeId)
		return if read ~= nil and read.phase == phase then read else nil
	end

	local function validReceipt(receiptValue: unknown, tradeId: string, state: State?): boolean
		local receipt = Receipt.project(receiptValue)
		if receipt == nil or receipt.tradeId ~= tradeId then
			return false
		end
		if state == nil then
			return true
		end
		for _, userId in receipt.players do
			local original = state.offers[userId]
			if
				(state.characters ~= nil and receipt.characters[userId] ~= state.characters[userId])
				or original == nil
				or not Economy.sameGoods(original, receipt.offers[userId])
			then
				return false
			end
		end
		return receipt.revision == state.revision
			and receipt.expiresAt == state.expiresAt
			and receipt.players[1] == state.players[1]
			and receipt.players[2] == state.players[2]
	end

	local function present(deps: Deps, firstId: number, secondId: number): boolean
		local first = deps.playerFor(firstId)
		local second = deps.playerFor(secondId)
		local firstProfile, firstContext = profileFor(deps, firstId)
		local secondProfile, secondContext = profileFor(deps, secondId)
		if
			first == nil
			or second == nil
			or firstProfile == nil
			or secondProfile == nil
			or not config.related(firstProfile, secondProfile)
			or not deps.allowed(firstId)
			or not deps.allowed(secondId)
			or deps.playerFor(firstId) ~= first
			or deps.playerFor(secondId) ~= second
			or not sameSession(firstContext, deps.contextFor(firstId))
			or not sameSession(secondContext, deps.contextFor(secondId))
		then
			return false
		end
		firstProfile = profileFor(deps, firstId)
		secondProfile = profileFor(deps, secondId)
		local from, to = deps.positionFor(firstId), deps.positionFor(secondId)
		return firstProfile ~= nil
			and secondProfile ~= nil
			and config.related(firstProfile, secondProfile)
			and from ~= nil
			and to ~= nil
			and type(from.x) == "number"
			and type(from.y) == "number"
			and type(from.z) == "number"
			and type(to.x) == "number"
			and type(to.y) == "number"
			and type(to.z) == "number"
			and Economy.within(from, to, config.maxDistance)
	end

	local function inadmissible(deps: Deps, state: State): string?
		local firstId, secondId = state.players[1], state.players[2]
		if not present(deps, firstId, secondId) then
			return "trade_unavailable"
		end
		for _, userId in state.players do
			local profile = profileFor(deps, userId)
			if profile == nil then
				return "trade_unavailable"
			end
			local offer = state.offers[userId]
			local incoming = state.offers[if userId == firstId then secondId else firstId]
			if not itemRoom(profile, offer, incoming) then
				return "capacity_or_ownership"
			end
			if
				Value.whole(accountOf(profile).coin, 0, MAX_GOLD) == nil
				or accountOf(profile).coin < offer.coin
				or accountOf(profile).coin - offer.coin + incoming.coin > MAX_GOLD
			then
				return "coin_insufficient"
			end
			for _, stack in offer.items do
				if not deps.tradeable(userId, profile, stack.itemId, stack.count) then
					return "item_bound"
				end
			end
		end
		return nil
	end

	local TradeService = {}

	function TradeService.create(depsValue: Deps): (Service?, string?)
		local deps = depsValue
		if
			type(deps) ~= "table"
			or type(deps.profiles) ~= "table"
			or type(deps.receipts) ~= "table"
			or type(deps.receipts.getOutcome) ~= "function"
			or type(deps.receipts.updateOutcome) ~= "function"
			or type(deps.contextFor) ~= "function"
			or type(deps.playerFor) ~= "function"
			or type(deps.positionFor) ~= "function"
			or type(deps.allowed) ~= "function"
			or type(deps.tradeable) ~= "function"
			or type(deps.newId) ~= "function"
			or type(deps.clock) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local trades: { [string]: State } = {}
		local active: { [number]: string } = {}
		local inFlight: { [string]: boolean } = {}
		local recoverySessions: { [string]: { [number]: Context | false } } = {}
		local cancelRequested: { [string]: boolean } = {}
		local completed: { string } = {}
		local rates: RateWindow.Rates = {}
		local rate = RateWindow.create(rates, function(): number
			return deps.clock()
		end, config.rateWindowSec, config.rateLimit)

		local function actorOf(player: Subject): number?
			local ok, userId = pcall(function(): unknown
				return if deps.identity ~= nil then deps.identity(player) else player.UserId
			end)
			return if ok then Value.whole(userId, 1, MAX_USER_ID) else nil
		end

		local function recoveryCurrent(tradeId: string, participantId: number?): boolean
			local sessions: { [number]: Context | false } = recoverySessions[tradeId] or {}
			for userId, context in sessions do
				if participantId ~= nil and userId ~= participantId then
					continue
				end
				local current = deps.contextFor(userId)
				if
					(context == false and current ~= nil) or (context ~= false and not sameSession(context, current))
				then
					return false
				end
			end
			return true
		end

		local function commit(
			tradeId: string,
			receipt: TradeReceipt,
			userId: number,
			phase: string,
			effect: ProfileEffect
		): CommitResult
			local transactionId = config.transactionId(tradeId, phase, userId)
			if not recoveryCurrent(receipt.tradeId, userId) then
				return { ok = false, outcome = "not_durable", reason = "session_replaced" }
			end
			local _, context = profileFor(deps, userId)
			if context == nil or context.characterId ~= receipt.characters[userId] then
				return { ok = false, outcome = "not_durable", reason = "session_unavailable" }
			end
			return Transfer.settle(deps.contextFor, userId, context, true, function(): CommitResult
				return config.commit(deps.profiles, context, transactionId, effect)
			end)
		end

		local function commitClear(tradeId: string, receipt: TradeReceipt, userId: number): boolean
			return commit(tradeId, receipt, userId, "clear", function(source): (Profile?, string?)
				return withoutPointer(source, source, tradeId), nil
			end).ok
		end

		local function receiptProfile(receipt: TradeReceipt, userId: number): Profile?
			local profile, context = profileFor(deps, userId)
			return if context ~= nil and context.characterId == receipt.characters[userId] then profile else nil
		end

		local function liveSessions(state: State): boolean
			if state.sessions == nil then
				return false
			end
			for _, userId in state.players do
				if not sameSession(state.sessions[userId], deps.contextFor(userId)) then
					return false
				end
			end
			return true
		end

		local function finish(tradeId: string, state: State)
			trades[tradeId] = state
			if state.phase == "settled" or state.phase == "cancelled" then
				for _, userId in state.players do
					if active[userId] == tradeId then
						active[userId] = nil
					end
				end
				if table.find(completed, tradeId) == nil then
					local evicted = Receipts.push(completed, tradeId, config.maxCompleted)
					if evicted ~= nil then
						trades[evicted] = nil
					end
				end
			end
		end

		local function finishCancelled(tradeId: string, state: State?): State?
			if state == nil then
				return nil
			end
			local cancelled = table.clone(state)
			cancelled.phase = "cancelled"
			finish(tradeId, cancelled)
			return cancelled
		end

		local function release(receipt: TradeReceipt): boolean
			for _, userId in receipt.players do
				local profile = receiptProfile(receipt, userId)
				if
					profile == nil
					or not config.recorded(profile, config.transactionId(receipt.tradeId, "hold", userId))
				then
					continue
				end
				local refunded = commit(
					receipt.tradeId,
					receipt,
					userId,
					"refund",
					function(source): (Profile?, string?)
						local updated, reason = credit(source, receipt.offers[userId])
						return if updated ~= nil then withoutPointer(updated, source, receipt.tradeId) else nil, reason
					end
				)
				if not refunded.ok then
					return false
				end
			end
			return true
		end

		local function clearResolvedPointers(receipt: TradeReceipt): boolean
			for _, userId in receipt.players do
				local profile = receiptProfile(receipt, userId)
				if
					profile ~= nil
					and type(accountOf(profile).pending) == "table"
					and (accountOf(profile).pending or {})[receipt.tradeId] ~= nil
					and not commitClear(receipt.tradeId, receipt, userId)
				then
					return false
				end
			end
			return true
		end

		local function observe(tradeId: string): (State?, TradeReceipt?, Result?)
			local state = trades[tradeId]
			local receipt, readable, readProblem = receiptRead(deps, tradeId)
			if not recoveryCurrent(tradeId) then
				return state, nil, refused("session_replaced", true)
			end
			if not readable then
				return state, nil, refused(readProblem or "receipt_unavailable", true)
			end
			return state, receipt, nil
		end

		local function cancelReceipt(tradeId: string): TradeReceipt?
			return receiptWrite(deps, tradeId, "cancelled", enter("prepared", "cancelled"))
		end

		local function cancelPrepared(tradeId: string, state: State?, reason: string): Result
			local cancelled = cancelReceipt(tradeId)
			if cancelled == nil then
				return refused("cancel_pending", true)
			end
			local released = release(cancelled)
			finishCancelled(tradeId, state)
			return refused(reason, not released)
		end

		local function interruption(tradeId: string, receipt: TradeReceipt): string?
			return if cancelRequested[tradeId]
				then "trade_cancelled"
				elseif deps.clock() >= receipt.expiresAt then "trade_expired"
				else nil
		end

		local function checked(
			tradeId: string,
			state: State?,
			receipt: TradeReceipt?,
			missing: string
		): (TradeReceipt?, Result?)
			if receipt == nil then
				return nil, refused(missing, true)
			end
			if not validReceipt(receipt, tradeId, state) then
				return nil, refused("receipt_invalid", true)
			end
			return receipt, nil
		end

		local function prepare(tradeId: string, state: State): (TradeReceipt?, Result?)
			local live = liveSessions(state)
			local refusal = if live then inadmissible(deps, state) else nil
			if not live or refusal ~= nil then
				finishCancelled(tradeId, state)
				return nil, refused(refusal or "session_replaced", false)
			end
			local receipt = receiptWrite(deps, tradeId, "prepared", function(previous: TradeReceipt?): TradeReceipt?
				if previous ~= nil then
					return nil
				end
				return {
					tradeId = tradeId,
					players = table.clone(state.players),
					offers = table.clone(state.offers),
					characters = assert(state.characters),
					revision = state.revision,
					expiresAt = state.expiresAt,
					phase = "prepared",
					grants = {},
				}
			end)
			return checked(tradeId, state, receipt, "receipt_unavailable")
		end

		local function hold(tradeId: string, state: State?, receipt: TradeReceipt): (TradeReceipt?, Result?)
			if state ~= nil and not liveSessions(state) then
				return nil, cancelPrepared(tradeId, state, "session_replaced")
			end
			if deps.clock() >= receipt.expiresAt or cancelRequested[tradeId] then
				return nil,
					cancelPrepared(
						tradeId,
						state,
						if cancelRequested[tradeId] then "trade_cancelled" else "trade_expired"
					)
			end
			for _, userId in receipt.players do
				if receiptProfile(receipt, userId) == nil then
					return nil, refused("session_unavailable", true)
				end
				local result = commit(tradeId, receipt, userId, "hold", function(profile): (Profile?, string?)
					return holdWithPointer(profile, receipt.offers[userId], receipt)
				end)
				local interrupted = interruption(tradeId, receipt)
				if interrupted ~= nil then
					return nil, cancelPrepared(tradeId, state, interrupted)
				end
				if not result.ok then
					local cancelled = if result.outcome == "rejected" then cancelReceipt(tradeId) else nil
					if cancelled == nil then
						return nil, refused("hold_pending", true)
					end
					finishCancelled(tradeId, state)
					return nil, refused("hold_rejected", not release(cancelled))
				end
				if state ~= nil and not liveSessions(state) then
					return nil, cancelPrepared(tradeId, state, "session_replaced")
				end
			end
			local committed = receiptWrite(deps, tradeId, "committed", enter("prepared", "committed"))
			return checked(tradeId, state, committed, "commit_pending")
		end

		local function grant(tradeId: string, state: State?, committed: TradeReceipt): (TradeReceipt?, Result?)
			local receipt = committed
			for _, userId in committed.players do
				if receiptProfile(receipt, userId) == nil then
					continue
				end
				if receipt.grants[userId] ~= true then
					local incoming =
						receipt.offers[if userId == receipt.players[1] then receipt.players[2] else receipt.players[1]]
					local granted = commit(tradeId, receipt, userId, "grant", function(profile): (Profile?, string?)
						return credit(profile, incoming)
					end)
					if not granted.ok then
						return nil, refused("grant_pending", true)
					end
					local written = receiptWrite(
						deps,
						tradeId,
						"committed",
						function(current: TradeReceipt?): TradeReceipt?
							if current == nil or current.phase ~= "committed" then
								return nil
							end
							local updated = table.clone(current)
							updated.grants = table.clone(current.grants)
							updated.grants[userId] = true
							return updated
						end
					)
					if written == nil or written.grants[userId] ~= true then
						return nil, refused("grant_receipt_pending", true)
					end
					receipt = written
				end
				if not commitClear(tradeId, receipt, userId) then
					return nil, refused("cleanup_pending", true)
				end
			end
			local latest = receiptRead(deps, tradeId)
			if
				latest == nil
				or not validReceipt(latest, tradeId, state)
				or latest.grants[latest.players[1]] ~= true
				or latest.grants[latest.players[2]] ~= true
			then
				return nil, refused("grant_pending", true)
			end
			local resolved = receiptWrite(deps, tradeId, "resolved", enter("committed", "resolved"))
			return checked(tradeId, state, resolved, "resolve_pending")
		end

		local function settleOwned(tradeId: string): Result
			local state, receipt, refusal = observe(tradeId)
			if refusal ~= nil then
				return refusal
			end
			if receipt ~= nil then
				if not validReceipt(receipt, tradeId, state) then
					return refused("receipt_invalid", true)
				end
			elseif state == nil then
				return refused("trade_unknown", false)
			elseif state.phase ~= "confirmed" then
				return refused("not_confirmed", false)
			else
				receipt, refusal = prepare(tradeId, state)
			end
			if receipt ~= nil and receipt.phase == "cancelled" then
				local released = release(receipt)
				finishCancelled(tradeId, state)
				return refused("trade_cancelled", not released)
			end
			if receipt ~= nil and receipt.phase == "prepared" then
				receipt, refusal = hold(tradeId, state, receipt)
			end
			if receipt ~= nil and receipt.phase == "committed" then
				receipt, refusal = grant(tradeId, state, receipt)
			end
			if receipt == nil then
				return refusal or refused("grant_pending", true)
			end
			if state ~= nil then
				local settled = TradeCore.settled(state)
				finish(tradeId, if settled ~= nil then hosted(settled, state) else state)
			end
			local cleared = clearResolvedPointers(receipt)
			return { ok = cleared, pending = not cleared, reason = if cleared then nil else "cleanup_pending" }
		end

		local function cancelOwned(tradeId: string): Result
			local state, receipt, refusal = observe(tradeId)
			if refusal ~= nil then
				return refusal
			end
			if receipt == nil then
				local cancelled = finishCancelled(tradeId, state)
				return if cancelled ~= nil then { ok = true, state = cancelled } else refused("trade_unknown")
			end
			if not validReceipt(receipt, tradeId, state) then
				return refused("receipt_invalid", true)
			end
			if receipt.phase == "prepared" and cancelReceipt(tradeId) == nil then
				return refused("cancel_pending", true)
			end
			return settleOwned(tradeId)
		end

		local function serialized(tradeId: string, operation: (string) -> Result, userId: number?): Result
			local state = trades[tradeId]
			local participants = if state ~= nil then state.players else nil
			if participants == nil and userId ~= nil then
				local profile = profileFor(deps, userId)
				local pointer = if profile ~= nil and type(accountOf(profile).pending) == "table"
					then (accountOf(profile).pending or {})[tradeId]
					else nil
				participants = if type(pointer) == "table" and type(pointer.receipt) == "table"
					then pointer.receipt.players
					else nil
			end
			if participants == nil and userId ~= nil then
				local receipt, readable = receiptRead(deps, tradeId)
				local projected = if readable then Receipt.project(receipt) else nil
				if projected ~= nil and table.find(projected.players, userId) ~= nil then
					participants = projected.players
				end
			end
			if participants == nil then
				return refused("session_unavailable", true)
			end
			local sessions: { [number]: Context | false } = {}
			for _, participant in participants do
				local context = deps.contextFor(participant)
				sessions[participant] = if context ~= nil then table.freeze(table.clone(context)) else false
			end
			recoverySessions[tradeId] = sessions
			inFlight[tradeId] = true
			local ok, result = pcall(operation, tradeId)
			inFlight[tradeId] = nil
			recoverySessions[tradeId] = nil
			cancelRequested[tradeId] = nil
			return if ok then result else refused("recovery_pending", true)
		end

		local function settle(tradeId: string, userId: number?): Result
			return if inFlight[tradeId] then refused("trade_busy", true) else serialized(tradeId, settleOwned, userId)
		end

		local function cancelTrade(tradeId: string): Result
			if inFlight[tradeId] then
				cancelRequested[tradeId] = true
				return refused("cancel_pending", true)
			end
			return serialized(tradeId, cancelOwned)
		end

		local function admit(userId: number): Result
			local profile = profileFor(deps, userId)
			if profile == nil then
				return refused("session_unavailable", true)
			end
			local pointers = accountOf(profile).pending or {}
			if type(pointers) ~= "table" then
				return refused("pending_trades_invalid", true)
			end
			local outcomes = {}
			for tradeId, pointer in pointers do
				if
					Value.identifier(tradeId, config.idLimit) == nil
					or type(pointer) ~= "table"
					or pointer.tradeId ~= tradeId
					or type(pointer.receipt) ~= "table"
					or not validReceipt(Receipt.project(pointer.receipt), tradeId, nil)
					or (pointer.receipt.players[1] ~= userId and pointer.receipt.players[2] ~= userId)
				then
					return refused("pending_trade_invalid", true)
				end
				outcomes[tradeId] = settle(tradeId, userId)
			end
			return { ok = true, outcomes = outcomes }
		end

		local function playerRemoving(player: Subject): Result
			local userId = actorOf(player)
			if userId == nil then
				return refused("actor_invalid")
			end
			local tradeId = active[userId]
			rates[userId] = nil
			return if tradeId ~= nil then cancelTrade(tradeId) else { ok = true }
		end

		local function sweepExpired(): number
			local expired = 0
			for tradeId, state in trades do
				if active[state.players[1]] == tradeId and deps.clock() >= state.expiresAt then
					cancelTrade(tradeId)
					expired += 1
				end
			end
			return expired
		end

		local function open(userId: number, raw: Value.Raw): Result
			local targetId = Value.whole(raw.targetUserId, 1, MAX_USER_ID)
			local firstProfile = profileFor(deps, userId)
			local secondProfile: Profile? = if targetId ~= nil then profileFor(deps, targetId) else nil
			if
				Value.record(raw, OPEN_FIELDS) == nil
				or targetId == nil
				or active[userId] ~= nil
				or active[targetId] ~= nil
				or firstProfile == nil
				or secondProfile == nil
				or (accountOf(firstProfile).pending ~= nil and type(accountOf(firstProfile).pending) ~= "table")
				or (accountOf(secondProfile).pending ~= nil and type(accountOf(secondProfile).pending) ~= "table")
				or next(accountOf(firstProfile).pending or {}) ~= nil
				or next(accountOf(secondProfile).pending or {}) ~= nil
				or not present(deps, userId, targetId)
			then
				return refused("trade_unavailable")
			end
			local tradeId = deps.newId()
			local initial = TradeCore.empty(tradeId, userId, targetId)
			if initial == nil then
				return refused("trade_id_invalid")
			end
			local state = hosted(initial, nil)
			state.expiresAt = deps.clock() + TRADE_TTL_SEC
			local sessions: { [number]: Context } = {}
			local characters: { [number]: string } = {}
			state.sessions, state.characters = sessions, characters
			for _, id in state.players do
				local context = deps.contextFor(id)
				if
					context == nil
					or type(context.characterId) ~= "string"
					or type(context.sessionId) ~= "string"
					or type(context.acquisitionId) ~= "string"
					or type(context.leaseRevision) ~= "number"
				then
					return refused("session_unavailable")
				end
				sessions[id] = table.freeze(table.clone(context))
				characters[id] = context.characterId
			end
			if active[userId] ~= nil or active[targetId] ~= nil then
				return refused("trade_unavailable")
			end
			active[userId], active[targetId] = tradeId, tradeId
			local existing, readable = receiptRead(deps, tradeId)
			if not readable or existing ~= nil or trades[tradeId] ~= nil or not liveSessions(state) then
				for _, id in { userId, targetId } do
					if active[id] == tradeId then
						active[id] = nil
					end
				end
				return refused("trade_id_unavailable")
			end
			trades[tradeId] = state
			active[userId], active[targetId] = tradeId, tradeId
			if type(deps.schedule) == "function" then
				deps.schedule(TRADE_TTL_SEC, function()
					if active[userId] == tradeId then
						cancelTrade(tradeId)
					end
				end)
			end
			return { ok = true, tradeId = tradeId, state = state }
		end

		local function lapse(tradeId: string, state: State): Result?
			local reason = if not liveSessions(state)
				then "session_replaced"
				elseif deps.clock() >= state.expiresAt then "trade_expired"
				else nil
			if reason == nil then
				return nil
			end
			cancelTrade(tradeId)
			return refused(reason)
		end

		local function intent(player: Subject, request: unknown): Result
			local userId = actorOf(player)
			if userId == nil or deps.playerFor(userId) ~= player or not rate(userId) then
				return refused("rate_or_actor_invalid")
			end
			local raw = Value.record(request, INTENT_FIELDS)
			if raw == nil then
				return refused("request_invalid")
			end
			if raw.kind == "open" then
				return open(userId, raw)
			end
			local tradeId = Value.identifier(raw.tradeId, config.idLimit)
			if tradeId == nil or raw.targetUserId ~= nil then
				return refused("request_invalid")
			end
			local state = trades[tradeId]
			if state == nil or active[userId] ~= tradeId then
				return refused("trade_unknown")
			end
			if raw.kind == "cancel" then
				if raw.offer ~= nil or raw.revision ~= state.revision then
					return refused("revision_stale")
				end
				return cancelTrade(tradeId)
			end
			local lapsed = lapse(tradeId, state)
			if lapsed ~= nil then
				return lapsed
			end
			if not present(deps, state.players[1], state.players[2]) then
				return refused("trade_unavailable")
			end
			if active[userId] ~= tradeId or deps.playerFor(userId) ~= player then
				return refused("trade_unknown")
			end
			if trades[tradeId] ~= state then
				return refused("revision_stale")
			end
			lapsed = lapse(tradeId, state)
			if lapsed ~= nil then
				return lapsed
			end
			if raw.kind == "offer" and TradeCore.offer(raw.offer) == nil then
				return refused("offer_invalid")
			end
			local stepped, reason =
				TradeCore.step(state, userId, { kind = raw.kind, revision = raw.revision, offer = raw.offer })
			if stepped == nil then
				return refused(reason)
			end
			local nextState = hosted(stepped, state)
			if nextState.phase == "cancelled" then
				finish(tradeId, nextState)
				return { ok = true, state = nextState }
			end
			trades[tradeId] = nextState
			if nextState.phase == "confirmed" then
				local result = settle(tradeId)
				return { ok = result.ok, pending = result.pending, reason = result.reason, state = trades[tradeId] }
			end
			return { ok = true, state = nextState }
		end

		return table.freeze({
			intent = intent,
			recover = settle,
			admit = admit,
			playerRemoving = playerRemoving,
			sweepExpired = sweepExpired,
			state = function(tradeId: string): State?
				return trades[tradeId]
			end,
			stateFor = function(userId: number): State?
				return if active[userId] ~= nil then trades[active[userId]] else nil
			end,
		}),
			nil
	end

	function TradeService.mount(depsValue: MountDependencies<P, Surface>): (Mounted?, string?)
		local deps = depsValue
		if type(deps) ~= "table" then
			return nil, "dependencies_invalid"
		end
		local service, reason = TradeService.create(deps)
		if service == nil then
			return nil, reason
		end
		if
			type(deps.bus) ~= "table"
			or type(deps.bus.serve) ~= "function"
			or type(deps.result) ~= "function"
			or type(deps.onProfileAdmitted) ~= "function"
			or type(deps.onPlayerRemoving) ~= "function"
			or type(deps.schedule) ~= "function"
		then
			return nil, "remote_unavailable"
		end
		local paused = deps.paused
		local disposeRemote = deps.bus.serve(
			config.intentRemote or "TradeIntent",
			function(player: Subject, request: unknown)
				deps.result(
					player,
					if paused ~= nil and paused() then refused("trade_paused") else service.intent(player, request)
				)
			end
		)
		local disposeAdmission = deps.onProfileAdmitted(service.admit)
		local disposeRemoving = deps.onPlayerRemoving(service.playerRemoving)
		local function dispose()
			disposeRemote()
			disposeAdmission()
			disposeRemoving()
		end
		return table.freeze({ service = service, dispose = dispose }), nil
	end

	function TradeService.hub(deps: HubDependencies<P, Surface>): Hub
		assert(type(deps) == "table" and type(deps.itemFor) == "function", "trade hub requires itemFor")
		local nameFor: (number) -> string? = deps.nameFor or function(_userId: number): string?
			return nil
		end
		local absentName = deps.absentName or "Absent player"
		local unknownItem = deps.unknownItem or "Unknown item"
		local service = assert(TradeService.create(deps))
		local contexts: { [number]: Context } = {}
		local replies: { [number]: HubReply } = {}
		local lastTrades: { [number]: string } = {}
		local admitting: { [number]: boolean } = {}
		local function bind(userId: number): boolean
			local profile, context = profileFor(deps, userId)
			if profile == nil or context == nil then
				return false
			end
			if contexts[userId] ~= context and not admitting[userId] then
				local player = deps.playerFor(userId)
				if contexts[userId] ~= nil and player ~= nil then
					service.playerRemoving(player)
				end
				contexts[userId], replies[userId], lastTrades[userId] = context, nil, nil
				admitting[userId] = true
				local ran, result = pcall(service.admit, userId)
				admitting[userId] = nil
				if deps.contextFor(userId) == context and (not ran or not result.ok) then
					replies[userId] = { ok = false, pending = true, reason = "recovery_pending" }
				end
			end
			return deps.contextFor(userId) == context
		end
		local function rendered(state: State): HubState
			local out: HubState = {
				tradeId = state.tradeId,
				revision = state.revision,
				phase = state.phase,
				expiresAt = state.expiresAt,
				players = {},
				offers = {},
				locks = {},
				confirms = {},
			}
			for _, id in state.players do
				local seated = deps.playerFor(id) ~= nil
				local name = if seated then nameFor(id) else nil
				local key = tostring(id)
				table.insert(out.players, { userId = id, displayName = name or absentName })
				local offer = state.offers[id]
				out.offers[key] =
					{ coin = offer.coin, items = HubSession.stacks(offer.items, deps.itemFor, unknownItem) }
				out.locks[key], out.confirms[key] = state.locks[id] == true, state.confirms[id] == true
			end
			return out
		end
		local function projection(userId: number): View?
			if not bind(userId) then
				return nil
			end
			local profile, context = profileFor(deps, userId)
			if profile == nil or contexts[userId] ~= context then
				return nil
			end
			local state = service.stateFor(userId)
			if state ~= nil then
				lastTrades[userId] = state.tradeId
			end
			local reply = replies[userId]
			local prior = if lastTrades[userId] ~= nil then service.state(lastTrades[userId]) else nil
			if
				state == nil
				and reply ~= nil
				and reply.ok
				and prior ~= nil
				and (prior.phase == "settled" or prior.phase == "cancelled")
			then
				local terminal: HubReply = { ok = true, pending = false, phase = prior.phase, reason = nil }
				reply = terminal
			end
			local account = accountOf(profile)
			local pointers = account.pending
			local pendingId = if pointers ~= nil then next(pointers) else nil
			return {
				viewerUserId = userId,
				coin = account.coin,
				state = if state ~= nil then rendered(state) else false,
				pendingId = pendingId or false,
				reply = reply or false,
				items = HubSession.owned(account.inventory, deps.itemFor, function(itemId: string): boolean
					return deps.tradeable(userId, profile, itemId, 1)
				end, function(itemId: string): number
					return config.unboundCount(profile, itemId)
				end),
			}
		end
		local function retry(userId: number, request: Value.Raw): Result
			for key in request do
				if key ~= "kind" and key ~= "tradeId" then
					return refused("request_invalid")
				end
			end
			local tradeId = request.tradeId
			if type(tradeId) ~= "string" then
				return refused("trade_unknown")
			end
			local profile = profileFor(deps, userId)
			local state = service.stateFor(userId)
			local pending: { [string]: ReceiptTypes.Pointer } = if profile ~= nil
				then accountOf(profile).pending or {}
				else {}
			if not ((state ~= nil and state.tradeId == tradeId) or pending[tradeId] ~= nil) then
				return refused("trade_unknown")
			end
			return service.recover(tradeId, userId)
		end
		local function intent(player: Subject, raw: unknown): Result
			local request = Value.raw(raw)
			local userId =
				Value.whole(if deps.identity ~= nil then deps.identity(player) else player.UserId, 1, MAX_USER_ID)
			if userId == nil or deps.playerFor(userId) ~= player or not bind(userId) then
				return refused("session_unavailable")
			end
			local context = deps.contextFor(userId)
			local ran, received = pcall(function(): Result
				if request ~= nil and request.kind == "retry" then
					return retry(userId, request)
				end
				return service.intent(player, raw)
			end)
			local result: Result = if ran then received else refused("recovery_pending", true)
			if deps.contextFor(userId) == context then
				local tradeId = if request ~= nil then request.tradeId else nil
				local state = if type(tradeId) == "string" then service.state(tradeId) else result.state
				replies[userId] = {
					ok = result.ok,
					pending = result.pending == true,
					reason = result.reason,
					phase = if state ~= nil then state.phase else nil,
				}
			end
			return result
		end
		return table.freeze({
			projection = projection,
			intent = intent,
			forget = function(userId: number, player: Subject)
				service.playerRemoving(player)
				contexts[userId], replies[userId], lastTrades[userId] = nil, nil, nil
			end,
		})
	end

	TradeService.MAX_DISTANCE = config.maxDistance
	TradeService.RATE_LIMIT = config.rateLimit
	TradeService.TRADE_TTL_SEC = TRADE_TTL_SEC
	return table.freeze(TradeService)
end

return table.freeze({ configure = configure })
