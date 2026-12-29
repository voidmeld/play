--!strict
--!native
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Grant = {
	abilityId: string,
	level: number,
}

export type GrantIndex = { [string]: number }

export type ProductionRegistry = { [string]: { Grant } }

export type ProductionRegistryResult = {
	ok: boolean,
	registry: ProductionRegistry?,
	problems: { string },
}

export type Config = { slotCount: number, maxLevel: number, kits: ProductionRegistry }
local System = {}
export type Lesson = { read abilityId: string, read requiredLevel: number }

local function sortedKeys<T>(rows: { [string]: T }): { string }
	local keys: { string } = {}
	for key in rows do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

function System.trainedKit(roster: { read [number]: Lesson }, level: number): ({ string }, { [string]: number })
	local eligible: { Lesson } = {}
	for _, lesson in roster do
		if lesson.requiredLevel <= level then
			table.insert(eligible, lesson)
		end
	end
	table.sort(eligible, function(a: Lesson, b: Lesson)
		if a.requiredLevel ~= b.requiredLevel then
			return a.requiredLevel < b.requiredLevel
		end
		return a.abilityId < b.abilityId
	end)
	local ids, ranks = {}, {}
	for _, lesson in eligible do
		table.insert(ids, lesson.abilityId)
		ranks[lesson.abilityId] = 1
	end
	return ids, ranks
end

function System.grants(config: Config)
	local SLOT_COUNT = config.slotCount
	local MAX_LEVEL = config.maxLevel
	local CLASS_KITS = config.kits
	local function forClass(classId: string): { Grant }?
		return CLASS_KITS[classId]
	end

	local function indexOf(grants: { Grant }): GrantIndex
		local out: GrantIndex = {}
		for _, grant in grants do
			out[grant.abilityId] = grant.level
		end
		return out
	end

	local function gateFor(index: GrantIndex, abilityId: string): number?
		local level = index[abilityId]
		return if level ~= nil and level > 1 then level else nil
	end

	local function isGranted(index: GrantIndex, abilityId: string, level: number): boolean
		return level >= (index[abilityId] or 1)
	end

	local function grantedIds(grants: { Grant }, level: number): { string }
		local out: { string } = {}
		for _, grant in grants do
			if level >= grant.level then
				out[#out + 1] = grant.abilityId
			end
		end
		return out
	end

	local function isWholeLevel(value: unknown): boolean
		return Value.whole(value, -math.huge, math.huge) ~= nil
	end

	local function problemsFor(grants: { Grant }, curve: string): { string }
		local out: { string } = {}
		if #grants ~= SLOT_COUNT then
			out[#out + 1] = ("kit must grant exactly %d abilities; found %d"):format(SLOT_COUNT, #grants)
		end
		local seen: { [string]: boolean } = {}
		local previous = 0
		local levels: { [number]: boolean } = {}
		local distinct = 0
		for i, grant in grants do
			if grant.abilityId == "" then
				out[#out + 1] = ("grant %d has an empty abilityId"):format(i)
			end
			if seen[grant.abilityId] then
				out[#out + 1] = ("grant %d repeats abilityId %q"):format(i, grant.abilityId)
			end
			seen[grant.abilityId] = true
			if not isWholeLevel(grant.level) or grant.level < 1 or grant.level > MAX_LEVEL then
				out[#out + 1] = ("grant %d level must be a whole number within 1..%d"):format(i, MAX_LEVEL)
			elseif grant.level < previous then
				out[#out + 1] = ("grant %d lowers the unlock level below its predecessor"):format(i)
			end
			if not levels[grant.level] then
				levels[grant.level] = true
				distinct += 1
			end
			previous = grant.level
		end
		if #grants > 0 and grants[1].level ~= 1 then
			out[#out + 1] = "the first kit slot must be granted at level 1"
		end
		if curve == "release" then
			if distinct ~= #grants then
				out[#out + 1] = "a release curve must grant each slot at a distinct level"
			end
			if #grants > 0 and grants[#grants].level ~= MAX_LEVEL then
				out[#out + 1] = ("a release curve must grant its final slot at level %d"):format(MAX_LEVEL)
			end
		elseif curve == "class_schema" then
			for index, grant in grants do
				if grant.level ~= index then
					out[#out + 1] = ("class schema grant %d must unlock at level %d"):format(index, index)
				end
			end
		elseif curve ~= "slice" then
			out[#out + 1] = "unknown grant curve: " .. curve
		end
		return out
	end

	local function problemsForClassSchema(grants: { Grant }): { string }
		return problemsFor(grants, "class_schema")
	end

	local function compileProductionRegistry(
		authoritiesValue: unknown,
		expectedClassIds: { string }
	): ProductionRegistryResult
		local authorities = Value.raw(authoritiesValue) or {}
		local problemSet: { [string]: boolean } = {}
		local expected: { [string]: boolean } = {}
		local providers: { [string]: { unknown } } = {}
		local abilityOwners: { [string]: { [string]: boolean } } = {}

		local function addProblem(problem: string)
			problemSet[problem] = true
		end

		if #expectedClassIds == 0 then
			addProblem("expected class ids must not be empty")
		end
		for _, classId in expectedClassIds do
			if type(classId) ~= "string" or classId == "" then
				addProblem("expected class id must be a nonempty string")
			elseif expected[classId] then
				addProblem(("expected class id %q is repeated"):format(classId))
			else
				expected[classId] = true
			end
		end

		for _, authority in authorities do
			local authorityFields = Value.raw(authority)
			local grantsByClass = if authorityFields ~= nil then Value.raw(authorityFields.grantsByClass) else nil
			if grantsByClass == nil then
				addProblem("authority must expose a grantsByClass table")
				continue
			end
			for classId, grants in grantsByClass do
				if type(classId) ~= "string" or classId == "" then
					addProblem("authority grantsByClass must use nonempty string class ids")
					continue
				end
				local bucket = providers[classId] or {}
				providers[classId] = bucket
				table.insert(bucket, grants)
				if not expected[classId] then
					addProblem(("unexpected class %q"):format(classId))
				end
			end
		end

		for classId, classProviders in providers do
			if #classProviders > 1 then
				addProblem(("class %q has %d providers"):format(classId, #classProviders))
			end
			for _, provided in classProviders do
				local grants = Value.raw(provided)
				if grants == nil then
					addProblem(("class %q grants must be an array table"):format(classId))
					continue
				end
				local entryCount = Read.count(grants)
				if entryCount ~= SLOT_COUNT then
					addProblem(
						("class %q must contain exactly %d grants; found %d"):format(classId, SLOT_COUNT, entryCount)
					)
				end
				for key in grants do
					if type(key) ~= "number" or key ~= math.floor(key) or key < 1 then
						addProblem(("class %q grants must use positive whole array indexes"):format(classId))
					end
				end
				local seenAbilityIds: { [string]: boolean } = {}
				for index = 1, SLOT_COUNT do
					local grant = Value.raw(grants[index])
					if grant == nil then
						addProblem(("class %q grant %d must be a table"):format(classId, index))
						continue
					end
					local abilityId = grant.abilityId
					if type(abilityId) ~= "string" or abilityId == "" then
						addProblem(("class %q grant %d abilityId must be a nonempty string"):format(classId, index))
					elseif seenAbilityIds[abilityId] then
						addProblem(("class %q repeats abilityId %q"):format(classId, abilityId))
					else
						seenAbilityIds[abilityId] = true
						abilityOwners[abilityId] = abilityOwners[abilityId] or {}
						abilityOwners[abilityId][classId] = true
					end
					local level = Shape.number(grant.level)
					if level == nil or not isWholeLevel(level) then
						addProblem(("class %q grant %d level must be a finite whole number"):format(classId, index))
					elseif level ~= index then
						addProblem(
							("class %q grant %d must unlock at level %d; found %d"):format(classId, index, index, level)
						)
					end
				end
			end
		end

		local expectedIds = sortedKeys(expected)
		for _, classId in expectedIds do
			if providers[classId] == nil then
				addProblem(("class %q is missing a provider"):format(classId))
			end
		end
		for abilityId, owners in abilityOwners do
			local ownerIds = sortedKeys(owners)
			if #ownerIds > 1 then
				addProblem(("abilityId %q collides across classes %s"):format(abilityId, table.concat(ownerIds, ",")))
			end
		end

		local problems = sortedKeys(problemSet)
		if #problems > 0 then
			return { ok = false, registry = nil, problems = problems }
		end

		local registry: ProductionRegistry = {}
		for _, classId in expectedIds do
			local source = assert(Value.raw(providers[classId][1]))
			local grants: { Grant } = {}
			for index = 1, SLOT_COUNT do
				local row = assert(Value.raw(source[index]))
				grants[index] = {
					abilityId = assert(Shape.string(row.abilityId)),
					level = assert(Shape.number(row.level)),
				}
			end
			registry[classId] = grants
		end
		return { ok = true, registry = registry, problems = {} }
	end

	return table.freeze({
		SLOT_COUNT = SLOT_COUNT,
		MAX_LEVEL = MAX_LEVEL,
		CLASS_KITS = CLASS_KITS,
		forClass = forClass,
		indexOf = indexOf,
		gateFor = gateFor,
		isGranted = isGranted,
		grantedIds = grantedIds,
		problemsFor = problemsFor,
		problemsForClassSchema = problemsForClassSchema,
		compileProductionRegistry = compileProductionRegistry,
	})
end
return table.freeze(System)
