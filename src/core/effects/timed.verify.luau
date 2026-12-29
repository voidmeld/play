--!strict

local Bdd = require("@verify/src/bdd")
local Engine = require("../../../tools/fixtures/engine")
local Spec = require("../../../tools/fixtures/spec")
local Timed = require("./timed")
local Verify = require("@verify/src/core")

local function lock<T>(value: T & {}): T
	table.freeze(value)
	return value
end

type SceneHost = {
	clock: () -> number,
	apply: (string, Timed.Application) -> (),
	advance: (number) -> (),
	snapshot: () -> { [string]: Timed.Entry },
}

local function newScene(epsilon: number): SceneHost
	local clock = Engine.clock()
	local effects: { [string]: Timed.Entry } = {}
	local function apply(id: string, application: Timed.Application)
		local updated = table.clone(effects)
		updated[id] = Timed.application(effects[id], application)
		effects = updated
	end
	local function advance(dt: number)
		clock.advance(dt)
		local updated: { [string]: Timed.Entry } = {}
		for id, effect in effects do
			local nextEffect = Timed.advance(effect, dt)
			if not Timed.expired(nextEffect, epsilon) then
				updated[id] = nextEffect
			end
		end
		effects = updated
	end
	return {
		clock = clock.clock,
		apply = apply,
		advance = advance,
		snapshot = function(): { [string]: Timed.Entry }
			return effects
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("timed", function()
		it("applications increment to the authored cap and reset duration and tick phase", function()
			local scene = newScene(1e-6)
			local application: Timed.Application = { durationSec = 10, stackLimit = 3, tickInSec = 2 }
			scene.apply("effect", application)
			local original = scene.snapshot()
			expect(original.effect.stacks):toBe(1)
			scene.advance(1)
			Spec.is(scene.snapshot().effect.remainingSec, 9, scene.snapshot().effect.tickInSec, 1)
			for _ = 1, 4 do
				scene.apply("effect", application)
			end
			expect(scene.snapshot().effect):toEqual({ remainingSec = 10, totalSec = 10, stacks = 3, tickInSec = 2 })
			Spec.is(original.effect.stacks, 1, original.effect.remainingSec, 10)
		end)
		it("unlimited replacement uses supplied stacks and clears the old optional fields", function()
			local prior: Timed.Entry = { remainingSec = 3, totalSec = 5, stacks = 7, tickInSec = 1 }
			local replaced = Timed.application(prior, { durationSec = 8, stacks = 2 })
			expect(replaced):toEqual({ remainingSec = 8, totalSec = 8, stacks = 2 })
			Spec.is(prior.stacks, 7, Timed.application(prior, { durationSec = 8 }).stacks, nil)
			expect(Timed.application({ remainingSec = 1, totalSec = 1 }, { durationSec = 8, stackLimit = 3 }).stacks):toBe(
				1
			)
		end)
		it("independent effects expire at the configured inclusive boundary", function()
			local scene = newScene(0.125)
			scene.apply("short", { durationSec = 1 })
			scene.apply("long", { durationSec = 2, tickInSec = 0.25 })
			local original = scene.snapshot()
			scene.advance(0.875)
			Spec.is(scene.snapshot().short, nil, scene.snapshot().long.remainingSec, 1.125)
			Spec.is(scene.snapshot().long.tickInSec, 0, scene.clock(), 0.875)
			scene.advance(2)
			Spec.is(next(scene.snapshot()), nil, original.short.remainingSec, 1)
			expect(original.long.tickInSec):toBe(0.25)
		end)
		it("advancing a timer saturates zero and retains absent periodic ticks", function()
			local input: Timed.Entry = { remainingSec = 1, totalSec = 5, stacks = 2 }
			local advanced = Timed.advance(input, 2)
			expect(advanced):toEqual({ remainingSec = 0, totalSec = 5, stacks = 2 })
			Spec.is(input.remainingSec, 1, Timed.expired(advanced, 0), true)
			local remaining, tick = Timed.advanceTimes(4, 0, 0)
			Spec.is(remaining, 4, tick, 0)
		end)
		it("a tick that comes due is counted once and its timer is rearmed with the overshoot carried", function()
			local source: Timed.Entry = { remainingSec = 6, totalSec = 6, stacks = 2, tickInSec = 2 }
			local input = lock(source)
			expect(table.isfrozen(input)):toBe(true)
			local early, none = Timed.advanceTicks(input, 1.5, 2)
			expect(none):toBe(0)
			expect(early):toEqual({ remainingSec = 4.5, totalSec = 6, stacks = 2, tickInSec = 0.5 })
			local late, one = Timed.advanceTicks(input, 2.5, 2)
			expect(one):toBe(1)
			expect(late):toEqual({ remainingSec = 3.5, totalSec = 6, stacks = 2, tickInSec = 1.5 })
			local exact, landed = Timed.advanceTicks(input, 2, 2)
			expect(landed):toBe(1)
			expect(exact):toEqual({ remainingSec = 4, totalSec = 6, stacks = 2, tickInSec = 2 })
			Spec.is(late == input, false, table.isfrozen(late), false)
			expect(input):toEqual({ remainingSec = 6, totalSec = 6, stacks = 2, tickInSec = 2 })
		end)
		it("a long step counts every tick up to the end of the effect and none after it", function()
			local input: Timed.Entry = { remainingSec = 6, totalSec = 6, tickInSec = 2 }
			local two, twice = Timed.advanceTicks(input, 5, 2)
			expect(twice):toBe(2)
			expect(two):toEqual({ remainingSec = 1, totalSec = 6, tickInSec = 1 })
			local spent, thrice = Timed.advanceTicks(input, 100, 2)
			expect(thrice):toBe(3)
			expect(spent):toEqual({ remainingSec = 0, totalSec = 6, tickInSec = 2 })
			local after, more = Timed.advanceTicks(spent, 100, 2)
			expect(more):toBe(0)
			expect(after):toEqual(spent)
			local slow, slowTicks = Timed.advanceTicks(input, 100, 2.5)
			Spec.is(slowTicks, 2, slow.tickInSec, 1)
			local immediate, opening = Timed.advanceTicks({ remainingSec = 4, totalSec = 4, tickInSec = 0 }, 4, 2)
			Spec.is(opening, 3, immediate.tickInSec, 2)
		end)
		it("an effect that ends before its tick comes due never ticks", function()
			local input: Timed.Entry = { remainingSec = 1, totalSec = 6, tickInSec = 2 }
			local ended, ticks = Timed.advanceTicks(input, 5, 2)
			expect(ticks):toBe(0)
			expect(ended):toEqual({ remainingSec = 0, totalSec = 6, tickInSec = 1 })
			local again, later = Timed.advanceTicks(ended, 5, 2)
			expect(later):toBe(0)
			expect(again):toEqual(ended)
		end)
		it("small steps count the same ticks as one long step and never arm past the interval", function()
			local effect: Timed.Entry = { remainingSec = 6, totalSec = 6, tickInSec = 2 }
			local total = 0
			for _ = 1, 40 do
				local ticks
				effect, ticks = Timed.advanceTicks(effect, 0.25, 2)
				expect(ticks <= 1):toBe(true)
				expect(assert(effect.tickInSec) > 0 and assert(effect.tickInSec) <= 2):toBe(true)
				total += ticks
			end
			Spec.is(total, 3, effect.remainingSec, 0)
		end)
		it("a timer that advance already brought to zero ticks on a zero step and rearms in full", function()
			local due = Timed.advance({ remainingSec = 6, totalSec = 6, tickInSec = 2 }, 2)
			expect(due.tickInSec):toBe(0)
			local rearmed, ticks = Timed.advanceTicks(due, 0, 2)
			expect(ticks):toBe(1)
			expect(rearmed):toEqual({ remainingSec = 4, totalSec = 6, tickInSec = 2 })
			local idle, none = Timed.advanceTicks(rearmed, 0, 2)
			expect(none):toBe(0)
			expect(idle):toEqual(rearmed)
		end)
		it("an effect without a tick timer advances as advance does and never ticks", function()
			local input: Timed.Entry = { remainingSec = 5, totalSec = 5, stacks = 2 }
			local advanced, ticks = Timed.advanceTicks(input, 2, 1)
			expect(ticks):toBe(0)
			expect(advanced):toEqual(Timed.advance(input, 2))
			Spec.is(advanced.tickInSec, nil, select(2, Timed.advanceTicks(input, 100, 1)), 0)
		end)
		it("an epsilon counts a tick that rounding left just short of the end of the effect", function()
			local function run(epsilon: number?): number
				local effect: Timed.Entry = { remainingSec = 0.3, totalSec = 0.3, tickInSec = 0.1 }
				local total = 0
				for _ = 1, 3 do
					local ticks
					effect, ticks = Timed.advanceTicks(effect, 0.1, 0.1, epsilon)
					total += ticks
				end
				expect(effect.remainingSec):toBe(0)
				return total
			end
			Spec.is(run(1e-9), 3, run(nil), 2)
			local short: Timed.Entry = { remainingSec = 1, totalSec = 6, tickInSec = 1.5 }
			expect((select(2, Timed.advanceTicks(short, 5, 2, 0.25)))):toBe(0)
			local reached, ticks = Timed.advanceTicks(short, 5, 2, 0.5)
			Spec.is(ticks, 1, reached.tickInSec, 2.5)
			local input: Timed.Entry = { remainingSec = 6, totalSec = 6, tickInSec = 2 }
			expect((select(2, Timed.advanceTicks(input, 2, 2, -1)))):toBe(1)
			expect((select(2, Timed.advanceTicks(input, 2, 2, math.nan)))):toBe(1)
			expect((select(2, Timed.advanceTicks(input, 2, 2, math.huge)))):toBe(1)
			expect((select(2, Timed.advanceTicks(input, 1, 2, math.huge)))):toBe(0)
		end)
		it("a backward step counts no tick and a step that is not finite changes nothing", function()
			local input: Timed.Entry = { remainingSec = 4, totalSec = 6, tickInSec = 0 }
			local rewound, back = Timed.advanceTicks(input, -1, 2, 5)
			expect(back):toBe(0)
			expect(rewound):toEqual(Timed.advance(input, -1))
			expect(rewound):toEqual({ remainingSec = 5, totalSec = 6, tickInSec = 1 })
			local armed: Timed.Entry = { remainingSec = 4, totalSec = 6, tickInSec = 1 }
			for _, step in { math.nan, math.huge, -math.huge } do
				local held, lost = Timed.advanceTicks(armed, step, 2, 5)
				expect(lost):toBe(0)
				expect(held):toEqual({ remainingSec = 4, totalSec = 6, tickInSec = 1 })
				expect(held == armed):toBe(false)
				local plain, none = Timed.advanceTicks({ remainingSec = 4, totalSec = 6, stacks = 2 }, step, 2)
				expect(none):toBe(0)
				expect(plain):toEqual({ remainingSec = 4, totalSec = 6, stacks = 2 })
			end
			expect(armed):toEqual({ remainingSec = 4, totalSec = 6, tickInSec = 1 })
			expect((select(2, Timed.advanceTicks(armed, 1.7976931348623157e308, 2)))):toBe(2)
			local endless: Timed.Entry = { remainingSec = math.huge, totalSec = math.huge, tickInSec = 1 }
			local running, ticks = Timed.advanceTicks(endless, 3, 1)
			expect(ticks):toBe(3)
			expect(running):toEqual({ remainingSec = math.huge, totalSec = math.huge, tickInSec = 1 })
			local unbounded, counted = Timed.advanceTicks(endless, math.huge, 1)
			Spec.is(counted, 0, unbounded.tickInSec, 1)
		end)
		it("a tick interval that is zero, negative or not finite is refused as a programming error", function()
			local input: Timed.Entry = { remainingSec = 6, totalSec = 6, tickInSec = 2 }
			for _, interval in { 0, -2, math.huge, math.nan } do
				expect(function()
					Timed.advanceTicks(input, 1, interval)
				end):toThrow()
			end
			expect((select(2, Timed.advanceTicks(input, 2, 1e-3)))):toBe(1)
		end)
		it("refresh policy resets, extends or retains the timer without changing stacks or tick phase", function()
			local input: Timed.Entry = { remainingSec = 2, totalSec = 5, stacks = 3, tickInSec = 1 }
			expect(Timed.refresh(input, 7, "reset")):toEqual({
				remainingSec = 7,
				totalSec = 7,
				stacks = 3,
				tickInSec = 1,
			})
			expect(Timed.refresh(input, 7, "extend")):toEqual({
				remainingSec = 9,
				totalSec = 12,
				stacks = 3,
				tickInSec = 1,
			})
			expect(Timed.refresh(input, 7, "keep")):toEqual(input)
			expect(input):toEqual({ remainingSec = 2, totalSec = 5, stacks = 3, tickInSec = 1 })
		end)
		it("dispel removes only the first eligible effect and independently copies survivors", function()
			local effects = {
				{ id = "protected", category = "none" },
				{ id = "first", category = "magic" },
				{ id = "second", category = "magic" },
			}
			local kept, removed = Timed.dispelFirst(effects, function(effect: { id: string, category: string }): boolean
				return effect.category == "magic"
			end, function(effect: { id: string, category: string }): { id: string, category: string }
				return table.clone(effect)
			end)
			expect(assert(removed).id):toBe("first")
			expect(kept):toEqual({ effects[1], effects[3] })
			kept[1].id = "changed"
			expect(effects[1].id):toBe("protected")
			assert(removed).id = "removed"
			expect(effects[2].id):toBe("first")
			local all, missing = Timed.dispelFirst(effects, function(_effect: { id: string, category: string }): boolean
				return false
			end, function(effect: { id: string, category: string }): { id: string, category: string }
				return table.clone(effect)
			end)
			expect(all):toEqual(effects)
			expect(missing):toBeNil()
		end)
		it("presentation timing clamps endpoints and counts both effect maps", function()
			Spec.is(Timed.remainingFraction(20, 10, 15), 0.5, Timed.remainingFraction(20, 10, 0), 1)
			Spec.is(Timed.remainingFraction(20, 10, 21), 0, Timed.remainingFraction(20, 0, 15), 0)
			Spec.is(Timed.remainingSec(20, 21), 0, Timed.remainingSec(20, 15), 5)
			expect(Timed.count({ first = true }, { second = 1, third = 2 })):toBe(3)
		end)
	end)
end
