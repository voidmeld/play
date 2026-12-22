--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./aggro")
local Verify = require("@verify/src/core")

local function config(): Module.Config
	return { curve = { perLevel = 0.05, minFraction = 0.25, maxFraction = 2.25 } }
end

local Aggro = Module.rules(config())

type Member = { id: string, pack: string?, x: number, z: number, alive: boolean }

local function view(member: Member): (string, string?, Module.Point, boolean)
	return member.id, member.pack, { x = member.x, z = member.z }, member.alive
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("level-scaled aggro radius", function()
		it("reaches further for stronger enemies and shrinks for weaker ones", function()
			expect(Aggro.radius(20, 10, 10)):toBe(20)
			expect(Aggro.radius(20, 15, 10)):toBe(25)
			expect(Aggro.radius(20, 5, 10)):toBe(15)
		end)

		it("clamps the curve so huge level gaps neither vanish nor cover the map", function()
			expect(Aggro.radius(20, 1, 60)):toBe(5)
			expect(Aggro.radius(20, 90, 1)):toBe(45)
		end)

		it("rounds a fractional level down and reads a nonsense level as the first level", function()
			expect(Aggro.radius(20, 10, 10.9)):toBe(20)
			expect(Aggro.radius(20, 1, math.nan)):toBe(20)
		end)

		it("keeps a passive spawn passive", function()
			expect(Aggro.radius(0, 50, 1)):toBe(0)
			expect(Aggro.radius(math.nan, 50, 1)):toBe(0)
			expect(Aggro.reach(0)):toBe(0)
			expect(Aggro.reach(-3)):toBe(0)
		end)

		it("bounds every scaled radius by the broad-phase reach", function()
			for _, base in { 1, 7.5, 20, 64 } do
				for ownLevel = 1, 60, 7 do
					for otherLevel = 1, 60, 11 do
						expect(Aggro.reach(base) >= Aggro.radius(base, ownLevel, otherLevel)):toBe(true)
					end
				end
			end
		end)
	end)

	describe("alert windows", function()
		it("aggroes at once when no alert window is authored", function()
			expect(Aggro.alertSec(nil)):toBe(0)
			expect(Aggro.alertSec(-1)):toBe(0)
			expect(Aggro.alertSec(math.huge)):toBe(0)
			expect(Aggro.alert("hero", nil)):toBeNil()
		end)

		it("counts an authored alert down and fires exactly once when it expires", function()
			local alert = Aggro.alert("hero", 2)
			expect(alert):toEqual({ actorId = "hero", remainingSec = 2, totalSec = 2 })
			local waiting, fired = Aggro.advance(assert(alert), 1.5)
			expect(fired):toBe(false)
			expect(waiting):toEqual({ actorId = "hero", remainingSec = 0.5, totalSec = 2 })
			local done, firedNow = Aggro.advance(assert(waiting), 0.5)
			expect(done):toBeNil()
			expect(firedNow):toBe(true)
		end)
	end)

	describe("pack support", function()
		local members: { [string]: Member } = {
			a = { id = "a", pack = "wolves", x = 0, z = 0, alive = true },
			b = { id = "b", pack = "wolves", x = 30, z = 0, alive = true },
			c = { id = "c", pack = "wolves", x = 5, z = 0, alive = false },
			d = { id = "d", pack = "wolves", x = 6, z = 0, alive = true },
			e = { id = "e", pack = "bears", x = 1, z = 0, alive = true },
			f = { id = "f", x = 1, z = 0, alive = true },
		}

		it("finds an available packmate in range in a stable order", function()
			expect(Aggro.peer(members.a, members, 8, view)):toBe(members.d)
			expect(Aggro.peer(members.a, members, 40, view)):toBe(members.b)
		end)

		it("ignores itself, unavailable members, other packs and loners", function()
			expect(Aggro.peer(members.a, members, 4, view)):toBeNil()
			expect(Aggro.peer(members.e, members, 40, view)):toBeNil()
			expect(Aggro.peer(members.f, members, 40, view)):toBeNil()
		end)
	end)

	describe("configuration", function()
		it("refuses a malformed level curve at construction", function()
			local function broken(curve: Module.Curve): boolean
				local settings: Module.Config = { curve = curve }
				return (pcall(Module.rules, settings))
			end
			expect(broken({ perLevel = -1, minFraction = 0.25, maxFraction = 2 })):toBe(false)
			expect(broken({ perLevel = 0.05, minFraction = math.nan, maxFraction = 2 })):toBe(false)
			expect(broken({ perLevel = 0.05, minFraction = 2, maxFraction = 1 })):toBe(false)
			expect(broken({ perLevel = 0, minFraction = 1, maxFraction = 1 })):toBe(true)
		end)
	end)

	it("returns a frozen aggro rule set", function()
		expect(table.isfrozen(Aggro)):toBe(true)
	end)
end
