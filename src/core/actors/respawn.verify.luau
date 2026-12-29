--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./respawn")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local Respawn = Module.rules({ delayTicks = 1800, graceSec = 8 })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("respawn timers", function()
		it("uses an authored delay and falls back to the configured default", function()
			Spec.is(Respawn.delay(600), 600, Respawn.delay(nil), 1800, Respawn.delay(0), 1800)
			Spec.is(Respawn.delay(math.huge), 1800, Respawn.at(100, 600), 700)
		end)

		it("returns the spawn on its scheduled tick and never without a schedule", function()
			Spec.is(Respawn.due(699, 700), false, Respawn.due(700, 700), true, Respawn.due(10000, nil), false)
		end)
	end)

	describe("returning-player grace", function()
		it("spares the last killer for the grace window so a camped spawn does not ambush them", function()
			local grace = Respawn.grace("hero")
			expect(grace):toEqual({ actorId = "hero", remainingSec = 8 })
			grace = Respawn.hold(grace, 3, true)
			expect(grace):toEqual({ actorId = "hero", remainingSec = 5 })
			expect(Respawn.hold(grace, 5, true)):toBeNil()
		end)

		it("ends grace as soon as the game says it no longer holds", function()
			Spec.is(Respawn.hold(Respawn.grace("hero"), 0.05, false), nil, Respawn.grace(nil), nil)
			expect(Respawn.grace("")):toBeNil()
			expect(Module.rules({ delayTicks = 10, graceSec = 0 }).grace("hero")):toBeNil()
		end)

		it("refuses malformed timers at construction", function()
			local function accepts(settings: Module.Config): boolean
				return (pcall(Module.rules, settings))
			end
			expect(accepts({ delayTicks = 0, graceSec = 8 })):toBe(false)
			expect(accepts({ delayTicks = 10, graceSec = -1 })):toBe(false)
			expect(accepts({ delayTicks = 10, graceSec = 8, epsilon = math.nan })):toBe(false)
			expect(accepts({ delayTicks = 10, graceSec = 8 })):toBe(true)
		end)
	end)
end
