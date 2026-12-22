--!strict

local Channels = require("./channels")
local Value = require("../../kernel/value")

export type Phrase = { id: string, text: string, category: string?, channels: { string }? }
export type Config = { phrases: { Phrase }, maximumPhrases: number, maximumLength: number }
export type Admitted = { read id: string, read channel: string, read text: string, read category: string? }
export type Refusal = "phrase_unknown" | "channel_invalid" | "channel_not_allowed" | "rate_limited"
export type API = {
	read catalog: (channel: string?) -> { Phrase },
	read admit: (
		bucket: Channels.Bucket?,
		budget: Channels.Budget,
		now: number,
		phraseId: string,
		channel: string,
		cost: number?
	) -> (Admitted?, Refusal?, Channels.Bucket?),
}

local Phrases = {}

local function duplicate(phrase: Phrase): Phrase
	local channels = phrase.channels
	return {
		id = phrase.id,
		text = phrase.text,
		category = phrase.category,
		channels = if channels ~= nil then table.clone(channels) else nil,
	}
end

function Phrases.rules(config: Config): API
	assert(Value.whole(config.maximumPhrases, 1, math.huge) ~= nil, "invalid phrase limit")
	assert(Value.whole(config.maximumLength, 1, math.huge) ~= nil, "invalid phrase length limit")
	local limit = config.maximumLength
	assert(Value.dense(config.phrases, config.maximumPhrases) ~= nil, "invalid phrase list")
	local ordered: { Phrase } = {}
	local byId: { [string]: Phrase } = {}
	for _, phrase in config.phrases do
		assert(Value.opaque(phrase.id, limit) ~= nil, "invalid phrase id")
		assert(byId[phrase.id] == nil, "duplicate phrase id: " .. phrase.id)
		assert(Value.opaque(phrase.text, limit) ~= nil, "invalid phrase text: " .. phrase.id)
		assert(
			phrase.category == nil or Value.opaque(phrase.category, limit) ~= nil,
			"invalid phrase category: " .. phrase.id
		)
		local channels = phrase.channels
		if channels ~= nil then
			assert(Value.dense(channels, config.maximumPhrases) ~= nil, "invalid phrase channels: " .. phrase.id)
			for position, channel in channels do
				assert(
					Value.opaque(channel, limit) ~= nil and table.find(channels, channel) == position,
					"invalid phrase channels: " .. phrase.id
				)
			end
		end
		local kept = duplicate(phrase)
		table.insert(ordered, kept)
		byId[kept.id] = kept
	end

	local function allowed(phrase: Phrase, channel: string): boolean
		local channels = phrase.channels
		return channels == nil or table.find(channels, channel) ~= nil
	end

	local function catalog(channel: string?): { Phrase }
		local rows: { Phrase } = {}
		if channel ~= nil and Value.opaque(channel, limit) == nil then
			return rows
		end
		for _, phrase in ordered do
			if channel == nil or allowed(phrase, channel) then
				table.insert(rows, duplicate(phrase))
			end
		end
		return rows
	end

	local function admit(
		bucket: Channels.Bucket?,
		budget: Channels.Budget,
		now: number,
		phraseId: string,
		channel: string,
		cost: number?
	): (Admitted?, Refusal?, Channels.Bucket?)
		assert(cost == nil or (Value.finite(cost) and cost >= 0), "invalid phrase cost")
		local phrase = byId[phraseId]
		if phrase == nil then
			return nil, "phrase_unknown", bucket
		end
		if Value.opaque(channel, limit) == nil then
			return nil, "channel_invalid", bucket
		end
		if not allowed(phrase, channel) then
			return nil, "channel_not_allowed", bucket
		end
		local spent, remaining = Channels.consume(bucket, budget, now, cost)
		if not spent then
			return nil, "rate_limited", remaining
		end
		local admitted: Admitted = { id = phrase.id, channel = channel, text = phrase.text, category = phrase.category }
		return table.freeze(admitted), nil, remaining
	end

	return table.freeze({ catalog = catalog, admit = admit })
end

function Phrases.catalog(config: Config, channel: string?): { Phrase }
	return Phrases.rules(config).catalog(channel)
end

return table.freeze(Phrases)
