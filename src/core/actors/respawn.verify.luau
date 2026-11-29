--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./respawn")
local Verify = require("@verify/src/core")

local Respawn = Module.rules({ delayTicks = 1800, graceSec = 8 })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("respawn timers", function()
		it("uses an authored delay and falls back to the configured default", function()
			expect(Respawn.delay(600)):toBe(600)
			expect(Respawn.delay(nil)):toBe(1800)
			expect(Respawn.delay(0)):toBe(1800)
			expect(Respawn.delay(math.huge)):toBe(1800)
			expect(Respawn.at(100, 600)):toBe(700)
		end)

		it("returns the spawn on its scheduled tick and never without a schedule", function()
			expect(Respawn.due(699, 700)):toBe(false)
			expect(Respawn.due(700, 700)):toBe(true)
			expect(Respawn.due(10000, nil)):toBe(false)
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
			expect(Respawn.hold(Respawn.grace("hero"), 0.05, false)):toBeNil()
			expect(Respawn.grace(nil)):toBeNil()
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
