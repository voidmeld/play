--!strict

local Bdd = require("@verify/src/bdd")
local Targeting = require("./targeting")
local Verify = require("@verify/src/core")

local CONFIG: Targeting.Config = {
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
}
local SOURCE: Targeting.Source = { id = "self", faction = "red", facingX = 0, facingZ = 1 }

type Change = {
	faction: string?,
	alive: boolean?,
	ready: boolean?,
	sheltered: boolean?,
	sightClear: boolean?,
	attacking: boolean?,
}

local function subject(id: string, x: number, z: number, change: Change?): Targeting.Subject
	local c: Change = change or {}
	return {
		id = id,
		faction = c.faction or "blue",
		alive = c.alive ~= false,
		ready = c.ready ~= false,
		sheltered = c.sheltered == true,
		sightClear = c.sightClear ~= false,
		attacking = c.attacking == true,
		offsetX = x,
		offsetZ = z,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local rules = Targeting.rules(CONFIG)

	describe("combat targeting", function()
		it("names why a target is not legal, most decisive reason first", function()
			expect(rules.refusal(SOURCE, subject("a", 0, 5))):toBeNil()
			expect(rules.refusal(SOURCE, subject("a", 0, 5, { alive = false, ready = false }))):toBe("target_dead")
			expect(rules.refusal(SOURCE, subject("a", 0, 5, { ready = false }))):toBe("target_not_ready")
			expect(rules.refusal(SOURCE, subject("self", 0, 5, { faction = "red" }))):toBe("target_self")
			expect(rules.refusal(SOURCE, subject("a", 0, 5, { faction = "red" }))):toBe("target_friendly")
			expect(rules.refusal(SOURCE, subject("a", 0, 5, { sheltered = true }))):toBe("target_sheltered")
			local lone: Targeting.Source = { id = "self", facingX = 0, facingZ = 1 }
			expect(rules.refusal(lone, subject("a", 0, 5))):toBeNil()
		end)

		it("admits an action on fresh range and sight only", function()
			expect(rules.admit(SOURCE, subject("a", 3, 4), 5)):toBeNil()
			expect(rules.admit(SOURCE, subject("a", 3, 4.1), 5)):toBe("target_out_of_range")
			expect(rules.admit(SOURCE, subject("a", math.nan, 4), 5)):toBe("target_out_of_range")
			local hidden = subject("a", 3, 4, { sightClear = false, attacking = true })
			expect(rules.admit(SOURCE, hidden, 5)):toBe("target_out_of_sight")
			expect(rules.admit(SOURCE, subject("a", 3, 4, { alive = false }), 5)):toBe("target_dead")
		end)

		it("ranks attackers, then what is ahead or close, then the rest", function()
			local candidates = rules.candidates(SOURCE, {
				subject("behind", 0, -20),
				subject("ahead", 0, 30),
				subject("side", 12, 12),
				subject("close", 0, -8),
				subject("attacker", 0, -50, { attacking = true }),
				subject("far", 0, 61),
				subject("hidden", 0, 20, { sightClear = false }),
				subject("ambush", 0, -9, { sightClear = false, attacking = true }),
				subject("ally", 0, 5, { faction = "red" }),
			})
			expect(rules.order(candidates)):toEqual({ "ambush", "attacker", "close", "side", "ahead", "behind" })
		end)

		it("breaks equal ranks by id and reads a missing facing as straight ahead", function()
			local still: Targeting.Source = { id = "self", facingX = 0, facingZ = 0 }
			expect(rules.order(rules.candidates(still, { subject("b", 0, 20), subject("a", 0, -20) }))):toEqual({
				"a",
				"b",
			})
		end)

		it("prefers hostile choices and offers friendly ones when none is in view", function()
			local ally = rules.measure(SOURCE, subject("ally", 0, 5, { faction = "red" }))
			local foe = rules.measure(SOURCE, subject("foe", 0, 70))
			local none, hostile = rules.choices({ ally, foe })
			expect(#none):toBe(0)
			expect(hostile):toBe(true)
			local allies, seen = rules.choices({ ally })
			expect(allies[1].id):toBe("ally")
			expect(seen):toBe(false)
		end)

		it("cycles in order and lets a new attacker interrupt", function()
			local calm = { subject("a", 0, 12), subject("b", 0, 20), subject("c", 0, 30) }
			local first = assert(rules.press(nil, rules.candidates(SOURCE, calm), nil, 0))
			local second = assert(rules.press(first.cycle, rules.candidates(SOURCE, calm), first.id, 1))
			expect({ first.id, second.id }):toEqual({ "a", "b" })
			local pressed = { calm[1], calm[2], subject("c", 0, 30, { attacking = true }) }
			expect(assert(rules.press(second.cycle, rules.candidates(SOURCE, pressed), "b", 2)).id):toBe("c")
			expect(assert(rules.press(nil, rules.candidates(SOURCE, pressed), "c", 9)).id):toBe("c")
			expect(rules.press(nil, {}, nil, 0)):toBeNil()
		end)

		it("resolves a tap to the nearest choice after hostility shares", function()
			local function tap(id: string, pixels: number, hostile: boolean, attacking: boolean): Targeting.Tap
				return { id = id, pixels = pixels, hostile = hostile, attacking = attacking }
			end
			expect(rules.tap({ tap("ally", 5, false, false), tap("foe", 20, true, false) }, 100)):toBe("foe")
			expect(rules.tap({ tap("idle", 10, true, false), tap("attacker", 20, true, true) }, 100)):toBe("attacker")
			expect(rules.tap({ tap("b", 10, true, true), tap("a", 10, true, true) }, 100)):toBe("a")
			expect(rules.tap({ tap("a", 101, true, true) }, 100)):toBeNil()
		end)

		it("keeps a target through short lapses and drops it after the grace or release time", function()
			local fine: Targeting.Standing = { alive = true, valid = true, distance = 10 }
			local lapsed: Targeting.Standing = { alive = true, valid = false, distance = 10 }
			local away: Targeting.Standing = { alive = true, valid = true, distance = 81 }
			local kept, track = rules.keep({}, lapsed, 10)
			expect(kept):toBe(true)
			expect((rules.keep(track, lapsed, 11.4))):toBe(true)
			expect((rules.keep(track, lapsed, 11.5))):toBe(false)
			local _, recovered = rules.keep(track, fine, 11.4)
			expect(recovered.invalidSince):toBeNil()
			local _, leaving = rules.keep({}, away, 20)
			expect((rules.keep(leaving, away, 25.9))):toBe(true)
			expect((rules.keep(leaving, away, 26))):toBe(false)
			local _, unknown = rules.keep(leaving, { alive = true, valid = true }, 26)
			expect(unknown.outsideSince):toBeNil()
			expect((rules.keep({}, { alive = false, valid = true }, 0))):toBe(false)
		end)

		it("refuses a configuration that cannot select", function()
			expect(function()
				Targeting.rules({
					rangeStuds = 0,
					closeStuds = CONFIG.closeStuds,
					coneHalfAngleDeg = CONFIG.coneHalfAngleDeg,
					aimWeight = CONFIG.aimWeight,
					idleResetSec = CONFIG.idleResetSec,
					graceSec = CONFIG.graceSec,
					releaseStuds = CONFIG.releaseStuds,
					releaseSec = CONFIG.releaseSec,
					tapIdleShare = CONFIG.tapIdleShare,
					tapFriendlyShare = CONFIG.tapFriendlyShare,
				})
			end):toThrow("targeting needs positive ranges")
		end)
	end)
end
