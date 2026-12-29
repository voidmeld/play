--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Policy = require("./policy")
local Read = require("../internal/read")
local Registry = require("./name-claims")
local Value = require("../../kernel/value")

export type Record = NameRecord
export type Claim = Registry.Claim
type NameRecord = { schemaVersion: number, revision: number, registryKey: string, claim: Claim | false }

local function create(policy: Policy.Policy)
	local registry = Registry.create(policy)

	local Record = {}

	Record.SCHEMA_VERSION = 1
	Record.MAX_REVISION = 1000000000
	Record.MAX_SAFE_INTEGER = 9007199254740991
	Record.MAX_CHARACTER_ID_BYTES = 64

	local FIELDS: { [string]: boolean } = Fields.set("schemaVersion", "revision", "registryKey", "claim")
	local issued: { [unknown]: NameRecord } = setmetatable({}, { __mode = "kv" })

	local function whole(value: unknown, minimum: number, maximum: number): boolean
		return Value.whole(value, minimum, maximum) ~= nil
	end

	local function copiedClaim(raw: unknown): Claim?
		if type(raw) ~= "table" or getmetatable(raw) ~= nil then
			return nil
		end
		local ok, claim = pcall(registry.validate, raw)
		if
			not ok
			or not whole(claim.userId, 1, Record.MAX_SAFE_INTEGER)
			or not whole(claim.claimedAtUnix, 0, Record.MAX_SAFE_INTEGER)
		then
			return nil
		end
		return Value.freezeDeep(claim)
	end

	function Record.validate(raw: unknown): NameRecord?
		return Read.from(Value.record(raw, FIELDS, true), function(source): NameRecord
			Read.check(source.schemaVersion == Record.SCHEMA_VERSION)
			local revision = Read.need(Value.whole(source.revision, 0, Record.MAX_REVISION))
			local text = source.registryKey
			local key = Read.need(if type(text) == "string" and policy.validRegistryKey(text) then text else nil)
			local claim: Claim | false = if source.claim == false then false else Read.need(copiedClaim(source.claim))
			Read.check(claim == false or policy.registryKey(claim.displayName) == key)
			local value: NameRecord =
				{ schemaVersion = Record.SCHEMA_VERSION, revision = revision, registryKey = key, claim = claim }
			issued[value] = value
			return Value.freezeDeep(value)
		end)
	end

	local function recorded(key: string?, revision: number, claim: Claim | false): NameRecord?
		return Record.validate({
			schemaVersion = Record.SCHEMA_VERSION,
			revision = revision,
			registryKey = key,
			claim = claim,
		})
	end

	local function foreign(raw: unknown, current: NameRecord?, key: string?): boolean
		return raw ~= nil and (current == nil or current.registryKey ~= key)
	end

	local function claimOf(current: NameRecord?): Claim?
		return if current == nil or current.claim == false then nil else current.claim
	end

	local function identified(displayName: unknown, userId: unknown, characterId: unknown): string?
		local key = policy.registryKey(displayName)
		return if whole(userId, 1, Record.MAX_SAFE_INTEGER)
				and Value.opaque(characterId, Record.MAX_CHARACTER_ID_BYTES) ~= nil
			then key
			else nil
	end

	local function standing(raw: unknown): NameRecord?
		return issued[raw] or Record.validate(raw)
	end

	function Record.copy(raw: unknown): NameRecord?
		return Record.validate(raw)
	end

	function Record.empty(displayNameRaw: unknown): NameRecord?
		local key = policy.registryKey(displayNameRaw)
		return if key == nil then nil else recorded(key, 0, false)
	end

	function Record.equal(leftRaw: unknown, rightRaw: unknown): boolean
		local left = Record.validate(leftRaw)
		local right = Record.validate(rightRaw)
		return left ~= nil and right ~= nil and Codec.equalData(left, right)
	end

	function Record.claim(currentRaw: unknown, requestedRaw: unknown): (NameRecord?, string)
		local requested = copiedClaim(requestedRaw)
		if requested == nil then
			return nil, "invalid"
		end
		local key = (policy.registryKey(requested.displayName))
		local current = standing(currentRaw)
		if foreign(currentRaw, current, key) then
			return nil, "invalid"
		end
		if current ~= nil and current.claim == false and current.revision >= Record.MAX_REVISION then
			return current, "exhausted"
		end
		local ok, nextClaim, status = pcall(registry.claim, claimOf(current), requested)
		if not ok then
			return nil, "invalid"
		end
		if status ~= "claimed" then
			return current, status
		end
		return recorded(key, if current == nil then 0 else current.revision + 1, nextClaim), "claimed"
	end

	function Record.release(
		currentRaw: unknown,
		displayNameRaw: unknown,
		userId: unknown,
		characterId: unknown
	): (NameRecord?, string)
		local key = identified(displayNameRaw, userId, characterId)
		if key == nil then
			return nil, "invalid"
		end
		local current = standing(currentRaw)
		if foreign(currentRaw, current, key) then
			return nil, "invalid"
		end
		local ok, _, status = pcall(registry.release, claimOf(current), userId, characterId)
		if not ok then
			return nil, "invalid"
		end
		if status ~= "released" then
			return current, status
		end
		if current == nil or current.revision >= Record.MAX_REVISION then
			return current, "exhausted"
		end
		return recorded(key, current.revision + 1, false), "released"
	end

	function Record.availability(
		currentRaw: unknown,
		displayNameRaw: unknown,
		userId: unknown,
		characterId: unknown
	): string
		local key = identified(displayNameRaw, userId, characterId)
		if key == nil then
			return "invalid"
		end
		local current = if currentRaw == nil then nil else Record.validate(currentRaw)
		if foreign(currentRaw, current, key) then
			return "invalid"
		end
		local ok, status = pcall(registry.availability, claimOf(current), userId, characterId)
		return if ok then status else "invalid"
	end

	return table.freeze(Record)
end

return table.freeze({ create = create })
