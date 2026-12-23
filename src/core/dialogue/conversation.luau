--!strict
--!native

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

local Conversation = {}

local function limit(value: number?, default: number, name: string): number
	local chosen = if value == nil then default else value
	assert(chosen >= 1 and chosen == math.floor(chosen) and chosen < math.huge, `{name} must be a positive integer`)
	return chosen
end

local function count(value: unknown): number?
	return if type(value) == "number" and value == value and value >= 0 and value < math.huge then value else nil
end

local function integer(value: unknown): boolean
	return type(value) == "number" and value == math.floor(value)
end

local function admitPages(raw: unknown, maxPages: number): { Page }?
	local rows = Value.raw(raw)
	if rows == nil then
		return nil
	end
	local pages: { Page } = {}
	for i = 1, math.min(#rows, maxPages) do
		local page = Value.raw(rows[i])
		if page == nil then
			continue
		end
		local body, kind = page.body, page.kind
		if type(body) == "string" and (kind == "story" or kind == "tasks") then
			local objectives: { string }? = nil
			local lines = Value.raw(page.objectives)
			if lines ~= nil then
				local clean: { string } = {}
				for j = 1, #lines do
					local line = lines[j]
					if type(line) == "string" then
						table.insert(clean, line)
					end
				end
				if #clean > 0 then
					objectives = clean
				end
			end
			table.insert(pages, { body = body, kind = kind, objectives = objectives })
		end
	end
	return if #pages > 0 then pages else nil
end

local function admitRewards(raw: unknown, maxItems: number): Rewards?
	local row = Value.raw(raw)
	if row == nil then
		return nil
	end
	local items: { RewardItem } = {}
	local rows = Value.raw(row.items)
	if rows ~= nil then
		for i = 1, math.min(#rows, maxItems) do
			local item = Value.raw(rows[i])
			if item == nil then
				continue
			end
			local id, name, quantity = item.id, item.name, count(item.count)
			if type(id) ~= "string" or type(name) ~= "string" or quantity == nil then
				continue
			end
			local icon = item.iconAssetId
			table.insert(items, {
				id = id,
				name = name,
				count = math.floor(quantity),
				iconAssetId = if type(icon) == "number" and icon > 0 then icon else nil,
			})
		end
	end
	local xp, gold = count(row.xp), count(row.gold)
	xp = if xp ~= nil and xp > 0 then math.floor(xp) else nil
	gold = if gold ~= nil and gold > 0 then math.floor(gold) else nil
	if xp == nil and gold == nil and #items == 0 then
		return nil
	end
	return { xp = xp, gold = gold, items = items }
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

	local function admit(raw: unknown): Conversation?
		local row = Value.raw(raw)
		if row == nil then
			return nil
		end
		local title, body, npcId = row.title, row.body, row.npcId
		local audioAssetId, rewardText, trainer = row.audioAssetId, row.rewardText, row.trainer
		local service, turnIn, rewardsGranted = row.service, row.turnInChoiceIndex, row.rewardsGranted
		if service ~= nil and (type(service) ~= "string" or services[service] ~= true) then
			return nil
		end
		if rewardsGranted ~= nil and type(rewardsGranted) ~= "boolean" then
			return nil
		end
		if type(title) ~= "string" or type(body) ~= "string" or type(npcId) ~= "string" or npcId == "" then
			return nil
		end
		local fields = Value.raw(row.choices)
		if fields == nil then
			return nil
		end
		if audioAssetId ~= nil and (type(audioAssetId) ~= "number" or audioAssetId <= 0) then
			return nil
		end
		if rewardText ~= nil and type(rewardText) ~= "string" then
			return nil
		end
		if trainer ~= nil and type(trainer) ~= "boolean" then
			return nil
		end
		if turnIn ~= nil and not integer(turnIn) then
			return nil
		end
		local choices: { string } = {}
		for i, choice in fields do
			if type(i) ~= "number" or type(choice) ~= "string" then
				return nil
			end
			choices[i] = choice
		end
		local turnInIndex: number? = if type(turnIn) == "number" then turnIn else nil
		if turnInIndex ~= nil and (turnInIndex < 1 or turnInIndex > #choices) then
			return nil
		end
		return {
			title = title,
			body = body,
			choices = choices,
			npcId = npcId,
			audioAssetId = if type(audioAssetId) == "number" then audioAssetId else nil,
			rewardText = if type(rewardText) == "string" then rewardText else nil,
			trainer = if type(trainer) == "boolean" then trainer else nil,
			service = if type(service) == "string" then service else nil,
			turnInChoiceIndex = turnInIndex,
			pages = admitPages(row.pages, maxPages),
			rewards = admitRewards(row.rewards, maxRewardItems),
			rewardsGranted = if type(rewardsGranted) == "boolean" then rewardsGranted else nil,
		}
	end

	local function choosable(conversation: Conversation, index: unknown): boolean
		return type(index) == "number" and integer(index) and index >= 1 and index <= #conversation.choices
	end

	local function request(npcId: unknown, index: unknown): Request
		if
			type(npcId) == "string"
			and #npcId > 0
			and #npcId <= maxNpcIdLength
			and type(index) == "number"
			and integer(index)
			and index >= 1
			and index <= maxChoiceIndex
		then
			return { kind = "choice", npcId = npcId, index = index }
		end
		return { kind = "refused", npcId = npcId, index = index }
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
