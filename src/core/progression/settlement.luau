--!strict
--!native
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Run = require("../quest/run")
local Value = require("../../kernel/value")
type RunState = Run.RunState
export type RewardReceipt<Q> = {
	requestFingerprint: string,
	runId: string,
	roleId: string,
	itemId: string,
	quality: Q,
	clearNumber: number,
}

export type RewardHistory<Q> = {
	schemaVersion: number,
	expeditionId: string,
	characterId: string,
	revision: number,
	eligibleClears: number,
	receipts: { [string]: RewardReceipt<Q> },
	rewardedRuns: { [string]: string },
}

export type RewardRequest = {
	transactionId: string,
	expectedRevision: number,
	characterId: string,
	roleId: string,
}

export type RewardGrant<Q> = {
	transactionId: string,
	itemId: string,
	quality: Q,
	clearNumber: number,
	roleUpgrade: boolean,
}

export type RewardApplied<S, Q> = {
	ok: true,
	history: RewardHistory<Q>,
	personalState: S,
	reward: RewardGrant<Q>,
	replayed: boolean,
}

export type RewardRejected<S, Q> = {
	ok: false,
	history: RewardHistory<Q>?,
	personalState: S?,
	reason: string,
}

export type RewardResult<S, Q> = RewardApplied<S, Q> | RewardRejected<S, Q>

export type GrantResult<S> = { ok: true, state: S, replayed: boolean } | { ok: false, reason: string }
export type Config<P, S, C, Q> = {
	readPackage: (unknown) -> P?,
	packageId: (P) -> string,
	readRunState: (unknown, P) -> RunState?,
	copyPersonalState: (unknown) -> S?,
	readQuality: (unknown) -> Q?,
	roleUpgrade: (Q) -> boolean,
	knownRole: (P, string) -> boolean,
	rewardForClear: (P, string, number) -> RewardGrant<Q>?,
	hasReceipt: (S, string) -> boolean,
	grant: (S, string, string, C) -> GrantResult<S>,
}

local SCHEMA_VERSION = 1
local HISTORY_FIELDS =
	Fields.set("schemaVersion", "expeditionId", "characterId", "revision", "eligibleClears", "receipts", "rewardedRuns")
local RECEIPT_FIELDS = Fields.set("requestFingerprint", "runId", "roleId", "itemId", "quality", "clearNumber")
local REQUEST_FIELDS = Fields.set("transactionId", "expectedRevision", "characterId", "roleId")

local need, check = Read.need, Read.check

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function readRewardRequest(value: unknown): RewardRequest?
	return Read.from(Value.record(value, REQUEST_FIELDS, false, false), function(raw): RewardRequest
		return {
			transactionId = need(text(raw.transactionId)),
			characterId = need(text(raw.characterId)),
			roleId = need(text(raw.roleId)),
			expectedRevision = need(Value.whole(raw.expectedRevision, 0, math.huge)),
		}
	end)
end

local System = {}
function System.settlement<P, S, C, Q>(config: Config<P, S, C, Q>)
	local function copyRewardReceipt(value: unknown): RewardReceipt<Q>
		local raw = need(Value.record(value, RECEIPT_FIELDS, false, false))
		return {
			quality = need(config.readQuality(raw.quality)),
			requestFingerprint = need(text(raw.requestFingerprint)),
			runId = need(text(raw.runId)),
			roleId = need(text(raw.roleId)),
			itemId = need(text(raw.itemId)),
			clearNumber = need(Value.whole(raw.clearNumber, 1, math.huge)),
		}
	end

	local function copyRewardHistory(value: unknown, package: P): RewardHistory<Q>?
		return Read.from(Value.record(value, HISTORY_FIELDS, false, false), function(raw): RewardHistory<Q>
			local expeditionId = raw.expeditionId
			check(raw.schemaVersion == SCHEMA_VERSION and type(expeditionId) == "string")
			check(expeditionId == config.packageId(package))
			local characterId = need(text(raw.characterId))
			local clears = need(Value.whole(raw.eligibleClears, 0, math.huge))
			check(raw.revision == clears)
			local receiptRows, runRows = need(Value.raw(raw.receipts)), need(Value.raw(raw.rewardedRuns))
			local receipts = need(Read.mapOf(receiptRows, math.huge, text, copyRewardReceipt))
			local clearNumbers: { [number]: boolean } = {}
			for _, receipt in receipts do
				check(receipt.clearNumber <= clears and not clearNumbers[receipt.clearNumber])
				clearNumbers[receipt.clearNumber] = true
			end
			local rewardedRuns = need(Read.mapOf(runRows, math.huge, text, text))
			for runId, transactionId in rewardedRuns do
				check(need(receipts[transactionId]).runId == runId)
			end
			check(Read.count(receipts) == clears and Read.count(rewardedRuns) == clears)
			return {
				schemaVersion = SCHEMA_VERSION,
				expeditionId = need(text(expeditionId)),
				characterId = characterId,
				revision = clears,
				eligibleClears = clears,
				receipts = receipts,
				rewardedRuns = rewardedRuns,
			}
		end)
	end

	local function rewardRejected(history: RewardHistory<Q>?, personalState: S?, reason: string): RewardRejected<S, Q>
		local result: RewardRejected<S, Q> =
			{ ok = false, history = history, personalState = personalState, reason = reason }
		return Value.freezeDeep(result)
	end

	local function rewardApplied(
		history: RewardHistory<Q>,
		personalState: S,
		reward: RewardGrant<Q>,
		replayed: boolean
	): RewardResult<S, Q>
		local copied = config.copyPersonalState(personalState)
		local quality = config.readQuality(reward.quality)
		if copied == nil or quality == nil then
			return rewardRejected(history, nil, "invalid_personal_state")
		end
		local ownedReward = table.clone(reward)
		ownedReward.quality = quality
		local result: RewardApplied<S, Q> = {
			ok = true,
			history = history,
			personalState = copied,
			reward = ownedReward,
			replayed = replayed,
		}
		return Value.freezeDeep(result)
	end

	local function applyPersonalReward(
		packageValue: unknown,
		runStateValue: unknown,
		historyValue: unknown,
		personalStateValue: unknown,
		catalogs: C,
		requestValue: unknown
	): RewardResult<S, Q>
		local package = config.readPackage(packageValue)
		if package == nil then
			return rewardRejected(nil, nil, "invalid_package")
		end
		local runState = config.readRunState(runStateValue, package)
		if runState == nil then
			return rewardRejected(nil, nil, "invalid_state")
		end
		local history = copyRewardHistory(historyValue, package)
		if history == nil then
			return rewardRejected(nil, nil, "invalid_history")
		end
		local personalState = config.copyPersonalState(personalStateValue)
		if personalState == nil then
			return rewardRejected(history, nil, "invalid_personal_state")
		end
		local function reject(reason: string): RewardResult<S, Q>
			return rewardRejected(history, personalState, reason)
		end
		local request = readRewardRequest(requestValue)
		if request == nil then
			return reject("invalid_reward_request")
		end
		if runState.status ~= "completed" then
			return reject("run_not_completed")
		end
		local memberAt = Read.indexOf(runState.members, function(member: Run.Member): boolean
			return member.id == request.characterId
		end)
		if history.characterId ~= request.characterId or memberAt == nil then
			return reject("character_not_in_run")
		end
		if runState.members[memberAt].departed then
			return reject("member_departed")
		end
		if not config.knownRole(package, request.roleId) then
			return reject("unknown_role")
		end
		local transactionId = request.transactionId
		local fingerprint = Receipts.fingerprint(runState.runId, request.characterId, request.roleId)
		local prior = history.receipts[transactionId]
		if prior ~= nil then
			if prior.requestFingerprint ~= fingerprint then
				return reject("receipt_conflict")
			end
			local transaction = config.grant(personalState, transactionId, prior.itemId, catalogs)
			if not transaction.ok or not transaction.replayed then
				return reject("receipt_state_mismatch")
			end
			return rewardApplied(history, transaction.state, {
				transactionId = transactionId,
				itemId = prior.itemId,
				quality = prior.quality,
				clearNumber = prior.clearNumber,
				roleUpgrade = config.roleUpgrade(prior.quality),
			}, true)
		end
		if config.hasReceipt(personalState, transactionId) then
			return reject("receipt_state_mismatch")
		end
		if request.expectedRevision ~= history.revision then
			return reject("revision_conflict")
		end
		if history.rewardedRuns[runState.runId] ~= nil then
			return reject("run_already_rewarded")
		end
		local clearNumber = history.eligibleClears + 1
		local reward = config.rewardForClear(package, request.roleId, clearNumber)
		if reward == nil then
			return reject("unknown_role")
		end
		reward.transactionId = transactionId
		local transaction = config.grant(personalState, transactionId, reward.itemId, catalogs)
		if not transaction.ok then
			return reject("personal_transaction_rejected:" .. transaction.reason)
		end
		if transaction.replayed then
			return reject("receipt_state_mismatch")
		end
		history.revision += 1
		history.eligibleClears = clearNumber
		history.receipts[transactionId] = {
			requestFingerprint = fingerprint,
			runId = runState.runId,
			roleId = request.roleId,
			itemId = reward.itemId,
			quality = reward.quality,
			clearNumber = clearNumber,
		}
		history.rewardedRuns[runState.runId] = transactionId
		return rewardApplied(history, transaction.state, reward, false)
	end

	local function emptyRewardHistory(expeditionId: unknown, characterId: unknown): RewardHistory<Q>?
		local expedition, character = text(expeditionId), text(characterId)
		if expedition == nil or character == nil then
			return nil
		end
		local history: RewardHistory<Q> = {
			schemaVersion = SCHEMA_VERSION,
			expeditionId = expedition,
			characterId = character,
			revision = 0,
			eligibleClears = 0,
			receipts = {},
			rewardedRuns = {},
		}
		return Value.freezeDeep(history)
	end

	return table.freeze({ emptyRewardHistory = emptyRewardHistory, applyPersonalReward = applyPersonalReward })
end
export type QueueNotice = "locked" | "save_pending" | "delivery_pending"
export type QueueConfig<M, R, P> = {
	claimKey: (string, M) -> string,
	stage: (M, string, (boolean) -> ()) -> (),
	loaded: (M) -> boolean,
	save: (M) -> boolean,
	saveReleased: (M) -> boolean,
	scope: () -> P?,
	members: () -> { M },
	pending: (P, M) -> { R }?,
	marker: (R) -> string,
	deliver: (M, R) -> (boolean, string?),
	reward: (M, R) -> (),
	notice: (M, QueueNotice, string?) -> (),
}

type Claim<M> = { member: M, eventId: string, staged: boolean, locked: boolean, noticed: boolean? }
type Delivery<M, R> = { member: M, reward: R, noticed: boolean? }

function System.rewardQueue<M, R, P>(deps: QueueConfig<M, R, P>)
	local pending: { [string]: Claim<M> } = {}
	local deliveries: { [string]: Delivery<M, R> } = {}
	local runtime = {}
	local draining = false

	local function stage(claim: Claim<M>)
		if not claim.staged then
			deps.stage(claim.member, claim.eventId, function(locked)
				claim.staged = true
				claim.locked = locked
			end)
		end
	end

	function runtime.stage(eventId: string, members: { M })
		for _, member in members do
			local key = deps.claimKey(eventId, member)
			local claim = pending[key]
			if claim == nil then
				local created: Claim<M> = { member = member, eventId = eventId, staged = false, locked = false }
				pending[key] = created
				claim = created
			end
			stage(claim)
		end
	end

	function runtime.settled(eventId: string): boolean
		for _, claim in pending do
			if claim.eventId == eventId then
				return false
			end
		end
		return true
	end

	local function drain()
		for _, claim in pending do
			stage(claim)
		end
		local keys: { string } = {}
		for key in pending do
			table.insert(keys, key)
		end
		table.sort(keys)
		for _, key in keys do
			local claim = pending[key]
			local loaded = deps.loaded(claim.member)
			local saved = claim.staged and (if loaded then deps.save(claim.member) else deps.saveReleased(claim.member))
			if saved then
				pending[key] = nil
				if claim.locked then
					deps.notice(claim.member, "locked", nil)
				end
			elseif not claim.noticed then
				claim.noticed = true
				deps.notice(claim.member, "save_pending", nil)
			end
		end
		local scope = deps.scope()
		if scope == nil then
			return
		end
		for _, member in deps.members() do
			local rewards = deps.pending(scope, member)
			if rewards ~= nil then
				for _, reward in rewards do
					local key = deps.marker(reward)
					deliveries[key] = deliveries[key] or { member = member, reward = reward }
				end
			end
		end
		for key, delivery in deliveries do
			local member, reward = delivery.member, delivery.reward
			if not deps.loaded(member) then
				deliveries[key] = nil
				continue
			end
			local delivered, reason = deps.deliver(member, reward)
			if delivered then
				deliveries[key] = nil
				deps.reward(member, reward)
			elseif not delivery.noticed then
				delivery.noticed = true
				deps.notice(member, "delivery_pending", reason)
			end
		end
	end

	function runtime.drain()
		if draining then
			return
		end
		draining = true
		local result = table.pack(pcall(drain))
		draining = false
		if result[1] ~= true then
			error(result[2], 0)
		end
	end

	return table.freeze(runtime)
end

return table.freeze(System)
