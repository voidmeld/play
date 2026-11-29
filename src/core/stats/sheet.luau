--!strict

local Value = require("../../kernel/value")

export type Values = { [string]: number }
export type Equipment = { [string]: string }
export type Contribution = { slot: string, stats: { [unknown]: unknown }? }
export type Resolver = (itemId: string) -> unknown
export type Term = { stat: string?, input: string?, per: number?, scale: number? }
export type Formula = { base: number?, terms: { Term }, mean: boolean?, scale: number?, cap: number? }
export type Tier = { levels: number, soft: Values?, hard: Values?, overSoft: number }
export type Health = { base: number, perLevel: number, stat: string? }
export type Armor = { stat: string, constant: number }
export type ChanceInputs = { [string]: Values? }

export type Config = {
	keys: { string },
	slotAccepts: (slot: string, category: string) -> boolean,
	tier: Tier,
	health: Health,
	armor: Armor,
	values: { [string]: Formula }?,
	chances: { [string]: Formula }?,
	base: ((level: number, subject: unknown) -> Values)?,
	effects: ((level: number, subject: unknown) -> Values)?,
	chanceInputs: ((subject: unknown, effective: Values, resolve: Resolver) -> ChanceInputs)?,
}

export type Sheet = {
	level: number,
	base: Values,
	gear: Values,
	effects: Values,
	total: Values,
	effective: Values,
	maxHealth: number,
	mitigation: number,
	chances: Values,
}

export type Rules = {
	read keys: { string },
	read level: (raw: unknown) -> number,
	read tierOf: (level: number) -> number,
	read zero: () -> Values,
	read sum: (left: Values, right: Values) -> Values,
	read aggregate: (equipment: Equipment?, resolve: (itemId: string) -> Contribution?) -> Values,
	read fromDefinitions: (equipment: Equipment?, resolve: Resolver) -> Values,
	read effective: (total: Values, level: number) -> Values,
	read maxHealth: (level: number, amount: number) -> number,
	read mitigation: (armor: number) -> number,
	read mitigate: (damage: number, armor: number) -> number,
	read value: (name: string, effective: Values, inputs: Values?) -> number,
	read chances: (effective: Values, subject: unknown, resolve: Resolver) -> Values,
	read forSubject: (subject: unknown, resolve: Resolver) -> Sheet,
}

local finite = Value.finite
local raw = Value.raw

local function amountOf(value: unknown): number
	return if type(value) == "number" and finite(value) then value else 0
end

local function validateFormula(name: string, formula: Formula, known: { [string]: boolean })
	assert(type(formula) == "table" and type(formula.terms) == "table", `formula {name} must list terms`)
	assert(formula.base == nil or finite(formula.base), `formula {name} base must be finite`)
	assert(formula.scale == nil or finite(formula.scale), `formula {name} scale must be finite`)
	assert(formula.cap == nil or finite(formula.cap), `formula {name} cap must be finite`)
	assert(not formula.mean or #formula.terms > 0, `formula {name} mean needs at least one term`)
	for _, term in formula.terms do
		local stat, input = term.stat, term.input
		assert((stat == nil) ~= (input == nil), `formula {name} terms read exactly one stat or input`)
		assert(stat == nil or known[stat], `formula {name} reads an unknown stat`)
		assert(input == nil or (type(input) == "string" and input ~= ""), `formula {name} input must be a name`)
		local per = term.per
		assert(per == nil or (finite(per) and per > 0), `formula {name} per must be positive`)
		assert(term.scale == nil or finite(term.scale), `formula {name} term scale must be finite`)
	end
end

local function validateCaps(label: string, caps: Values?, known: { [string]: boolean })
	if caps == nil then
		return
	end
	for key, amount in caps do
		assert(known[key], `{label} cap names an unknown stat`)
		assert(finite(amount) and amount >= 0, `{label} cap must be finite and non-negative`)
	end
end

local System = {}

function System.rules(config: Config): Rules
	assert(type(config.keys) == "table" and #config.keys > 0, "keys must list at least one stat")
	local known: { [string]: boolean } = {}
	for _, key in config.keys do
		assert(type(key) == "string" and key ~= "" and not known[key], "keys must be unique names")
		known[key] = true
	end
	assert(type(config.slotAccepts) == "function", "slotAccepts must be a function")
	local tier = config.tier
	assert(finite(tier.levels) and tier.levels >= 1, "tier levels must be at least one")
	assert(finite(tier.overSoft) and tier.overSoft >= 0 and tier.overSoft <= 1, "tier overSoft must be within 0 and 1")
	validateCaps("soft", tier.soft, known)
	validateCaps("hard", tier.hard, known)
	local health = config.health
	assert(finite(health.base) and health.base >= 1, "health base must be at least one")
	assert(finite(health.perLevel), "health perLevel must be finite")
	assert(health.stat == nil or known[health.stat], "health stat must be a known stat")
	local armor = config.armor
	assert(known[armor.stat], "armor stat must be a known stat")
	assert(finite(armor.constant) and armor.constant > 0, "armor constant must be positive")
	local values: { [string]: Formula } = config.values or {}
	local chanceFormulas: { [string]: Formula } = config.chances or {}
	for name, formula in values do
		validateFormula(name, formula, known)
	end
	for name, formula in chanceFormulas do
		validateFormula(name, formula, known)
	end

	local keys = table.freeze(table.clone(config.keys))
	local soft: Values = tier.soft or {}
	local hard: Values = tier.hard or {}

	local function zero(): Values
		local out: Values = {}
		for _, key in keys do
			out[key] = 0
		end
		return out
	end

	local function admit(source: unknown): Values
		local row = raw(source)
		local out: Values = {}
		for _, key in keys do
			out[key] = if row ~= nil then amountOf(row[key]) else 0
		end
		return out
	end

	local function level(value: unknown): number
		if type(value) ~= "number" or not finite(value) then
			return 1
		end
		return math.max(1, math.floor(value))
	end

	local function tierOf(value: number): number
		return math.max(1, math.ceil(level(value) / tier.levels))
	end

	local function sum(left: Values, right: Values): Values
		local out: Values = {}
		for _, key in keys do
			out[key] = amountOf(left[key]) + amountOf(right[key])
		end
		return out
	end

	local function contributed(value: unknown): number?
		if value == nil then
			return 0
		end
		if type(value) ~= "number" or not finite(value) or value < 0 then
			return nil
		end
		return value
	end

	local function aggregate(equipment: Equipment?, resolve: (itemId: string) -> Contribution?): Values
		local totals = zero()
		if equipment == nil then
			return totals
		end
		local counts: { [string]: number } = {}
		for _, itemId in equipment do
			counts[itemId] = (counts[itemId] or 0) + 1
		end
		for slot, itemId in equipment do
			if type(slot) ~= "string" or type(itemId) ~= "string" or counts[itemId] ~= 1 then
				continue
			end
			local entry = resolve(itemId)
			if entry == nil or type(entry.slot) ~= "string" or not config.slotAccepts(slot, entry.slot) then
				continue
			end
			local stats = raw(entry.stats)
			if stats == nil then
				continue
			end
			for _, key in keys do
				local amount = contributed(stats[key])
				if amount == nil then
					continue
				end
				local nextTotal = totals[key] + amount
				if finite(nextTotal) then
					totals[key] = nextTotal
				end
			end
		end
		return totals
	end

	local function fromDefinitions(equipment: Equipment?, resolve: Resolver): Values
		return aggregate(equipment, function(itemId: string): Contribution?
			local definition = raw(resolve(itemId))
			if definition == nil then
				return nil
			end
			local slot = definition.slot
			if type(slot) ~= "string" then
				return nil
			end
			return { slot = slot, stats = raw(definition.stats) }
		end)
	end

	local function effective(total: Values, at: number): Values
		local scale = tierOf(at)
		local out: Values = {}
		for _, key in keys do
			local amount = amountOf(total[key])
			local softCap = soft[key]
			local hardCap = hard[key]
			if softCap ~= nil and amount > softCap * scale then
				amount = softCap * scale + (amount - softCap * scale) * tier.overSoft
			elseif hardCap ~= nil then
				amount = math.min(amount, hardCap * scale)
			end
			out[key] = amount
		end
		return out
	end

	local function maxHealth(at: number, amount: number): number
		local bonus = if finite(amount) and amount > 0 then math.floor(amount) else 0
		return math.max(1, health.base + (level(at) - 1) * health.perLevel + bonus)
	end

	local function mitigation(value: number): number
		if not finite(value) or value <= 0 then
			return 0
		end
		return value / (armor.constant + value)
	end

	local function mitigate(damage: number, value: number): number
		if not finite(damage) or damage <= 0 then
			return 0
		end
		local resolved = if finite(value) and value > 0 then value else 0
		return math.max(1, math.floor(damage * (armor.constant / (armor.constant + resolved)) + 0.5))
	end

	local function evaluate(formula: Formula, stats: Values, inputs: Values?): number
		local result = formula.base or 0
		for _, term in formula.terms do
			local stat, input = term.stat, term.input
			local source = if stat ~= nil
				then amountOf(stats[stat])
				elseif inputs ~= nil and input ~= nil then amountOf(inputs[input])
				else 0
			if term.per ~= nil then
				source = math.floor(source / term.per)
			end
			if term.scale ~= nil then
				source *= term.scale
			end
			result += source
		end
		if formula.mean then
			result /= #formula.terms
		end
		if formula.scale ~= nil then
			result *= formula.scale
		end
		if formula.cap ~= nil then
			result = math.min(formula.cap, result)
		end
		return result
	end

	local function value(name: string, stats: Values, inputs: Values?): number
		local formula = values[name]
		assert(formula ~= nil, `unknown value formula {name}`)
		return evaluate(formula, stats, inputs)
	end

	local function chances(stats: Values, subject: unknown, resolve: Resolver): Values
		local inputs: ChanceInputs? = if config.chanceInputs ~= nil
			then config.chanceInputs(subject, stats, resolve)
			else nil
		local out: Values = {}
		for name, formula in chanceFormulas do
			if inputs == nil then
				out[name] = evaluate(formula, stats, nil)
				continue
			end
			local supplied = inputs[name]
			out[name] = if supplied ~= nil then evaluate(formula, stats, supplied) else 0
		end
		return out
	end

	local function forSubject(subject: unknown, resolve: Resolver): Sheet
		local row = raw(subject)
		local at = level(if row ~= nil then row.level else nil)
		local worn = if row ~= nil then raw(row.equipment) else nil
		local equipment: Equipment? = nil
		if worn ~= nil then
			local normalized: Equipment = {}
			for slot, itemId in worn do
				if type(slot) == "string" and type(itemId) == "string" then
					normalized[slot] = itemId
				end
			end
			equipment = normalized
		end
		local base = if config.base ~= nil then admit(config.base(at, subject)) else zero()
		local gear = fromDefinitions(equipment, resolve)
		local effects = if config.effects ~= nil then admit(config.effects(at, subject)) else zero()
		local total = sum(sum(base, gear), effects)
		local current = effective(total, at)
		return {
			level = at,
			base = base,
			gear = gear,
			effects = effects,
			total = total,
			effective = current,
			maxHealth = maxHealth(at, if health.stat ~= nil then current[health.stat] else 0),
			mitigation = mitigation(total[armor.stat]),
			chances = chances(current, subject, resolve),
		}
	end

	return table.freeze({
		keys = keys,
		level = level,
		tierOf = tierOf,
		zero = zero,
		sum = sum,
		aggregate = aggregate,
		fromDefinitions = fromDefinitions,
		effective = effective,
		maxHealth = maxHealth,
		mitigation = mitigation,
		mitigate = mitigate,
		value = value,
		chances = chances,
		forSubject = forSubject,
	})
end

return table.freeze(System)
