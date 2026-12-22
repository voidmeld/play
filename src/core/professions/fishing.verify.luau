--!strict
local Bdd = require("@verify/src/bdd")
local Catalog = require("../../../tools/fixtures/profession-catalog")
local Fishing = require("./fishing")
local Skills = require("./skills")
local Types = require("./types")
local Verify = require("@verify/src/core")

local core = Catalog.core
local thresholds = Catalog.thresholds

local function row(itemId: string, weight: number, requiredSkill: number): Types.FishRow
	return { itemId = itemId, weight = weight, requiredSkill = requiredSkill, thresholds = thresholds }
end

local function waters(zoneId: string): { Types.FishRow }
	if zoneId == "pond" then
		return { row("minnow", 1, 1), row("pike", 3, 4) }
	elseif zoneId == "weightless" then
		return { row("ghost", 0, 1) }
	end
	return {}
end

local fishing = Fishing.create({
	core = core,
	professionId = "fish",
	waitMin = 2,
	waitMax = 6,
	biteWindow = 1.5,
	fishTable = waters,
	junk = { row("boot", 1, 0) },
})

local function configured(waitMin: number, waitMax: number, biteWindow: number)
	return Fishing.create({
		core = core,
		professionId = "fish",
		waitMin = waitMin,
		waitMax = waitMax,
		biteWindow = biteWindow,
		fishTable = waters,
		junk = {},
	})
end

local clean = configured(0, 0, 0.5)

local function angler(skill: number): Skills.State
	return { skills = { fish = skill }, recipes = {} }
end

local function rolls(values: { number }): (() -> number, () -> number)
	local used = 0
	return function(): number
		used += 1
		return values[used] or 0.999
	end, function(): number
		return used
	end
end

local function fixed(values: { number }): () -> number
	return (rolls(values))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession fishing", function()
		it("starts from a fresh idle line", function()
			expect(fishing.idle()):toEqual({ phase = "idle", castAt = 0, biteAt = 0, missAt = 0 })
			expect(fishing.idle() == fishing.idle()):toBe(false)
			expect(table.isfrozen(fishing)):toBe(true)
		end)

		it("casts with a wait interpolated between the configured bounds", function()
			local line, reason = fishing.cast(fishing.idle(), angler(1), 100, 0.5)
			expect(reason):toBeNil()
			expect(line):toEqual({ phase = "waiting", castAt = 100, biteAt = 104, missAt = 105.5 })
			expect(assert(fishing.cast(fishing.idle(), angler(1), 100, 0)).biteAt):toBe(102)
			expect(assert(fishing.cast(fishing.idle(), angler(1), 100, 1)).biteAt):toBe(106)
		end)

		it("clamps a finite wait roll outside the unit interval to the nearest bound", function()
			expect(assert(fishing.cast(fishing.idle(), angler(1), 0, -5)).biteAt):toBe(2)
			expect(assert(fishing.cast(fishing.idle(), angler(1), 0, 5)).biteAt):toBe(6)
			expect(assert(fishing.cast(fishing.idle(), angler(1), 0, 1e308)).missAt):toBe(7.5)
			local instant = assert(clean.cast(clean.idle(), angler(1), 9, 0.5))
			expect(instant):toEqual({ phase = "waiting", castAt = 9, biteAt = 9, missAt = 9.5 })
		end)

		it("refuses to cast with a clock or wait roll that is not finite", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				local timed, clockReason = fishing.cast(fishing.idle(), angler(1), value, 0.5)
				expect(timed):toBeNil()
				expect(clockReason):toBe("invalid_sample")
				local rolled, rollReason = fishing.cast(fishing.idle(), angler(1), 100, value)
				expect(rolled):toBeNil()
				expect(rollReason):toBe("invalid_sample")
			end
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			local stranger: Skills.State = { skills = { primary = 8 }, recipes = {} }
			expect(select(2, fishing.cast(waiting, angler(1), math.nan, 0))):toBe("invalid_sample")
			expect(select(2, fishing.cast(fishing.idle(), stranger, 0, math.nan))):toBe("invalid_sample")
		end)

		it("refuses a cast whose bite window the clock cannot represent", function()
			local collapsed, collapsedReason = fishing.cast(fishing.idle(), angler(1), 1e300, 0)
			expect(collapsed):toBeNil()
			expect(collapsedReason):toBe("invalid_sample")
			local wide = configured(0, 0, 1e308)
			local endless, endlessReason = wide.cast(wide.idle(), angler(1), 1e308, 0)
			expect(endless):toBeNil()
			expect(endlessReason):toBe("invalid_sample")
			local slow = configured(0, 1e308, 1)
			expect(select(2, slow.cast(slow.idle(), angler(1), 1e308, 1))):toBe("invalid_sample")
			expect(assert(wide.cast(wide.idle(), angler(1), 0, 0)).missAt):toBe(1e308)
		end)

		it("refuses a bite window that is not positive and finite and a wait that is negative or not finite", function()
			for _, window in { 0, -1, math.huge, math.nan } do
				expect(function()
					configured(0, 1, window)
				end):toThrow("invalid bite window")
			end
			for _, wait in { -0.001, math.huge, -math.huge, math.nan } do
				expect(function()
					configured(wait, 1, 1)
				end):toThrow("invalid minimum wait")
				expect(function()
					configured(1, wait, 1)
				end):toThrow("invalid maximum wait")
			end
			expect(function()
				configured(0, 0, 0.001)
			end).never:toThrow()
		end)

		it("interpolates from the first wait to the second even when the second is shorter", function()
			local reversed = configured(6, 2, 1)
			expect(reversed.cast(reversed.idle(), angler(1), 0, 0.25)):toEqual({
				phase = "waiting",
				castAt = 0,
				biteAt = 5,
				missAt = 6,
			})
			expect(assert(reversed.cast(reversed.idle(), angler(1), 0, 1)).biteAt):toBe(2)
		end)

		it("keeps the configured waits and bite window when the configuration table changes afterwards", function()
			local supplied: Fishing.Config = {
				core = core,
				professionId = "fish",
				waitMin = 2,
				waitMax = 6,
				biteWindow = 1.5,
				fishTable = waters,
				junk = {},
			}
			local held = Fishing.create(supplied)
			supplied.waitMin, supplied.waitMax, supplied.biteWindow = 100, 200, 0
			expect(held.cast(held.idle(), angler(1), 0, 0.5)):toEqual({
				phase = "waiting",
				castAt = 0,
				biteAt = 4,
				missAt = 5.5,
			})
			expect(table.isfrozen(supplied)):toBe(false)
		end)

		it("refuses to cast a line already in the water or without the profession", function()
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			local again, reason = fishing.cast(waiting, angler(1), 1, 0)
			expect(again):toBeNil()
			expect(reason):toBe("line_in_water")
			expect(select(2, fishing.cast(fishing.observe(waiting, 2), angler(1), 2, 0))):toBe("line_in_water")
			local stranger: Skills.State = { skills = { primary = 8 }, recipes = {} }
			local none, unlearned = fishing.cast(fishing.idle(), stranger, 0, 0)
			expect(none):toBeNil()
			expect(unlearned):toBe("profession_not_known")
			expect(select(2, fishing.cast(waiting, stranger, 1, 0))):toBe("line_in_water")
		end)

		it("moves a waiting line to a bite at the bite time and back to idle at the miss time", function()
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			expect(fishing.observe(waiting, 1.999) == waiting):toBe(true)
			local bite = fishing.observe(waiting, 2)
			expect(bite):toEqual({ phase = "bite", castAt = 0, biteAt = 2, missAt = 3.5 })
			expect(fishing.observe(waiting, 3.499).phase):toBe("bite")
			expect(fishing.observe(waiting, 3.5)):toEqual(fishing.idle())
			expect(fishing.observe(bite, 3.499) == bite):toBe(true)
			expect(fishing.observe(bite, 3.5)):toEqual(fishing.idle())
			local idle = fishing.idle()
			expect(fishing.observe(idle, 1000) == idle):toBe(true)
			expect(waiting.phase):toBe("waiting")
		end)

		it("leaves the line as it was given for a clock that is not finite", function()
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			local bite = fishing.observe(waiting, 2)
			local idle = fishing.idle()
			for _, value in { math.huge, -math.huge, math.nan } do
				expect(fishing.observe(waiting, value) == waiting):toBe(true)
				expect(fishing.observe(bite, value) == bite):toBe(true)
				expect(fishing.observe(idle, value) == idle):toBe(true)
			end
			expect(waiting):toEqual({ phase = "waiting", castAt = 0, biteAt = 2, missAt = 3.5 })
			expect(fishing.observe(waiting, 3.5)):toEqual(fishing.idle())
		end)

		it("admits a hook from the bite time up to but not at the miss time", function()
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			local hooked, verdict = fishing.hook(waiting, 2)
			expect(hooked):toBe(true)
			expect(verdict):toBe("bite")
			expect((fishing.hook(waiting, 3.499))):toBe(true)
			local late, lateVerdict = fishing.hook(waiting, 3.5)
			expect(late):toBe(false)
			expect(lateVerdict):toBe("too_slow")
			local early, earlyVerdict = fishing.hook(waiting, 1.999)
			expect(early):toBe(false)
			expect(earlyVerdict):toBe("too_early")
			expect(select(2, fishing.hook(fishing.observe(waiting, 2), 3.5))):toBe("too_slow")
			expect((fishing.hook(fishing.observe(waiting, 2), 3.499))):toBe(true)
			local instant = assert(clean.cast(clean.idle(), angler(1), 9, 0))
			expect((clean.hook(instant, 9))):toBe(true)
			expect(select(2, clean.hook(instant, 9.499))):toBe("bite")
			expect(select(2, clean.hook(instant, 9.5))):toBe("too_slow")
			expect(select(2, clean.hook(instant, 8.999))):toBe("too_early")
		end)

		it("tells a hook on a line that was never cast from one that is early", function()
			local idle, verdict = fishing.hook(fishing.idle(), 100)
			expect(idle):toBe(false)
			expect(verdict):toBe("not_cast")
			expect(select(2, fishing.hook(fishing.idle(), 0))):toBe("not_cast")
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			expect(select(2, fishing.hook(fishing.observe(waiting, 3.5), 3.5))):toBe("not_cast")
			expect(select(2, fishing.hook(waiting, 0))):toBe("too_early")
		end)

		it("refuses a hook with a clock that is not finite, even on a line already biting", function()
			local waiting = assert(fishing.cast(fishing.idle(), angler(1), 0, 0))
			local bite = fishing.observe(waiting, 2)
			for _, value in { math.huge, -math.huge, math.nan } do
				for _, line in { waiting, bite, fishing.idle() } do
					local hooked, verdict = fishing.hook(line, value)
					expect(hooked):toBe(false)
					expect(verdict):toBe("invalid_sample")
				end
			end
		end)

		it("offers only fish at or below the skill, plus junk, weighted by the roll", function()
			expect(assert(fishing.pick("pond", 0, 0)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 1, 0)).itemId):toBe("minnow")
			expect(assert(fishing.pick("pond", 1, 0.49)).itemId):toBe("minnow")
			expect(assert(fishing.pick("pond", 1, 0.5)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 3, 0.5)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 4, 0.19)).itemId):toBe("minnow")
			expect(assert(fishing.pick("pond", 4, 0.2)).itemId):toBe("pike")
			expect(assert(fishing.pick("pond", 4, 0.79)).itemId):toBe("pike")
			expect(assert(fishing.pick("pond", 4, 0.8)).itemId):toBe("boot")
			expect(assert(fishing.pick("dry", 8, 0.5)).itemId):toBe("boot")
		end)

		it("clamps a pick roll below zero to the first row and at or above one to the last", function()
			expect(assert(fishing.pick("pond", 4, -1)).itemId):toBe("minnow")
			expect(assert(fishing.pick("pond", 4, 1)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 4, 50)).itemId):toBe("boot")
			expect(assert(clean.pick("pond", 4, 1)).itemId):toBe("pike")
		end)

		it("picks nothing when no row is eligible or the eligible weight is zero", function()
			expect(clean.pick("dry", 8, 0)):toBeNil()
			expect(clean.pick("pond", 0, 0)):toBeNil()
			expect(clean.pick("weightless", 8, 0)):toBeNil()
		end)

		it("picks nothing for a roll that is not finite", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				expect(fishing.pick("pond", 4, value)):toBeNil()
			end
			expect(assert(fishing.pick("pond", 4, 1e308)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 4, -1e308)).itemId):toBe("minnow")
		end)

		it("tells junk from fish by the configured junk rows", function()
			expect(fishing.isJunk("boot")):toBe(true)
			expect(fishing.isJunk("minnow")):toBe(false)
			expect(fishing.isJunk("")):toBe(false)
			expect(clean.isJunk("boot")):toBe(false)
		end)

		it("refuses to reel without the profession or when nothing can bite", function()
			local stranger: Skills.State = { skills = { primary = 8 }, recipes = {} }
			local rng, used = rolls({})
			local unlearned = fishing.reel(stranger, "pond", rng)
			expect(unlearned):toEqual({
				ok = false,
				reason = "profession_not_known",
				state = stranger,
				isFish = false,
				skillUp = false,
				skill = 0,
			})
			expect(unlearned.state == stranger):toBe(true)
			expect(used()):toBe(0)
			local before = angler(5)
			local empty = clean.reel(before, "dry", rng)
			expect(empty.ok):toBe(false)
			expect(empty.reason):toBe("nothing_biting")
			expect(empty.state == before):toBe(true)
			expect(empty.itemId):toBeNil()
			expect(empty.skill):toBe(5)
			expect(used()):toBe(1)
		end)

		it("refuses to reel on a catch roll that is not finite and grants nothing", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				local before = angler(4)
				local rng, used = rolls({ value, 0 })
				local refused = fishing.reel(before, "pond", rng)
				expect(refused):toEqual({
					ok = false,
					reason = "invalid_sample",
					state = before,
					isFish = false,
					skillUp = false,
					skill = 4,
				})
				expect(refused.state == before):toBe(true)
				expect(used()):toBe(1)
			end
		end)

		it("lands the catch without a skill point when only the skill roll is not finite", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				local before = angler(1)
				local rng, used = rolls({ 0, value })
				local caught = fishing.reel(before, "pond", rng)
				expect(caught.ok):toBe(true)
				expect(caught.itemId):toBe("minnow")
				expect(caught.skillUp):toBe(false)
				expect(caught.skill):toBe(1)
				expect(caught.state == before):toBe(true)
				expect(used()):toBe(2)
			end
		end)

		it("advances the skill for a fish with a second roll and never for junk", function()
			local before = angler(1)
			local fishRolls, fishUsed = rolls({ 0, 0.999 })
			local caught = fishing.reel(before, "pond", fishRolls)
			expect(caught.ok):toBe(true)
			expect(caught.itemId):toBe("minnow")
			expect(caught.isFish):toBe(true)
			expect(caught.skillUp):toBe(true)
			expect(caught.color):toBe("orange")
			expect(caught.skill):toBe(2)
			expect(fishUsed()):toBe(2)
			local junkRolls, junkUsed = rolls({ 0.999, 0 })
			local junk = fishing.reel(before, "pond", junkRolls)
			expect(junk.itemId):toBe("boot")
			expect(junk.isFish):toBe(false)
			expect(junk.skillUp):toBe(false)
			expect(junk.color):toBeNil()
			expect(junk.skill):toBe(1)
			expect(junk.state == before):toBe(true)
			expect(junkUsed()):toBe(1)
		end)

		it("leaves the state unchanged and repeats the catch for the same rolls", function()
			local before = angler(4)
			local first = fishing.reel(before, "pond", fixed({ 0.5, 0.05 }))
			local second = fishing.reel(before, "pond", fixed({ 0.5, 0.05 }))
			expect(first):toEqual(second)
			expect(first.itemId):toBe("pike")
			expect(first.color):toBe("yellow")
			expect(first.skill):toBe(5)
			expect(before):toEqual(angler(4))
			local held = fishing.reel(before, "pond", fixed({ 0.5, 0.5 }))
			expect(held.skillUp):toBe(false)
			expect(held.state == before):toBe(true)
		end)
	end)
end
