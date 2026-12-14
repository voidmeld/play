--!strict

local Bindings = require("../../src/roblox/input-bindings")
local Engagement = require("../../src/core/actors/engagement")
local Group = require("../../src/core/actors/group")
local Payload = require("../../src/core/net/payload")
local RateLimit = require("../../src/core/net/rate-limit")
local Route = require("../../src/core/actors/route")

local intake = Payload.create({
	bounds = { maxArguments = 2, maxEntries = 8, maxDepth = 2, maxString = 24, maxKey = 12 },
})
local admitted = intake.decode("move", { unit = 7, x = 40, z = 12 })
assert(admitted.ok)
local flooded = intake.decode("move", { unit = 7, note = string.rep("x", 200) })
assert(not flooded.ok and flooded.reason == "string_exceeded")

local budget: RateLimit.Config = { capacity = 20, refillPerSec = 10 }
local senders: RateLimit.KeyedState = {}
local accepted = 0
for _ = 1, 60 do
	local ok, state = RateLimit.consume(senders, "player-1", budget, 0)
	senders = state
	accepted += if ok then 1 else 0
end
assert(accepted == 20)
local later, state = RateLimit.consume(senders, "player-1", budget, 1)
senders = state
assert(later)

local grid: { Bindings.Action<string> } = {
	{
		id = "train-worker",
		context = "town-center",
		keyboard = { "Q" },
		gamepad = "ButtonX",
		touch = "button",
		affordance = "Worker",
	},
	{
		id = "advance",
		context = "town-center",
		keyboard = { "W" },
		gamepad = "ButtonY",
		touch = "button",
		affordance = "Advance",
	},
	{
		id = "stance",
		context = "soldier",
		keyboard = { "A" },
		gamepad = "ButtonX",
		chord = "ButtonL1",
		touch = "button",
		affordance = "Stance",
	},
}
local bindings = Bindings.create(grid, { ButtonX = "X", ButtonY = "Y", ButtonL1 = "LB" }, "ButtonL1")
assert(#bindings.forContext("town-center") == 2 and #bindings.forContext("soldier") == 1)
assert(bindings.keyboardLabel("train-worker") == "Q" and bindings.gamepadLabel("stance") == "LB+X")

local march: { Route.Point } = { { x = 0, z = 0 }, { x = 40, z = 0 }, { x = 40, z = 30 } }
local travelled, anchor, heading = Group.advance(march, 0, 8, 6)
assert(travelled == 48 and anchor.x == 40 and anchor.z == 8)
local formation: { Route.Point } = {}
for row = 0, 1 do
	for column = -1, 1 do
		table.insert(formation, Group.slot(anchor, heading, -row * 2, column * 2))
	end
end
assert(#formation == 6 and formation[2].x == 40 and formation[2].z == 8)

local function line(side: string, count: number, x: number): { Engagement.Fighter }
	local fighters: { Engagement.Fighter } = {}
	for index = 1, count do
		table.insert(fighters, { id = `{side}-{index}`, pos = { x = x, z = index * 3 } })
	end
	return fighters
end
local blue, red = line("blue", 6, 0), line("red", 4, 8)
local picks = Engagement.assignTargets(blue, red, 30)
local load: { [string]: number } = {}
for _, attacker in blue do
	local target = picks[attacker.id]
	assert(target ~= nil and string.sub(target, 1, 3) == "red")
	load[target] = (load[target] or 0) + 1
end
for _, count in load do
	assert(count <= 2)
end

type Squad = { side: string, at: Route.Point, strength: number }
local squads: { Squad } = {
	{ side = "blue", at = formation[2], strength = #blue },
	{ side = "red", at = { x = 41, z = 9 }, strength = #red },
}
local clashes = Engagement.step(squads, {
	side = function(squad: Squad)
		return squad.side
	end,
	eligible = function(left: Squad, right: Squad)
		return Route.distance(left.at, right.at) <= 3
	end,
	resolve = function(left: Squad, right: Squad)
		left.strength -= 1
		right.strength -= 1
	end,
})
assert(clashes == 1 and squads[1].strength == 5 and squads[2].strength == 3)
print("RTS: bounded orders, per-player rate limit, grid hotkeys, formation march and target assignment passed")
