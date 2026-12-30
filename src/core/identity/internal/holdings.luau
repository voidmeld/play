--!strict
--!native

local Creation = require("../creation")
local CreationRecord = require("../creation-record")
local Modes = require("./modes")
local Policy = require("../policy")
local Read = require("../../internal/read")
local Roster = require("../roster")
local Value = require("../../../kernel/value")

type Seed = CreationRecord.Seed
type Receipt = CreationRecord.Receipt
type Character = Roster.CharacterIdentity
type Marks = { [string]: boolean }

export type Holdings = { roster: Roster.Roster, profiles: { Seed }, receipts: { Receipt } }
export type Identity = { userId: number, operationId: string, fingerprint: string, characterId: string }
export type Spent = { characterIds: Marks, operationIds: Marks, fingerprints: Marks }

local need, check = Read.need, Read.check

local function positionOf(rows: { read [number]: { read characterId: string } }, characterId: string): number?
	for index, row in rows do
		if row.characterId == characterId then
			return index
		end
	end
	return nil
end

local function without<T>(rows: { T }, index: number): { T }
	local out = table.clone(rows)
	table.remove(out, index)
	return out
end

local function sameCharacter(profile: Seed, character: Character): boolean
	return profile.characterId == character.characterId
		and profile.displayName == character.displayName
		and profile.realmId == character.realmId
		and profile.peopleId == character.peopleId
		and profile.classId == character.classId
		and profile.appearancePresetId == character.appearancePresetId
		and profile.createdAtUnix == character.createdAtUnix
		and character.lastPlayedAtUnix >= character.createdAtUnix
end

local function spent(marks: Spent, row: Identity): boolean
	return marks.operationIds[row.operationId] or marks.fingerprints[row.fingerprint] or false
end

local function fresh(marks: Spent, row: Identity): boolean
	return not spent(marks, row) and not marks.characterIds[row.characterId]
end

local function create(policy: Policy.Policy)
	local rosters, records = Roster.create(policy), CreationRecord.create(policy)

	local readRoster = Modes(function(raw: unknown, stored: boolean): Roster.Roster?
		local ok, roster = pcall(if stored then rosters.validateStored else rosters.validate, raw)
		return if ok then roster else nil
	end)

	local function decode(raw: Value.Raw, userId: number, stored: boolean): (Holdings, Spent)
		local roster = need(readRoster(raw.roster, stored))
		check(roster.userId == userId)
		local characters = roster.characters
		local readSeed = if stored then records.validateStored else records.validate
		local profiles = need(Read.arrayOf(raw.profiles, rosters.ACCOUNT_LIMIT, readSeed))
		local receipts = need(Read.arrayOf(raw.receipts, rosters.ACCOUNT_LIMIT, records.validateReceipt))
		check(#profiles == #characters and #receipts == #profiles)
		local marks: Spent = { characterIds = {}, operationIds = {}, fingerprints = {} }
		for index, profile in profiles do
			need(Value.whole(characters[index].lastPlayedAtUnix, 0, records.MAX_SAFE_INTEGER))
			check(
				profile.userId == userId
					and sameCharacter(profile, characters[index])
					and records.receiptMatchesSeed(receipts[index], profile, stored)
					and fresh(marks, profile)
			)
			marks.characterIds[profile.characterId] = true
			marks.operationIds[profile.operationId] = true
			marks.fingerprints[profile.fingerprint] = true
		end
		return { roster = roster, profiles = profiles, receipts = receipts }, marks
	end

	local function commits(held: Holdings, state: Creation.State, stored: boolean): boolean
		local index = positionOf(held.profiles, state.characterId)
		if index == nil or not records.matchesTransaction(held.profiles[index], state, stored) then
			return false
		end
		local receipt = held.receipts[index]
		return state.fence >= receipt.fence
			and (
				(state.phase == "committed" and state.revision >= receipt.committedRevision)
				or (state.phase == "lease_released" and state.revision > receipt.committedRevision)
			)
	end

	local function removed(held: Holdings, characterId: string): Holdings?
		local index = positionOf(held.roster.characters, characterId)
		if index == nil then
			return nil
		end
		return {
			roster = {
				schemaVersion = rosters.SCHEMA_VERSION,
				userId = held.roster.userId,
				characters = without(held.roster.characters, index),
			},
			profiles = without(held.profiles, index),
			receipts = without(held.receipts, index),
		}
	end

	return table.freeze({
		roster = rosters,
		records = records,
		decode = decode,
		commits = commits,
		removed = removed,
	})
end

return table.freeze({ create = create, positionOf = positionOf, spent = spent, fresh = fresh })
