--!strict
--!native

local Built = require("./internal/built-catalogs")

export type Targets = { [string]: string }

export type KindSpec = {
	event: string,
	required: { string },
	optional: { string }?,
	targetIdField: string?,
}

export type Objective = {
	id: string,
	kind: string,
	event: string?,
	targetId: string?,
	targets: Targets,
}

export type Quest = { id: string, objectives: { Objective } }

export type Event = {
	kind: string,
	questId: string?,
	objectiveId: string?,
	targets: Targets,
}

export type Binding = {
	questId: string,
	objectiveId: string,
	objectiveKind: string,
	event: string,
	targets: Targets,
}

export type Problem = { kind: string, field: string, detail: string }

export type EventContract = { kind: string, required: { string }, allowed: { [string]: boolean } }

export type Aliases = { [string]: { [string]: { [string]: { [string]: boolean } } } }

export type Config = {
	order: { string },
	kinds: { [string]: KindSpec },
	aliases: Aliases?,
}

export type Catalog = {
	read kinds: () -> { string },
	read events: () -> { string },
	read known: (kind: string) -> boolean,
	read contract: (event: string) -> EventContract?,
	read eventOf: (objective: Objective) -> string?,
	read targetsOf: (objective: Objective) -> Targets,
	read validate: (objective: Objective) -> { Problem },
	read binding: (questId: string, objective: Objective) -> Binding?,
	read bindings: (quest: Quest) -> { Binding },
	read matches: (event: Event, binding: Binding) -> boolean,
	read bindingsFor: (quests: { Quest }, event: Event) -> { Binding },
}

local Objectives = {}

function Objectives.catalog(config: Config): Catalog
	local order = table.clone(config.order)
	local kinds = config.kinds
	local aliases: Aliases = config.aliases or {}
	for _, kind in order do
		assert(kinds[kind] ~= nil, "objective kind " .. kind .. " has no specification")
	end

	local function eventOf(objective: Objective): string?
		if objective.event ~= nil and objective.event ~= "" then
			return objective.event
		end
		local spec = kinds[objective.kind]
		return if spec ~= nil then spec.event else nil
	end

	local function aliasField(objective: Objective): string
		local spec = kinds[objective.kind]
		return if spec ~= nil and spec.targetIdField ~= nil then spec.targetIdField else "targetId"
	end

	local function targetsOf(objective: Objective): Targets
		local targets: Targets = {}
		for field, value in objective.targets do
			if field ~= "" and value ~= "" then
				targets[field] = value
			end
		end
		local targetId = objective.targetId
		if targetId ~= nil and targetId ~= "" then
			local field = aliasField(objective)
			if targets[field] == nil then
				targets[field] = targetId
			end
		end
		return targets
	end

	local function binding(questId: string, objective: Objective): Binding?
		local event = eventOf(objective)
		if event == nil then
			return nil
		end
		return {
			questId = questId,
			objectiveId = objective.id,
			objectiveKind = objective.kind,
			event = event,
			targets = targetsOf(objective),
		}
	end

	local function bindings(quest: Quest): { Binding }
		local out: { Binding } = {}
		for _, objective in quest.objectives do
			local found = binding(quest.id, objective)
			if found ~= nil then
				table.insert(out, found)
			end
		end
		return out
	end

	local function targetMatches(event: Event, field: string, expected: string): boolean
		local actual = event.targets[field]
		if actual == expected then
			return true
		end
		local byField = aliases[event.kind]
		local byExpected = if byField ~= nil then byField[field] else nil
		local accepted = if byExpected ~= nil then byExpected[expected] else nil
		return accepted ~= nil and actual ~= nil and accepted[actual] == true
	end

	local function matches(event: Event, candidate: Binding): boolean
		if
			event.kind ~= candidate.event
			or event.questId ~= nil and event.questId ~= candidate.questId
			or event.objectiveId ~= nil and event.objectiveId ~= candidate.objectiveId
		then
			return false
		end
		for field, expected in candidate.targets do
			if not targetMatches(event, field, expected) then
				return false
			end
		end
		return true
	end

	local function concerns(event: Event, objective: Objective): boolean
		if eventOf(objective) ~= event.kind or event.objectiveId ~= nil and event.objectiveId ~= objective.id then
			return false
		end
		for field, expected in objective.targets do
			if field ~= "" and expected ~= "" and not targetMatches(event, field, expected) then
				return false
			end
		end
		local targetId, field = objective.targetId or "", aliasField(objective)
		return targetId == "" or (objective.targets[field] or "") ~= "" or targetMatches(event, field, targetId)
	end

	local catalog = table.freeze({
		kinds = function(): { string }
			return table.clone(order)
		end,
		events = function(): { string }
			local out: { string } = {}
			local seen: { [string]: boolean } = {}
			for _, kind in order do
				local event = kinds[kind].event
				if not seen[event] then
					seen[event] = true
					table.insert(out, event)
				end
			end
			return out
		end,
		known = function(kind: string): boolean
			return kinds[kind] ~= nil
		end,
		contract = function(event: string): EventContract?
			local required: { string } = {}
			local allowed: { [string]: boolean } = {}
			local found = false
			for _, kind in order do
				local spec = kinds[kind]
				if spec.event == event then
					found = true
					for _, field in spec.required do
						if not allowed[field] then
							table.insert(required, field)
						end
						allowed[field] = true
					end
					for _, field in spec.optional or {} do
						allowed[field] = true
					end
				end
			end
			return if found then { kind = event, required = required, allowed = allowed } else nil
		end,
		eventOf = eventOf,
		targetsOf = targetsOf,
		validate = function(objective: Objective): { Problem }
			local problems: { Problem } = {}
			local spec = kinds[objective.kind]
			if spec == nil then
				return {
					{ kind = "bad_value", field = "kind", detail = "unknown objective kind: " .. objective.kind },
				}
			end
			local targets = targetsOf(objective)
			for _, field in spec.required do
				if targets[field] == nil then
					table.insert(problems, {
						kind = "missing_target",
						field = field,
						detail = ("objective kind '%s' requires %s or a targetId alias"):format(objective.kind, field),
					})
				end
			end
			return problems
		end,
		binding = binding,
		bindings = bindings,
		matches = matches,
		bindingsFor = function(quests: { Quest }, event: Event): { Binding }
			local out: { Binding } = {}
			for _, quest in quests do
				if event.questId ~= nil and event.questId ~= quest.id then
					continue
				end
				for _, objective in quest.objectives do
					local found = if concerns(event, objective) then binding(quest.id, objective) else nil
					if found ~= nil and matches(event, found) then
						table.insert(out, found)
					end
				end
			end
			return out
		end,
	})
	Built[catalog] = true
	return catalog
end

export type RoomProgress = { characterId: string, cycleId: string, cleared: { [string]: boolean } }
export type Placement = { id: string, boss: boolean?, room: number, packId: string? }
export type RoomStep =
	{ kind: "return" }
	| { kind: "room", index: number, name: string, cleared: number, total: number }
	| { kind: "boss" }
export type RunProjection = { runId: string | false | nil, status: string?, phaseIndex: number? }

function Objectives.resumeRooms(previous: RoomProgress?, characterId: string, cycleId: string): { [string]: boolean }
	return if previous ~= nil
			and previous.characterId == characterId
			and previous.cycleId == cycleId
		then table.clone(previous.cleared)
		else {}
end

function Objectives.absorbDefeats(cleared: { [string]: boolean }, dead: { [string]: boolean })
	for id in dead do
		cleared[id] = true
	end
end

function Objectives.nextRoom(
	rooms: { read [number]: { read id: string } },
	placements: { read [number]: Placement },
	defeated: { [string]: boolean },
	order: { string },
	roomName: (string) -> string
): RoomStep
	local indexByName: { [string]: number } = {}
	for index, room in rooms do
		indexByName[roomName(room.id)] = index
	end
	local packsByRoom: { [number]: { [string]: boolean } } = {}
	for _, placement in placements do
		if placement.boss then
			if defeated[placement.id] == true then
				return { kind = "return" }
			end
		else
			local packs = packsByRoom[placement.room] or {}
			local pack = placement.packId or placement.id
			packs[pack] = packs[pack] ~= false and defeated[placement.id] == true
			packsByRoom[placement.room] = packs
		end
	end
	for _, name in order do
		local index = indexByName[name]
		local packs = if index ~= nil then packsByRoom[index] else nil
		if packs ~= nil then
			local cleared, total = 0, 0
			for _, defeatedPack in packs do
				total += 1
				if defeatedPack then
					cleared += 1
				end
			end
			if cleared < total then
				return { kind = "room", index = index, name = name, cleared = cleared, total = total }
			end
		end
	end
	return { kind = "boss" }
end

function Objectives.projectedRoom(projection: RunProjection?): (number?, boolean)
	if projection == nil or not projection.runId then
		return nil, false
	elseif projection.status == "completed" then
		return 1, true
	end
	return if projection.status == "active" then projection.phaseIndex else nil, false
end

return table.freeze(Objectives)
