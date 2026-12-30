--!strict
--!native

local Read = require("../internal/read")
local Value = require("../../kernel/value")
export type QuestProgress = { status: string, step: number, counts: { [string]: number }? }

export type Record = {
	version: number,
	zoneId: string,
	characterId: string,
	quests: { [string]: QuestProgress },
	semanticEventIds: { [string]: boolean },
}

export type Config = {
	read version: number,
	read maxIdLength: number,
	read maxCharacterIdLength: number,
	read maxEventIdLength: number,
	read maxEvents: number,
	read maxQuests: number,
	read maxCounts: number,
	read maxStep: number,
	read maxCount: number,
	read eventPrefix: string,
	read statuses: { [string]: boolean },
	read claimableStatuses: { [string]: boolean },
	read receiptStatus: string,
	read eventIdAllowed: (string) -> boolean,
}
export type API = {
	read CURRENT_VERSION: number,
	read STATUSES: { [string]: boolean },
	read MAX_EVENT_ID_LENGTH: number,
	read MAX_EVENTS: number,
	read create: (unknown, unknown, unknown, unknown?) -> (Record?, string?),
	read decode: (unknown) -> (Record?, string?),
	read copyQuests: (unknown) -> ({ [string]: QuestProgress }?, string?),
	read copySemanticEventIds: (unknown) -> ({ [string]: boolean }?, string?),
	read storageQuests: (unknown) -> ({ [string]: QuestProgress }?, string?),
	read fromStorageQuests: (
		unknown,
		unknown,
		unknown,
		{ [string]: boolean }?,
		((string, QuestProgress) -> { [string]: number }?)?
	) -> (Record?, string?),
	read key: (string, string) -> string,
}
local function journal(config: Config): API
	config = table.freeze(table.clone(config))
	for _, limit in
		{
			config.version,
			config.maxIdLength,
			config.maxCharacterIdLength,
			config.maxEventIdLength,
			config.maxEvents,
			config.maxQuests,
			config.maxCounts,
		}
	do
		assert(limit >= 1 and limit < math.huge and limit % 1 == 0, "invalid journal bound")
	end
	for _, limit in { config.maxStep, config.maxCount } do
		assert(limit >= 0 and limit < math.huge and limit % 1 == 0, "invalid journal progress bound")
	end
	assert(config.eventPrefix ~= "" and config.statuses[config.receiptStatus] == true, "invalid journal receipt policy")
	local STATUSES = table.freeze(table.clone(config.statuses))
	local EVENT_PATTERN = "^" .. string.gsub(config.eventPrefix, "(%W)", "%%%1") .. "(.+)$"
	local CLAIMABLE_STATUSES = table.freeze(table.clone(config.claimableStatuses))

	local function copyCounts(questId: string, raw: unknown): ({ [string]: number }?, string?)
		if type(raw) ~= "table" then
			return nil, "counts_not_a_table:" .. questId
		end
		local counts: { [string]: number } = {}
		local entries = 0
		for objectiveId, count in raw do
			entries += 1
			if entries > config.maxCounts then
				return nil, "too_many_counts:" .. questId
			end
			local id, reached = Value.opaque(objectiveId, config.maxIdLength), Value.whole(count, 0, config.maxCount)
			if id == nil or reached == nil then
				return nil, "invalid_objective_count:" .. questId
			end
			counts[id] = reached
		end
		return counts, nil
	end

	local function copyQuests(raw: unknown): ({ [string]: QuestProgress }?, string?)
		if type(raw) ~= "table" then
			return nil, "quests_not_a_table"
		end
		local quests: { [string]: QuestProgress } = {}
		local questCount = 0
		for key, entry in raw do
			questCount += 1
			if questCount > config.maxQuests then
				return nil, "too_many_quests"
			end
			local questId = Value.opaque(key, config.maxIdLength)
			if questId == nil then
				return nil, "invalid_quest_id"
			end
			local fields = Value.raw(entry)
			local step = if fields ~= nil then Value.whole(fields.step, 0, config.maxStep) else nil
			if fields == nil or step == nil or type(fields.status) ~= "string" or not STATUSES[fields.status] then
				return nil, "invalid_quest_progress:" .. questId
			end
			local progress: QuestProgress = { status = fields.status, step = step }
			if fields.counts ~= nil then
				local counts, reason = copyCounts(questId, fields.counts)
				if counts == nil then
					return nil, reason
				end
				progress.counts = counts
			end
			quests[questId] = progress
		end
		return quests, nil
	end

	local function copySemanticEventIds(raw: unknown): ({ [string]: boolean }?, string?)
		if raw == nil then
			return {}, nil
		elseif type(raw) ~= "table" then
			return nil, "semantic_events_not_a_table"
		end
		local copied: { [string]: boolean } = {}
		local count = 0
		for key, answered in raw do
			count += 1
			local eventId = Value.opaque(key, config.maxEventIdLength)
			if count > config.maxEvents or eventId == nil or not config.eventIdAllowed(eventId) or answered ~= true then
				return nil, "invalid_semantic_event_id"
			end
			copied[eventId] = true
		end
		return copied, nil
	end

	local function create(
		zoneId: unknown,
		characterId: unknown,
		quests: unknown,
		semanticEventIds: unknown?
	): (Record?, string?)
		local zone = Value.opaque(zoneId, config.maxIdLength)
		if zone == nil then
			return nil, "invalid_zone_id"
		end
		local character = Value.opaque(characterId, config.maxCharacterIdLength)
		if character == nil then
			return nil, "invalid_character_id"
		end
		local copied, reason = copyQuests(quests)
		if copied == nil then
			return nil, reason
		end
		local copiedEvents, eventReason = copySemanticEventIds(semanticEventIds)
		if copiedEvents == nil then
			return nil, eventReason
		elseif Read.count(copied) + Read.count(copiedEvents) > config.maxQuests then
			return nil, "too_many_quest_records"
		end
		return {
			version = config.version,
			zoneId = zone,
			characterId = character,
			quests = copied,
			semanticEventIds = copiedEvents,
		},
			nil
	end

	local function decode(raw: unknown): (Record?, string?)
		local fields = Value.raw(raw)
		if fields == nil then
			return nil, "record_not_a_table"
		elseif fields.version ~= config.version then
			return nil, "unsupported_version:" .. tostring(fields.version)
		end
		return create(fields.zoneId, fields.characterId, fields.quests, fields.semanticEventIds)
	end

	local function eventIdOf(id: string): string?
		local eventId: string? = string.match(id, EVENT_PATTERN)
		return eventId
	end

	local function admit(
		quests: { [string]: QuestProgress },
		knownQuestIds: { [string]: boolean }?,
		repair: ((string, QuestProgress) -> { [string]: number }?)?
	): string?
		local suspects: { string } = {}
		for questId, progress in quests do
			local uncounted = progress.step > 0
				and CLAIMABLE_STATUSES[progress.status]
				and (progress.counts == nil or next(progress.counts) == nil)
			local unknown = knownQuestIds ~= nil and knownQuestIds[questId] ~= true
			if uncounted or unknown or eventIdOf(questId) ~= nil then
				table.insert(suspects, questId)
			end
		end
		table.sort(suspects)
		for _, questId in suspects do
			if eventIdOf(questId) ~= nil then
				return "reserved_quest_id:" .. questId
			elseif knownQuestIds ~= nil and knownQuestIds[questId] ~= true then
				return "unknown_quest_id:" .. questId
			end
			local status, step = quests[questId].status, quests[questId].step
			local missing: QuestProgress = { status = status, step = step }
			local supplied: unknown = if repair ~= nil then repair(questId, Value.freezeDeep(missing)) else nil
			if supplied == nil then
				return "quest_progress_counts_missing:" .. questId
			end
			local counts, reason = copyCounts(questId, supplied)
			if counts == nil or next(counts) == nil then
				return reason or "quest_progress_counts_missing:" .. questId
			end
			quests[questId] = { status = status, step = step, counts = counts }
		end
		return nil
	end

	local function storageQuests(recordRaw: unknown): ({ [string]: QuestProgress }?, string?)
		local record, reason = decode(recordRaw)
		if record == nil then
			return nil, reason
		end
		local refusal = admit(record.quests, nil, nil)
		if refusal ~= nil then
			return nil, refusal
		end
		local stored = record.quests
		for eventId in record.semanticEventIds do
			stored[config.eventPrefix .. eventId] = { status = config.receiptStatus, step = 0 }
		end
		return stored, nil
	end

	local function fromStorageQuests(
		zoneId: unknown,
		characterId: unknown,
		raw: unknown,
		knownQuestIds: { [string]: boolean }?,
		repair: ((string, QuestProgress) -> { [string]: number }?)?
	): (Record?, string?)
		if type(raw) ~= "table" then
			return nil, "quests_not_a_table"
		end
		local quests: Value.Raw = {}
		local semanticEventIds: { [string]: boolean } = {}
		for id, value in raw do
			local eventId: string? = if type(id) == "string" then eventIdOf(id) else nil
			if eventId == nil then
				quests[id] = value
				continue
			end
			local progress = Value.raw(value)
			if
				progress == nil
				or progress.status ~= config.receiptStatus
				or progress.step ~= 0
				or progress.counts ~= nil
			then
				return nil, "invalid_stored_semantic_event"
			end
			semanticEventIds[eventId] = true
		end
		local record, reason = create(zoneId, characterId, quests, semanticEventIds)
		if record == nil then
			return nil, reason
		end
		local refusal = admit(record.quests, knownQuestIds, repair)
		return if refusal == nil then record else nil, refusal
	end

	local function key(zoneId: string, characterId: string): string
		return tostring(#zoneId) .. ":" .. zoneId .. characterId
	end

	return table.freeze({
		CURRENT_VERSION = config.version,
		STATUSES = STATUSES,
		create = create,
		decode = decode,
		copyQuests = copyQuests,
		copySemanticEventIds = copySemanticEventIds,
		storageQuests = storageQuests,
		fromStorageQuests = fromStorageQuests,
		MAX_EVENT_ID_LENGTH = config.maxEventIdLength,
		MAX_EVENTS = config.maxEvents,
		key = key,
	})
end

return table.freeze({ journal = journal })
