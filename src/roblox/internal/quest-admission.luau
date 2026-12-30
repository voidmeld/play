--!strict

local Journal = require("../../core/quest/journal")
local Lease = require("./quest-lease")
local Value = require("../../kernel/value")

type Entry<Z> = Lease.Entry<Z>
export type DirtyRefusal = { read index: number, read characterId: string?, read reason: string }
export type Prepared<Z> = {
	characterId: string,
	entry: Entry<Z>,
	stored: { [string]: Journal.QuestProgress },
	record: Journal.Record,
}

return function<Z>(
	journal: Journal.API,
	entries: { [string]: Entry<Z> },
	leaseLapsed: (string, Entry<Z>) -> boolean,
	apply: (Prepared<Z>) -> ()
)
	local function unwritable(characterId: string, entry: Entry<Z>): string?
		if entries[characterId] ~= entry then
			return "not_attached"
		elseif entry.phase ~= "active" then
			return entry.reason or "writes_stopped"
		end
		return nil
	end

	local function admitRecord(
		characterId: string,
		entry: Entry<Z>,
		rawRecord: unknown,
		draft: boolean
	): (Prepared<Z>?, string?)
		local fields = if Value.hasMetatable(rawRecord) then nil else Value.raw(rawRecord)
		if fields == nil then
			return nil, "record_invalid"
		end
		local decoded: Journal.Record?, reason: string? = nil, nil
		if draft and fields.version == nil then
			decoded, reason = journal.create(entry.zoneId, characterId, fields.quests, fields.semanticEventIds)
		else
			decoded, reason = journal.decode(rawRecord)
		end
		if decoded == nil then
			return nil, reason or "record_invalid"
		elseif decoded.characterId ~= characterId or decoded.zoneId ~= entry.zoneId then
			return nil, "identity_mismatch"
		end
		local stored, storedReason = journal.storageQuests(decoded)
		if stored == nil then
			return nil, storedReason or "record_invalid"
		end
		return { characterId = characterId, entry = entry, stored = stored, record = decoded }, nil
	end

	local function prepareDirty(characterId: string, rawRecord: unknown): (Prepared<Z>?, string?)
		local entry = entries[characterId]
		if entry == nil then
			return nil, "not_attached"
		elseif entry.phase ~= "active" then
			return nil, entry.reason or "writes_stopped"
		elseif leaseLapsed(characterId, entry) then
			return nil, if entry.reacquiring then "lease_reacquiring" else entry.reason or "lease_lost"
		end
		local stopped = unwritable(characterId, entry)
		if stopped ~= nil then
			return nil, stopped
		end
		return admitRecord(characterId, entry, rawRecord, true)
	end

	local function admitDirtyBatch(updates: { unknown }): { DirtyRefusal }
		local prepared: { Prepared<Z> } = {}
		local indexes: { number } = {}
		local refused: { DirtyRefusal } = {}
		local seen: { [string]: boolean } = {}
		local function refuse(index: number, characterId: string?, reason: string)
			table.insert(refused, { index = index, characterId = characterId, reason = reason })
		end
		for index, rawUpdate in updates do
			local update = if Value.hasMetatable(rawUpdate) then nil else Value.raw(rawUpdate)
			local characterId = if update ~= nil then update.characterId else nil
			if update == nil or type(characterId) ~= "string" then
				refuse(index, nil, "update_invalid")
			elseif seen[characterId] then
				refuse(index, characterId, "character_duplicate")
			else
				seen[characterId] = true
				local nextDirty, reason = prepareDirty(characterId, update.record)
				if nextDirty == nil then
					refuse(index, characterId, reason or "record_invalid")
				else
					table.insert(prepared, nextDirty)
					table.insert(indexes, index)
				end
			end
		end
		for position, nextDirty in prepared do
			local reason = unwritable(nextDirty.characterId, nextDirty.entry)
			if reason ~= nil then
				refuse(indexes[position], nextDirty.characterId, reason)
			end
		end
		if #refused > 0 then
			table.sort(refused, function(left: DirtyRefusal, right: DirtyRefusal): boolean
				return left.index < right.index
			end)
			return refused
		end
		for _, nextDirty in prepared do
			apply(nextDirty)
		end
		return refused
	end

	return { record = admitRecord, prepare = prepareDirty, batch = admitDirtyBatch }
end
