--!strict
--!native

local Allies = require("./allies")
local Chronicle = require("./chronicle")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("./shape")
local Value = require("../../kernel/value")

export type FellowshipIdentity = {
	fellowshipId: string,
	nameId: string,
	realmId: string,
	memberUserId: number,
	lastKnownStewardUserId: number,
	observedRevision: number,
}
export type State =
	{ fellowship: FellowshipIdentity | false, recentAllies: Allies.State, vowChronicle: Chronicle.State }
export type Config = {
	maxId: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	definitions: { Chronicle.Definition },
	emptyAllies: (unknown) -> Allies.State?,
	projectAllies: (unknown) -> Allies.State?,
	emptyChronicle: (unknown) -> Chronicle.State?,
	projectChronicle: (unknown, unknown) -> Chronicle.State?,
}
local IDENTITY_FIELDS =
	Fields.set("fellowshipId", "nameId", "realmId", "memberUserId", "lastKnownStewardUserId", "observedRevision")
local PROFILE_FIELDS = Fields.set("fellowship", "recentAllies", "vowChronicle")

local need = Read.need

local Profiles = {}

function Profiles.profile(config: Config)
	local function identity(value: unknown, userId: unknown): FellowshipIdentity?
		return Read.from(Value.record(value, IDENTITY_FIELDS, true), function(raw): FellowshipIdentity
			local steward = need(Shape.number(raw.lastKnownStewardUserId))
			local revision = need(Shape.number(raw.observedRevision))
			Read.check(
				raw.memberUserId == userId and not (steward < 1) and revision >= 0 and revision == math.floor(revision)
			)
			return {
				fellowshipId = need(Value.opaque(raw.fellowshipId, config.maxId)),
				nameId = need(Read.known(config.nameIds, raw.nameId)),
				realmId = need(Read.known(config.realms, raw.realmId)),
				memberUserId = need(Shape.number(raw.memberUserId)),
				lastKnownStewardUserId = steward,
				observedRevision = revision,
			}
		end)
	end
	local function frozen(value: State): State
		return Shape.freezeDeep(value)
	end
	return table.freeze({
		default = function(userId: unknown, characterId: unknown): State?
			local recent, chronicle = config.emptyAllies(userId), config.emptyChronicle(characterId)
			if recent == nil or chronicle == nil then
				return nil
			end
			return frozen({ fellowship = false, recentAllies = recent, vowChronicle = chronicle })
		end,
		project = function(value: unknown, userId: unknown, characterId: unknown): State?
			local raw = Value.record(value, PROFILE_FIELDS, true)
			if raw == nil then
				return nil
			end
			local fellowship: (FellowshipIdentity | false)? = if raw.fellowship == false
				then false
				else identity(raw.fellowship, userId)
			local recent, chronicle =
				config.projectAllies(raw.recentAllies), config.projectChronicle(raw.vowChronicle, config.definitions)
			if
				fellowship == nil
				or recent == nil
				or chronicle == nil
				or recent.userId ~= userId
				or chronicle.characterId ~= characterId
			then
				return nil
			end
			return frozen({ fellowship = fellowship, recentAllies = recent, vowChronicle = chronicle })
		end,
	})
end

return table.freeze(Profiles)
