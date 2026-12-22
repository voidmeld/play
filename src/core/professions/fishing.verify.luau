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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession fishing", function()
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

		it("picks nothing for a roll that is not finite", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				expect(fishing.pick("pond", 4, value)):toBeNil()
			end
			expect(assert(fishing.pick("pond", 4, 1e308)).itemId):toBe("boot")
			expect(assert(fishing.pick("pond", 4, -1e308)).itemId):toBe("minnow")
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
	end)
end
