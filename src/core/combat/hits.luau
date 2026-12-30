--!strict
--!native

local Value = require("../../kernel/value")

export type Stream = "miss" | "crit" | "skill" | "avoid" | "block" | "flat"
export type Roll = (stream: Stream, key: string) -> number
export type Miss = { base: number, perLevelAbove: number, perSkillBelowCap: number, max: number }
export type Skill = { perLevel: number, upFloor: number, favoredGap: number }
export type Crit = { chance: number, multipliers: { [string]: number } }
export type Config = {
	miss: Miss,
	skill: Skill,
	crit: Crit,
	blockFraction: number,
	flatMiss: number,
	roll: Roll?,
}
export type StrikeKeys = { miss: string?, crit: string? }
export type Strike = {
	damage: number,
	kind: string,
	miss: number?,
	crit: boolean?,
	critBonus: number?,
	keys: StrikeKeys,
}
export type StrikeOutcome = "miss" | "crit" | "hit"
export type StrikeResult = { outcome: StrikeOutcome, damage: number }
export type DefendKeys = { avoid: string, block: string }
export type Defend = { damage: number, dodge: number?, parry: number?, block: number?, keys: DefendKeys }
export type DefendOutcome = "dodge" | "parry" | "block"
export type DefendResult = { damage: number, outcome: DefendOutcome? }

export type Rules = {
	read roll: Roll,
	read skillCap: (level: number?) -> number,
	read skill: (stored: unknown, level: number?, favored: boolean) -> number,
	read missChance: (
		attackerLevel: number,
		defenderLevel: number,
		skill: number,
		cap: number,
		hitBonus: number?
	) -> number,
	read skillUpChance: (skill: number, cap: number) -> number,
	read train: (skill: number, cap: number, key: string) -> number?,
	read critMultiplier: (kind: string) -> number,
	read strike: (input: Strike) -> StrikeResult,
	read defend: (input: Defend) -> DefendResult,
	read flatMiss: (key: string) -> boolean,
}

local finite = Value.finite

local WORD = 4294967296
local HALF = 65536

local function multiply(left: number, right: number): number
	local low = left % HALF
	local high = (left - low) / HALF
	return (low * right + (high * right % HALF) * HALF) % WORD
end

local System = {}

function System.hash(key: string): number
	local hash = 7
	for index = 1, #key do
		hash = (hash * 131 + string.byte(key, index)) % 4294967296
	end
	local mixed = math.sin(hash * 12.9898) * 43758.5453
	return mixed - math.floor(mixed)
end

function System.exactHash(key: string): number
	local hash = 2166136261
	for index = 1, #key do
		hash = bit32.bxor(hash, string.byte(key, index))
		hash = (hash % 256 * 16777216 + hash * 403) % WORD
	end
	hash = multiply(bit32.bxor(hash, bit32.rshift(hash, 16)), 2246822507)
	hash = multiply(bit32.bxor(hash, bit32.rshift(hash, 13)), 3266489909)
	return bit32.bxor(hash, bit32.rshift(hash, 16)) / WORD
end

function System.exactRoll(stream: Stream, key: string): number
	return System.exactHash(stream .. ":" .. key)
end

local function defaultRoll(stream: Stream, key: string): number
	return System.hash(stream .. ":" .. key)
end

local function chance(value: unknown): boolean
	return type(value) == "number" and finite(value) and value >= 0 and value <= 1
end

local function amount(value: number?): number
	return if value ~= nil and finite(value) and value > 0 then value else 0
end

function System.rules(config: Config): Rules
	local miss, skillConfig, critConfig = config.miss, config.skill, config.crit
	assert(chance(miss.base), "miss.base must be a chance")
	assert(finite(miss.perLevelAbove) and miss.perLevelAbove >= 0, "miss.perLevelAbove must be non-negative")
	assert(finite(miss.perSkillBelowCap) and miss.perSkillBelowCap >= 0, "miss.perSkillBelowCap must be non-negative")
	assert(chance(miss.max) and miss.max >= miss.base, "miss.max must be a chance at least miss.base")
	assert(Value.whole(skillConfig.perLevel, 1, 1e6) ~= nil, "skill.perLevel must be a positive whole number")
	assert(chance(skillConfig.upFloor), "skill.upFloor must be a chance")
	assert(Value.whole(skillConfig.favoredGap, 0, 1e6) ~= nil, "skill.favoredGap must be a whole number")
	assert(chance(critConfig.chance), "crit.chance must be a chance")
	local multipliers: { [string]: number } = {}
	for kind, multiplier in critConfig.multipliers do
		assert(finite(multiplier) and multiplier >= 1, "crit multipliers must be at least 1")
		multipliers[kind] = multiplier
	end
	assert(next(multipliers) ~= nil, "crit.multipliers must name at least one kind")
	table.freeze(multipliers)
	assert(chance(config.blockFraction), "blockFraction must be a fraction")
	assert(chance(config.flatMiss), "flatMiss must be a chance")
	local roll: Roll = config.roll or defaultRoll
	local blockFraction, flatChance = config.blockFraction, config.flatMiss

	local function skillCap(level: number?): number
		local resolved = if level ~= nil and finite(level) then math.floor(level) else 1
		return skillConfig.perLevel * math.max(1, resolved)
	end

	local function skill(stored: unknown, level: number?, favored: boolean): number
		local cap = skillCap(level)
		local floor = if favored then math.max(1, cap - skillConfig.favoredGap) else 1
		local value = if type(stored) == "number" and stored == stored then math.floor(stored) else 1
		return math.clamp(math.max(value, floor), 1, cap)
	end

	local function missChance(
		attackerLevel: number,
		defenderLevel: number,
		current: number,
		cap: number,
		hitBonus: number?
	): number
		local above = math.max(0, defenderLevel - math.floor(attackerLevel))
		local value = miss.base + above * miss.perLevelAbove + math.max(0, cap - current) * miss.perSkillBelowCap
		return math.max(0, math.clamp(value, 0, miss.max) - amount(hitBonus))
	end

	local function skillUpChance(current: number, cap: number): number
		return if current >= cap then 0 else math.max(skillConfig.upFloor, (cap - current) / cap)
	end

	local function train(current: number, cap: number, key: string): number?
		local gain = roll("skill", key)
		return if current < cap and gain < skillUpChance(current, cap) then current + 1 else nil
	end

	local function critMultiplier(kind: string): number
		local multiplier = multipliers[kind]
		assert(multiplier ~= nil, "unknown crit kind")
		return multiplier
	end

	local function strike(input: Strike): StrikeResult
		local missKey = input.keys.miss
		if input.miss ~= nil and missKey ~= nil and roll("miss", missKey) < input.miss then
			return { outcome = "miss", damage = 0 }
		end
		local critKey = input.keys.crit
		if
			input.crit ~= false
			and critKey ~= nil
			and roll("crit", critKey) < critConfig.chance + amount(input.critBonus)
		then
			return { outcome = "crit", damage = math.floor(input.damage * critMultiplier(input.kind) + 0.5) }
		end
		return { outcome = "hit", damage = input.damage }
	end

	local function defend(input: Defend): DefendResult
		local dodge = amount(input.dodge)
		local avoid = roll("avoid", input.keys.avoid)
		if avoid < dodge + amount(input.parry) then
			return { damage = 0, outcome = if avoid < dodge then "dodge" else "parry" }
		end
		if roll("block", input.keys.block) < amount(input.block) then
			return { damage = input.damage * blockFraction, outcome = "block" }
		end
		return { damage = input.damage }
	end

	local function flatMiss(key: string): boolean
		return roll("flat", key) < flatChance
	end

	return table.freeze({
		roll = roll,
		skillCap = skillCap,
		skill = skill,
		missChance = missChance,
		skillUpChance = skillUpChance,
		train = train,
		critMultiplier = critMultiplier,
		strike = strike,
		defend = defend,
		flatMiss = flatMiss,
	})
end

return table.freeze(System)
