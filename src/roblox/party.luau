--!strict
local Codec = require("../kernel/codec")
local Fields = require("../core/internal/fields")
local Membership = require("../core/social/membership")
local Ops = require("./internal/account-ops")
local Result = require("../kernel/result")
local Store = require("../kernel/store")
local Value = require("../kernel/value")
type CoreState = Membership.State
type CoreResult = Membership.Result

export type StoreOutcome = Result.Result<unknown>
export type Store = Store.Port

export type Dependencies = {
	store: Store,
	keyForParty: (string) -> string,
	readMembership: (string) -> unknown,
}

export type PartyOutcome = {
	ok: boolean,
	reason: string?,
	replayed: boolean,
	found: boolean,
	party: CoreState?,
}

export type Service = {
	open: (request: unknown) -> PartyOutcome,
	invite: (request: unknown) -> PartyOutcome,
	accept: (request: unknown) -> PartyOutcome,
	decline: (request: unknown) -> PartyOutcome,
	leave: (request: unknown) -> PartyOutcome,
	kick: (request: unknown) -> PartyOutcome,
	transferLeader: (request: unknown) -> PartyOutcome,
	acceptLeaderTransfer: (request: unknown) -> PartyOutcome,
	disband: (request: unknown) -> PartyOutcome,
	setLootMode: (request: unknown) -> PartyOutcome,
	markAbsent: (request: unknown) -> PartyOutcome,
	markPresent: (request: unknown) -> PartyOutcome,
	sweep: (request: unknown) -> PartyOutcome,
	read: (partyId: unknown) -> PartyOutcome,
}

export type MountResult = {
	ok: boolean,
	service: Service?,
	reason: string?,
}

export type Config = { core: Membership.Core, schemaVersion: number, maxText: number }
local System = {}
function System.party(config: Config)
	local Core = config.core
	local SCHEMA_VERSION = config.schemaVersion
	local REASONS: { string } = {
		"dependencies_malformed",
		"request_shape_invalid",
		"party_id_invalid",
		"account_invalid",
		"record_invalid",
		"schema_unknown",
		"party_mismatch",
		"party_missing",
		"party_exists",
		"membership_load_failed",
		"core_refused",
		"store_failure",
		"readback_mismatch",
	}

	local RECORD_FIELDS = Fields.set("schemaVersion", "partyId", "party")
	local OPEN_FIELDS = Fields.set("partyId", "realmId", "founderId", "founderCharacterId", "lootMode", "at")
	local INVITE_FIELDS = Fields.set("partyId", "accountId", "invitedBy", "targetRealmId", "at")
	local PRESENT_FIELDS = Fields.set("partyId", "accountId", "characterId", "at")
	local ACCOUNT_FIELDS = Fields.set("partyId", "accountId", "at")
	local KICK_FIELDS = Fields.set("partyId", "accountId", "by", "at")
	local DISBAND_FIELDS = Fields.set("partyId", "by", "at")
	local LOOT_MODE_FIELDS = Fields.set("partyId", "by", "lootMode", "at")
	local SWEEP_FIELDS = Fields.set("partyId", "at")

	local function text(value: unknown): string?
		return Value.opaque(value, config.maxText)
	end

	local function mounted(value: MountResult): MountResult
		return Value.freezeDeep(value)
	end

	local function answered(replayed: boolean, party: CoreState?): PartyOutcome
		local outcome: PartyOutcome =
			{ ok = true, reason = nil, replayed = replayed, found = party ~= nil, party = party }
		return Value.freezeDeep(outcome)
	end

	local function refused(reason: string): PartyOutcome
		local outcome: PartyOutcome = { ok = false, reason = reason, replayed = false, found = false, party = nil }
		return Value.freezeDeep(outcome)
	end

	local function buildRecord(state: CoreState): StoreOutcome
		local projected, reason = Core.projectState(state)
		if projected == nil then
			return Result.fail(reason or "record_invalid")
		end
		return Codec.copyData({ schemaVersion = SCHEMA_VERSION, partyId = state.partyId, party = projected })
	end

	local function readRecord(value: unknown, partyId: string): (CoreState?, string?)
		local raw = Value.record(value, RECORD_FIELDS, false)
		if raw == nil or Value.whole(raw.schemaVersion, 1, math.huge) == nil then
			return nil, "record_invalid"
		end
		if raw.schemaVersion ~= SCHEMA_VERSION then
			return nil, "schema_unknown"
		end
		if raw.partyId ~= partyId then
			return nil, "party_mismatch"
		end
		local state, stateReason = Core.projectState(raw.party)
		if state == nil then
			return nil, stateReason or "record_invalid"
		end
		if state.partyId ~= partyId then
			return nil, "party_mismatch"
		end
		return state, nil
	end

	local PartyService = {}

	function PartyService.mount(dependencies: Dependencies?): MountResult
		if
			type(dependencies) ~= "table"
			or not Ops.methods(dependencies.store, { "read", "update" })
			or not Ops.methods(dependencies, { "keyForParty", "readMembership" })
		then
			return mounted({ ok = false, service = nil, reason = "dependencies_malformed" })
		end
		local deps = dependencies

		local function membershipOf(accountId: string): (string?, string?)
			local loaded = table.pack(pcall(deps.readMembership, accountId))
			if loaded.n ~= 2 or loaded[1] ~= true then
				return nil, "membership_load_failed"
			end
			local value = loaded[2]
			local held = text(value)
			return held, if value ~= nil and held == nil then "membership_load_failed" else nil
		end

		local function landed(partyId: string, value: unknown, expected: StoreOutcome, replayed: boolean): PartyOutcome
			local readback, reason = readRecord(value, partyId)
			if readback == nil then
				return refused(reason or "readback_mismatch")
			end
			return if expected.ok and Codec.equalData(value, expected.value)
				then answered(replayed, readback)
				else refused("readback_mismatch")
		end

		local function commit(partyId: string, decide: (unknown) -> (CoreState?, boolean, string?)): PartyOutcome
			local replayed = false
			local refusal: string? = nil
			local expected: StoreOutcome = Result.fail("store_failure")
			local result = deps.store.update(deps.keyForParty(partyId), function(current)
				replayed, refusal, expected = false, nil, Result.fail("store_failure")
				local nextState, unchanged, reason = decide(current)
				replayed, refusal = unchanged, reason
				if replayed then
					expected = Codec.copyData(current)
				end
				if nextState == nil or replayed then
					return nil
				end
				local desired = buildRecord(nextState)
				expected = if desired.ok then Codec.copyData(desired.value) else desired
				return if desired.ok then desired.value else nil
			end)
			local observed = result
			if not result.ok then
				if result.reason ~= "callback_cancelled" then
					return refused(result.reason)
				end
				if not replayed then
					return refused(refusal or "store_failure")
				end
				observed = Store.confirm(deps.store, deps.keyForParty(partyId), expected)
			end
			return if observed.ok then landed(partyId, observed.value, expected, replayed) else refused(observed.reason)
		end

		local function requested(value: unknown, fields: { [string]: boolean }): (Value.Raw?, string, string)
			local request = Value.record(value, fields, false)
			if request == nil then
				return nil, "", "request_shape_invalid"
			end
			local partyId = text(request.partyId)
			if partyId == nil then
				return nil, "", "party_id_invalid"
			end
			return request, partyId, ""
		end

		local function open(requestValue: unknown): PartyOutcome
			local request, partyId, refusal = requested(requestValue, OPEN_FIELDS)
			if request == nil then
				return refused(refusal)
			end
			local result, reason = Core.open(request)
			if result == nil then
				return refused("core_refused: " .. tostring(reason))
			end
			local fresh = result.state
			local expected = buildRecord(fresh)
			if not expected.ok then
				return refused(expected.reason)
			end
			return commit(partyId, function(current: unknown): (CoreState?, boolean, string?)
				if current ~= nil then
					return nil, false, "party_exists"
				end
				return fresh, false, nil
			end)
		end

		local function command(
			fields: { [string]: boolean },
			apply: (unknown, unknown) -> (CoreResult?, string?),
			groupedField: string?
		): (requestValue: unknown) -> PartyOutcome
			return function(requestValue: unknown): PartyOutcome
				local request, partyId, refusal = requested(requestValue, fields)
				if request == nil then
					return refused(refusal)
				end
				request.partyId = nil
				if groupedField ~= nil then
					local accountId = text(request.accountId)
					if accountId == nil then
						return refused("account_invalid")
					end
					local held, membershipReason = membershipOf(accountId)
					if membershipReason ~= nil then
						return refused(membershipReason)
					end
					request[groupedField] = held ~= nil and held ~= partyId
				end
				return commit(partyId, function(current: unknown): (CoreState?, boolean, string?)
					if current == nil then
						return nil, false, "party_missing"
					end
					local state, invalid = readRecord(current, partyId)
					if state == nil then
						return nil, false, invalid
					end
					local result, reason = apply(state, request)
					if result == nil then
						return nil, false, "core_refused: " .. tostring(reason)
					end
					return result.state, result.replayed and result.state.lastAt == state.lastAt, nil
				end)
			end
		end

		local function read(partyIdValue: unknown): PartyOutcome
			local partyId = text(partyIdValue)
			if partyId == nil then
				return refused("party_id_invalid")
			end
			local result = deps.store.read(deps.keyForParty(partyId))
			if not result.ok then
				return refused(result.reason)
			end
			if result.value == nil then
				return answered(false, nil)
			end
			local state, reason = readRecord(result.value, partyId)
			if state == nil then
				return refused(reason or "record_invalid")
			end
			return answered(false, state)
		end

		local service: Service = Value.freezeDeep({
			open = open,
			invite = command(INVITE_FIELDS, Core.invite, "targetGrouped"),
			accept = command(PRESENT_FIELDS, Core.accept, "accepterGrouped"),
			decline = command(ACCOUNT_FIELDS, Core.decline),
			leave = command(ACCOUNT_FIELDS, Core.leave),
			kick = command(KICK_FIELDS, Core.kick),
			transferLeader = command(KICK_FIELDS, Core.transferLeader),
			acceptLeaderTransfer = command(PRESENT_FIELDS, Core.acceptLeaderTransfer),
			disband = command(DISBAND_FIELDS, Core.disband),
			setLootMode = command(LOOT_MODE_FIELDS, Core.setLootMode),
			markAbsent = command(ACCOUNT_FIELDS, Core.markAbsent),
			markPresent = command(PRESENT_FIELDS, Core.markPresent),
			sweep = command(SWEEP_FIELDS, Core.sweep),
			read = read,
		})
		return mounted({ ok = true, service = service, reason = nil })
	end

	PartyService.SCHEMA_VERSION = SCHEMA_VERSION
	PartyService.REASONS = Value.freezeDeep(REASONS)
	return Value.freezeDeep(PartyService)
end
return Value.freezeDeep(System)
