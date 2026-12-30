--!strict
--!native

local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type PageKind = "story" | "tasks"

export type Page = {
	body: string,
	kind: PageKind,
	objectives: { string }?,
}

export type RewardItem = { id: string, name: string, count: number, iconAssetId: number? }

export type Rewards = { xp: number?, gold: number?, items: { RewardItem } }

export type Conversation = {
	title: string,
	body: string,
	choices: { string },
	npcId: string,
	audioAssetId: number?,
	rewardText: string?,
	trainer: boolean?,
	service: string?,
	turnInChoiceIndex: number?,
	pages: { Page }?,
	rewards: Rewards?,
	rewardsGranted: boolean?,
}

export type Request =
	{ read kind: "choice", read npcId: string, read index: number }
	| { read kind: "refused", read npcId: unknown, read index: unknown }

export type Point = { x: number, y: number, z: number }

export type Config = {
	services: { string }?,
	maxPages: number?,
	maxRewardItems: number?,
	maxChoiceIndex: number?,
	maxNpcIdLength: number?,
}

export type Rules = {
	read admit: (raw: unknown) -> Conversation?,
	read choosable: (conversation: Conversation, index: unknown) -> boolean,
	read request: (npcId: unknown, index: unknown) -> Request,
}

local KINDS: { [string]: PageKind } = { story = "story", tasks = "tasks" }
local need, check = Read.need, Read.check

local Conversation = {}

local function limit(value: number?, default: number, name: string): number
	local chosen = if value == nil then default else value
	assert(chosen >= 1 and chosen == math.floor(chosen) and chosen < math.huge, `{name} must be a positive integer`)
	return chosen
end

local function count(value: unknown): number?
	local amount = Read.finite(value)
	return if amount ~= nil and amount >= 0 then math.floor(amount) else nil
end

local function earned(value: unknown): number?
	local amount = Read.finite(value)
	return if amount ~= nil and amount > 0 then math.floor(amount) else nil
end

local function collect<T>(raw: unknown, maximum: number, decode: Read.Decode<T>): { T }
	local rows = Value.raw(raw) or {}
	local out: { T } = {}
	for index = 1, math.min(#rows, maximum) do
		local row = decode(rows[index])
		if row ~= nil then
			table.insert(out, row)
		end
	end
	return out
end

local function readPage(raw: unknown): Page?
	return Read.from(Value.raw(raw), function(page): Page
		local body, kind = need(Shape.string(page.body)), need(Read.lookup(KINDS, page.kind))
		local objectives = collect(page.objectives, math.huge, Shape.string)
		return { body = body, kind = kind, objectives = if #objectives > 0 then objectives else nil }
	end)
end

local function readItem(raw: unknown): RewardItem?
	return Read.from(Value.raw(raw), function(item): RewardItem
		local icon = Shape.number(item.iconAssetId)
		return {
			id = need(Shape.string(item.id)),
			name = need(Shape.string(item.name)),
			count = need(count(item.count)),
			iconAssetId = if icon ~= nil and icon > 0 then icon else nil,
		}
	end)
end

local function admitRewards(raw: unknown, maxItems: number): Rewards?
	local row = Value.raw(raw)
	if row == nil then
		return nil
	end
	local rewards: Rewards =
		{ xp = earned(row.xp), gold = earned(row.gold), items = collect(row.items, maxItems, readItem) }
	return if rewards.xp ~= nil or rewards.gold ~= nil or #rewards.items > 0 then rewards else nil
end

function Conversation.rules(config: Config?): Rules
	local options: Config = config or {}
	local maxPages = limit(options.maxPages, 4, "maxPages")
	local maxRewardItems = limit(options.maxRewardItems, 12, "maxRewardItems")
	local maxChoiceIndex = limit(options.maxChoiceIndex, 20, "maxChoiceIndex")
	local maxNpcIdLength = limit(options.maxNpcIdLength, 64, "maxNpcIdLength")
	local services: { [string]: boolean } = {}
	for _, service in options.services or {} do
		assert(type(service) == "string" and service ~= "", "services must be non-empty strings")
		services[service] = true
	end

	local function knownService(value: unknown): string?
		return if type(value) == "string" and services[value] == true then value else nil
	end

	local function admit(raw: unknown): Conversation?
		return Read.from(Value.raw(raw), function(row): Conversation
			local npcId, audioAssetId = need(Shape.string(row.npcId)), Read.optional(row.audioAssetId, Shape.number)
			check(npcId ~= "" and not (audioAssetId ~= nil and audioAssetId <= 0))
			local choices: { string } = {}
			for index, choice in need(Value.raw(row.choices)) do
				choices[need(Shape.number(index))] = need(Shape.string(choice))
			end
			local pages = collect(row.pages, maxPages, readPage)
			return {
				title = need(Shape.string(row.title)),
				body = need(Shape.string(row.body)),
				choices = choices,
				npcId = npcId,
				audioAssetId = audioAssetId,
				rewardText = Read.optional(row.rewardText, Shape.string),
				trainer = Read.optional(row.trainer, Shape.boolean),
				service = Read.optional(row.service, knownService),
				turnInChoiceIndex = Read.optWhole(row.turnInChoiceIndex, 1, #choices),
				pages = if #pages > 0 then pages else nil,
				rewards = admitRewards(row.rewards, maxRewardItems),
				rewardsGranted = Read.optional(row.rewardsGranted, Shape.boolean),
			}
		end)
	end

	local function choosable(conversation: Conversation, index: unknown): boolean
		return type(index) == "number" and index == math.floor(index) and index >= 1 and index <= #conversation.choices
	end

	local function request(npcId: unknown, index: unknown): Request
		local speaker, choice = Value.opaque(npcId, maxNpcIdLength), Value.whole(index, 1, maxChoiceIndex)
		return if speaker == nil or choice == nil
			then { kind = "refused", npcId = npcId, index = index }
			else { kind = "choice", npcId = speaker, index = choice }
	end

	return table.freeze({ admit = admit, choosable = choosable, request = request })
end

function Conversation.within(actor: Point?, speaker: Point?, radius: number): boolean
	if actor == nil or speaker == nil or radius <= 0 then
		return false
	end
	local x, y, z = actor.x - speaker.x, actor.y - speaker.y, actor.z - speaker.z
	return x * x + y * y + z * z <= radius * radius
end

return table.freeze(Conversation)
