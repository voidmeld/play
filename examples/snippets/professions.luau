--!strict

local Professions = require("@play/src/core/professions")

local order = {
	id = "supply",
	rewardId = "capability",
	repeatable = false,
	steps = { { id = "collect", tag = "gather", targetCount = 2 } },
}
local issued = { craft = "craft:1", equip = "equip:1", order = "order:1" }

local progression = Professions.progression.create({
	nodeIds = { copper_ore = true },
	milestones = { gather = { transactionId = "first:gather", eventKind = "gathered" } },
	orders = { supply = order },
	maxTokenLength = 12,
})
local saved = progression.default()
saved.gatherSlots.copper_ore = 2
saved.milestones.gather = progression.milestone("actor-a", "gather")
local restored = assert(progression.normalize(saved, "actor-a"))
local tokens = assert(progression.tokens(issued))
local accepted = assert(Professions.workOrders.step(restored.workOrder.state, order, { kind = "accept" }, 1))
assert(tokens.order == "order:1" and accepted.state.phase == "accepted")
local forged, reason = progression.normalize(saved, "actor-b")
assert(forged == nil and reason == "milestone_invalid")

assert(restored ~= saved and restored.gatherSlots.copper_ore == 2)
assert(restored.milestones.gather.characterId == "actor-a")
assert(restored.workOrder.capabilityRank == 0 and saved.workOrder.state.phase == "unaccepted")
assert(progression.tokens({ craft = "same", equip = "same", order = "order:1" }) == nil)

local gathered =
	assert(Professions.workOrders.step(accepted.state, order, { kind = "progress", stepTag = "gather", amount = 2 }, 2))
local completed = assert(Professions.workOrders.step(gathered.state, order, { kind = "complete" }, 3))
local claimed = assert(Professions.workOrders.step(completed.state, order, { kind = "claim", eventId = "reward:1" }, 4))
assert(claimed.replayed ~= true)
local replay = assert(Professions.workOrders.step(claimed.state, order, { kind = "claim", eventId = "reward:1" }, 5))
assert(replay.replayed == true)
saved.workOrder = { orderId = "supply", capabilityRank = 1, state = claimed.state }
local earned = assert(progression.normalize(saved, "actor-a"))
assert(earned.workOrder.capabilityRank == 1 and earned.workOrder.state.claimed)

local actionTokens = Professions.tokens.create({ names = { "craft", "deliver" }, maxLength = 12 })
assert(actionTokens.matches({ craft = "craft:1", deliver = "deliver:1" }, "craft", "craft:1"))
assert(not actionTokens.matches({ craft = "", deliver = "" }, "craft", ""))

local session = Professions.session.create({
	moveTolerance = 3,
	blocked = function(_kind: Professions.SessionKind, _sample: Professions.SessionSample): string?
		return nil
	end,
})
local function sampleAt(now: number, x: number): Professions.SessionSample
	return { now = now, x = x, z = 0, health = 50, alive = true, inCombat = false }
end
local started = assert(session.begin("gather", "copper_ore", 2, sampleAt(10, 0)))
local kept, verdict, interruption = session.advance(started, sampleAt(11, 40))
assert(verdict == "interrupt" and interruption == "moved" and kept.verdict == "interrupt")
assert(session.check(kept, sampleAt(12, 0)) == "interrupt")
assert(session.check(started, sampleAt(12, 0)) == "complete")
assert(select(2, session.check(started, sampleAt(math.nan, 0))) == "invalid_sample")
assert(select(2, session.begin("gather", "copper_ore", math.huge, sampleAt(10, 0))) == "invalid_sample")

local vein: Professions.TypesNodeKind = {
	id = "vein_a",
	profession = "primary",
	name = "Vein",
	itemId = "copper_ore",
	requiredSkill = 1,
	thresholds = { orange = 1, yellow = 3, green = 5, grey = 7 },
	minYield = 0,
	maxYield = 2,
	gatherSec = 2,
	respawnSec = 30,
	extras = {},
}
Professions.harvest.checkNode(vein)
local reversed = table.clone(vein)
reversed.minYield = 3
local checked, fault = pcall(Professions.harvest.checkNode, reversed)
assert(not checked and string.find(tostring(fault), "invalid maximum yield: vein_a", 1, true) ~= nil)
