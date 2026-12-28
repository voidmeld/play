--!strict

local Combat = require("@play/src/core/combat")
local Contact = require("@play/src/core/combat/contact")
local Result = require("@play/src/kernel/result")
local Value = require("@play/src/kernel/value")

type Payload = { read impact: number }
local function copyPayload(raw: unknown): (Payload?, string?)
	local fields = Value.record(raw, { impact = true }, true)
	local impact = if fields == nil then nil else Value.whole(fields.impact, 0, 1000)
	if impact == nil then
		return nil, "impact_invalid"
	end
	return { impact = impact }, nil
end
local attacker: Contact.Identity = { id = "actor-a", characterId = "body-a", epoch = 1 }
local defender: Contact.Identity = { id = "actor-b", characterId = "body-b", epoch = 1 }
local plan = {
	source = attacker,
	target = defender,
	equipmentToken = "held-a",
	sequence = 1,
	startedTick = 10,
	anticipationSec = 0.25,
	contactSec = 0.1,
	recoverySec = 0.2,
	rangeStuds = 4,
	payload = { impact = 20 },
}
local source = { identity = attacker, alive = true, blocked = false, equipmentToken = "held-a" }
local function observed(distance: number)
	return {
		source = source,
		target = { identity = defender, alive = true },
		distanceStuds = distance,
		spatial = { clear = true, distanceStuds = distance },
		spatialExempt = false,
		allowed = true,
	}
end
local rolls: { [string]: number } = { ["crit:swing-1"] = 0.01 }
local tuning: Combat.HitsConfig = {
	miss = { base = 0.05, perLevelAbove = 0.01, perSkillBelowCap = 0.001, max = 0.6 },
	skill = { perLevel = 5, upFloor = 0.05, favoredGap = 5 },
	crit = { chance = 0.05, multipliers = { physical = 2 } },
	blockFraction = 0.5,
	flatMiss = 0.1,
	roll = function(stream: Combat.HitsStream, key: string): number
		return rolls[stream .. ":" .. key] or 0.99
	end,
}

local contact = Combat.contact.configure<<Payload>>({ copyPayload = copyPayload, epsilon = 1e-6, idLimit = 64 })
local hits = Combat.hits.rules(tuning)
local swing = Result.unwrap(contact.admit(plan))
local windup = contact.advance(swing, { tick = 11, dt = 0.25, source = source })
assert(windup.status == "contact" and windup.next ~= nil and windup.next.reserved)
local landed = contact.resolve(windup.next, observed(3))
assert(landed.status == "contact" and landed.next ~= nil and landed.next.contacted)
local miss = hits.missChance(10, 12, 48, hits.skillCap(10))
local struck = hits.strike({
	damage = swing.plan.payload.impact,
	kind = "physical",
	miss = miss,
	keys = { miss = "swing-1", crit = "swing-1" },
})
assert(struck.outcome == "crit" and struck.damage == 40)
local taken = hits.defend({ damage = struck.damage, block = 1, keys = { avoid = "swing-1", block = "swing-1" } })
assert(taken.outcome == "block" and taken.damage == 20)

assert(math.abs(miss - 0.072) < 1e-9 and plan.payload.impact == 20 and table.isfrozen(swing.plan))
assert(contact.resolve(landed.next, observed(3)).reason == "contact_not_reserved")
local recovering: Contact.Transition<Payload> = contact.advance(landed.next, { tick = 12, dt = 0.1, source = source })
local status: Contact.Status = recovering.status
assert(status == "waiting")
assert(contact.advance(recovering.next, { tick = 13, dt = 0.2, source = source }).status == "complete")
local far = contact.resolve(windup.next, observed(5))
assert(far.status == "missed" and far.reason == "spatial_or_policy_refused")
local disarmed = { identity = attacker, alive = true, blocked = false, equipmentToken = "held-b" }
local dropped = contact.advance(swing, { tick = 11, dt = 0.25, source = disarmed })
assert(dropped.status == "cancelled" and dropped.reason == "source_invalidated")
assert(Result.reason(contact.admit({ source = attacker })) == "plan_invalid")
local function reach(state: Contact.State<Payload>): number
	local planned: Contact.Plan<Payload> = state.plan
	return planned.rangeStuds
end
assert(reach(swing) == 4)
local terse: Contact.Config<Payload> = { copyPayload = copyPayload, epsilon = 1e-6, idLimit = 4 }
local strict: Contact.API<Payload> = Combat.contact.configure<<Payload>>(terse)
assert(Result.reason(strict.admit(plan)) == "plan_invalid")
rolls["miss:swing-2"] = 0.01
local whiff =
	hits.strike({ damage = 20, kind = "physical", miss = miss, keys = { miss = "swing-2", crit = "swing-2" } })
assert(whiff.outcome == "miss" and whiff.damage == 0)
rolls["avoid:swing-3"] = 0.15
local parried = hits.defend({ damage = 20, dodge = 0.1, parry = 0.1, keys = { avoid = "swing-3", block = "swing-3" } })
assert(parried.outcome == "parry" and parried.damage == 0)
assert(hits.skill(1, 10, true) == 45 and hits.skill(999, 10, false) == 50)
rolls["skill:train-1"] = 0.01
assert(hits.train(48, 50, "train-1") == 49 and hits.train(50, 50, "train-1") == nil)
assert(not hits.flatMiss("swing-1"))
local keyed = table.clone(tuning)
keyed.roll = nil
assert(Combat.hits.rules(keyed).roll("crit", "swing-1") == Combat.hits.hash("crit:swing-1"))
local exact = table.clone(tuning)
exact.roll = Combat.hits.exactRoll
assert(Combat.hits.rules(exact).roll("crit", "swing-1") == Combat.hits.exactHash("crit:swing-1"))
assert(Combat.hits.rules(exact).roll("crit", "swing-1") ~= Combat.hits.rules(keyed).roll("crit", "swing-1"))

local targeting = Combat.targeting.rules({
	rangeStuds = 60,
	closeStuds = 10,
	coneHalfAngleDeg = 60,
	aimWeight = 0.6,
	idleResetSec = 3,
	graceSec = 1.5,
	releaseStuds = 80,
	releaseSec = 6,
	tapIdleShare = 0.15,
	tapFriendlyShare = 0.35,
})
local function seen(id: string, faction: string, offsetZ: number): Combat.TargetingSubject
	return {
		id = id,
		faction = faction,
		alive = true,
		ready = true,
		sheltered = false,
		sightClear = true,
		attacking = false,
		offsetX = 0,
		offsetZ = offsetZ,
	}
end
local seeker: Combat.TargetingSource = { id = "actor-a", faction = "red", facingX = 0, facingZ = 1 }
local near, distant, ally = seen("actor-b", "blue", 12), seen("actor-c", "blue", 30), seen("actor-d", "red", 5)

local enemies = targeting.candidates(seeker, { distant, ally, near })
local firstPick = assert(targeting.press(nil, enemies, nil, 0))
local nextPick = assert(targeting.press(firstPick.cycle, enemies, firstPick.id, 1))
assert(firstPick.id == "actor-b" and nextPick.id == "actor-c")
assert(targeting.admit(seeker, distant, 20) == "target_out_of_range")
assert(targeting.admit(seeker, ally, 20) == "target_friendly")
local keptTarget, lapse = targeting.keep({}, { alive = true, valid = false, distance = 12 }, 10)
assert(keptTarget and not targeting.keep(lapse, { alive = true, valid = false, distance = 12 }, 11.5))
