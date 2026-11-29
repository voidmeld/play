--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./leash")
local Verify = require("@verify/src/core")

local function config(): Module.Config
	return { pursuitTimeoutSec = 10, strayMultiplier = 2, unreachableSec = 4, evadeSpeedMultiplier = 1.5 }
end

local Leash = Module.rules(config())

local function watch(change: ((Module.Watch) -> ())?): Module.Watch
	local row: Module.Watch = {
		origin = { x = 0, z = 0 },
		radius = 40,
		position = { x = 5, z = 0 },
		aggroRadius = 10,
		target = { x = 8, z = 0 },
		unreachable = false,
		fleeing = false,
	}
	if change ~= nil then
		change(row)
	end
	return row
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("leash radius", function()
		it("treats a missing, zero or nonsense authored radius as an unleashed spawn", function()
			expect(Leash.radius(nil)):toBeNil()
			expect(Leash.radius(0)):toBeNil()
			expect(Leash.radius(-3)):toBeNil()
			expect(Leash.radius(math.nan)):toBeNil()
			expect(Leash.radius("far")):toBeNil()
			expect(Leash.radius(25)):toBe(25)
		end)

		it("keeps a point on the rim inside so a target at the edge is not dropped", function()
			expect(Leash.inside({ x = 0, z = 0 }, 10, { x = 10, z = 0 })):toBe(true)
			expect(Leash.inside({ x = 0, z = 0 }, 10, { x = 10.01, z = 0 })):toBe(false)
			expect(Leash.inside(nil, 10, { x = 999, z = 0 })):toBe(true)
			expect(Leash.inside({ x = 0, z = 0 }, nil, { x = 999, z = 0 })):toBe(true)
		end)
	end)

	describe("pursuit", function()
		it("holds a chase that stays near where the enemy engaged", function()
			local state = Leash.engage({ x = 8, z = 0 })
			local verdict: Module.Verdict = "hold"
			for _ = 1, 30 do
				state, verdict = Leash.pursue(state, watch(), 1)
			end
			expect(verdict):toBe("hold")
			expect(state.idleSec):toBe(30)
		end)

		it("breaks off when the enemy is dragged past its leash", function()
			local _, verdict = Leash.pursue(
				Leash.engage(nil),
				watch(function(w)
					w.position = { x = 41, z = 0 }
				end),
				0.05
			)
			expect(verdict):toBe("leash")
		end)

		it("breaks off once a target has been unreachable for the configured window", function()
			local state = Leash.engage({ x = 8, z = 0 })
			local verdict: Module.Verdict = "hold"
			for _ = 1, 3 do
				state, verdict = Leash.pursue(
					state,
					watch(function(w)
						w.unreachable = true
					end),
					1
				)
			end
			expect(verdict):toBe("hold")
			expect(state.unreachableSec):toBe(3)
			state, verdict = Leash.pursue(
				state,
				watch(function(w)
					w.unreachable = true
				end),
				1
			)
			expect(verdict):toBe("unreachable")
		end)

		it("forgets unreachable time as soon as the target is reachable again", function()
			local state = Leash.pursue(
				Leash.engage(nil),
				watch(function(w)
					w.unreachable = true
				end),
				3
			)
			state = Leash.pursue(state, watch(), 1)
			expect(state.unreachableSec):toBeNil()
		end)

		it("times out a target that kites far from the engage point without fresh pressure", function()
			local far = watch(function(w)
				w.target = { x = 30, z = 0 }
			end)
			local state, verdict = Leash.pursue(Leash.engage({ x = 8, z = 0 }), far, 9)
			expect(verdict):toBe("hold")
			state, verdict = Leash.pursue(state, far, 1)
			expect(verdict):toBe("timeout")
			local refreshed = Leash.pursue(Leash.engage({ x = 30, z = 0 }), far, 10)
			expect(refreshed.idleSec):toBe(10)
			local _, kept = Leash.pursue(Leash.engage({ x = 30, z = 0 }), far, 10)
			expect(kept):toBe("hold")
		end)

		it("pauses the pursuit clock while the enemy flees", function()
			local state, verdict = Leash.pursue(
				Leash.engage({ x = 8, z = 0 }),
				watch(function(w)
					w.fleeing = true
				end),
				20
			)
			expect(verdict):toBe("hold")
			expect(state.idleSec):toBe(0)
		end)
	end)

	describe("evade", function()
		it("walks the enemy home faster than it moves and reports arrival", function()
			local point, arrived = Leash.evade({ x = 10, z = 0 }, { x = 0, z = 0 }, 4, 1)
			expect(point):toEqual({ x = 4, z = 0 })
			expect(arrived):toBe(false)
			point, arrived = Leash.evade(point, { x = 0, z = 0 }, 4, 1)
			expect(point):toEqual({ x = 0, z = 0 })
			expect(arrived):toBe(true)
		end)

		it("arrives at once when already home and stays put without speed", function()
			local _, home = Leash.evade({ x = 0, z = 0 }, { x = 0, z = 0 }, 0, 1)
			expect(home):toBe(true)
			local point, arrived = Leash.evade({ x = 3, z = 0 }, { x = 0, z = 0 }, 0, 1)
			expect(point):toEqual({ x = 3, z = 0 })
			expect(arrived):toBe(false)
		end)
	end)

	describe("configuration", function()
		it("refuses malformed timings at construction", function()
			local function broken(change: (Module.Config) -> ()): boolean
				local settings = config()
				change(settings)
				return (pcall(Module.rules, settings))
			end
			expect(broken(function(s)
				s.pursuitTimeoutSec = 0
			end)):toBe(false)
			expect(broken(function(s)
				s.strayMultiplier = math.nan
			end)):toBe(false)
			expect(broken(function(s)
				s.unreachableSec = -1
			end)):toBe(false)
			expect(broken(function(s)
				s.evadeSpeedMultiplier = 0
			end)):toBe(false)
			expect(broken(function(s)
				s.epsilon = -1
			end)):toBe(false)
			expect(broken(function() end)):toBe(true)
		end)
	end)
end
