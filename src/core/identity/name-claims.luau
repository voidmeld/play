--!strict
--!native

local Fields = require("../internal/fields")
local Policy = require("./policy")
local Value = require("../../kernel/value")

export type Claim = {
	displayName: string,
	userId: number,
	characterId: string,
	claimedAtUnix: number,
	schemaVersion: number,
}
export type ClaimStatus = "claimed" | "owned" | "taken"
export type ReleaseStatus = "released" | "absent" | "mismatch"
export type Availability = "available" | "owned" | "taken"
local function create(policy: Policy.Policy)
	local SCHEMA_VERSION = 1
	local KNOWN_FIELDS: { [string]: boolean } =
		Fields.set("displayName", "userId", "characterId", "claimedAtUnix", "schemaVersion")

	local function check(accepted: boolean, message: string)
		if not accepted then
			error("NameRegistryKernel: " .. message, 3)
		end
	end

	local function expect<T>(value: T?, message: string): T
		if value == nil then
			error("NameRegistryKernel: " .. message, 3)
		end
		return value
	end

	local function validate(candidate: unknown): Claim
		local raw = expect(Value.raw(candidate), "claim must be a table")
		for key in raw do
			if type(key) ~= "string" or not KNOWN_FIELDS[key] then
				error("NameRegistryKernel: unknown claim field " .. tostring(key), 2)
			end
		end
		check(raw.schemaVersion == SCHEMA_VERSION, "unsupported schemaVersion")
		local nameOk, displayName = policy.validateName(raw.displayName)
		if not nameOk or type(displayName) ~= "string" or displayName ~= raw.displayName then
			error("NameRegistryKernel: displayName is invalid or noncanonical", 2)
		end
		local userId = expect(Value.whole(raw.userId, 1, math.huge), "userId must be a positive whole number")
		local characterId =
			expect(Value.opaque(raw.characterId, 64), "characterId must be a non-empty string of at most 64 bytes")
		local at =
			expect(Value.whole(raw.claimedAtUnix, 0, math.huge), "claimedAtUnix must be a non-negative whole number")
		return {
			schemaVersion = SCHEMA_VERSION,
			displayName = displayName,
			userId = userId,
			characterId = characterId,
			claimedAtUnix = at,
		}
	end

	local function claim(current: unknown, requested: unknown): (Claim, ClaimStatus)
		local nextClaim = validate(requested)
		if current == nil then
			return nextClaim, "claimed"
		end
		local existing = validate(current)
		check(
			policy.registryKey(existing.displayName) == policy.registryKey(nextClaim.displayName),
			"current and requested claims belong to different registry keys"
		)
		if existing.userId == nextClaim.userId and existing.characterId == nextClaim.characterId then
			return existing, "owned"
		end
		return existing, "taken"
	end

	local function release(current: unknown, userId: unknown, characterId: unknown): (Claim?, ReleaseStatus)
		if current == nil then
			return nil, "absent"
		end
		local existing = validate(current)
		check(Value.whole(userId, 1, math.huge) ~= nil and Value.nonempty(characterId), "release identity is invalid")
		if existing.userId ~= userId or existing.characterId ~= characterId then
			return existing, "mismatch"
		end
		return nil, "released"
	end

	local function availability(current: unknown, userId: unknown, characterId: unknown): Availability
		if current == nil then
			return "available"
		end
		local existing = validate(current)
		if existing.userId == userId and existing.characterId == characterId then
			return "owned"
		end
		return "taken"
	end

	return table.freeze({
		validate = validate,
		claim = claim,
		release = release,
		availability = availability,
		SCHEMA_VERSION = SCHEMA_VERSION,
	})
end

return table.freeze({ create = create })
