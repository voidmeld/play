--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./revive")
local Verify = require("@verify/src/core")

local Revive = Module.revive({ windowSec = 30, nearbyRange = 60, reach = 12, healthFraction = 0.3 })
local ECHO = { x = 0, y = 0, z = 0 }

local function claim(change: ((Module.Claim) -> ())?): Module.Claim
	local base: Module.Claim = {
		reviverIsTarget = false,
		reviverAlive = true,
		reviverPartyId = "party:1",
		targetPartyId = "party:1",
		reviverPosition = { x = 8, y = 0, z = 0 },
		echo = ECHO,
		targetDefeated = true,
		windowOpen = true,
	}
	if change ~= nil then
		change(base)
	end
	return base
end

local function ally(partyId: unknown, alive: boolean, x: number?): Module.Ally
	return { partyId = partyId, alive = alive, position = if x ~= nil then { x = x, y = 0, z = 0 } else nil }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("ally revive authority", function()
		it("accepts a living party member at the echo while the window is open", function()
			expect(Revive.refusal(claim())):toBeNil()
			expect(Revive.refusal(claim(function(c)
				c.reviverPosition = { x = 12, y = 0, z = 0 }
			end))):toBeNil()
		end)

		it("refuses in order of self, defeat, window, reviver health, party and reach", function()
			expect(Revive.refusal(claim(function(c)
				c.reviverIsTarget = true
				c.targetDefeated = false
			end))):toBe("self")
			expect(Revive.refusal(claim(function(c)
				c.targetDefeated = false
				c.windowOpen = false
			end))):toBe("not_defeated")
			expect(Revive.refusal(claim(function(c)
				c.windowOpen = false
				c.reviverAlive = false
			end))):toBe("no_window")
			expect(Revive.refusal(claim(function(c)
				c.reviverAlive = false
				c.reviverPartyId = "party:2"
			end))):toBe("reviver_down")
			expect(Revive.refusal(claim(function(c)
				c.reviverPartyId = "party:2"
				c.reviverPosition = nil
			end))):toBe("not_allied")
			expect(Revive.refusal(claim(function(c)
				c.reviverPosition = { x = 12.5, y = 0, z = 0 }
			end))):toBe("out_of_reach")
			expect(Revive.refusal(claim(function(c)
				c.reviverPosition = nil
			end))):toBe("out_of_reach")
		end)

		it("never treats empty or missing party identities as the same party", function()
			expect(Revive.sameParty("", "")):toBe(false)
			expect(Revive.sameParty(nil, nil)):toBe(false)
			expect(Revive.sameParty(1, 1)):toBe(false)
			expect(Revive.sameParty("a", "a")):toBe(true)
		end)

		it("offers a wait only when a living party member stands within the nearby range", function()
			expect(Revive.allyNearby("party:1", ECHO, { ally("party:1", true, 60) })):toBe(true)
			expect(Revive.allyNearby("party:1", ECHO, { ally("party:1", true, 61) })):toBe(false)
			expect(Revive.allyNearby("party:1", ECHO, { ally("party:1", false, 5) })):toBe(false)
			expect(Revive.allyNearby("party:1", ECHO, { ally("party:2", true, 5) })):toBe(false)
			expect(Revive.allyNearby("party:1", ECHO, { ally("party:1", true, nil) })):toBe(false)
			expect(Revive.allyNearby("", ECHO, { ally("", true, 1) })):toBe(false)
		end)

		it("opens one window per defeat generation and closes it at the deadline", function()
			local window = Revive.open(4, 100)
			expect(window.untilAt):toBe(130)
			expect(Revive.isOpen(window, 4, 129.9)):toBe(true)
			expect(Revive.isOpen(window, 4, 130)):toBe(false)
			expect(Revive.isOpen(window, 5, 110)):toBe(false)
			expect(Revive.isOpen(nil, 4, 110)):toBe(false)
			expect(Revive.isOpen(window, nil, 110)):toBe(false)
		end)

		it("counts the window down without going below zero", function()
			expect(Revive.remainingSec(130, 100)):toBe(30)
			expect(Revive.remainingSec(130, 140)):toBe(0)
			expect(Revive.remainingSec(nil, 100)):toBe(0)
			expect(Revive.remainingSec("130", 100)):toBe(0)
		end)

		it("restores the configured share of health and at least one point", function()
			expect(Revive.health(100)):toBe(30)
			expect(Revive.health(2)):toBe(1)
		end)

		it("refuses malformed configuration", function()
			expect(pcall(Module.revive, { windowSec = 0, nearbyRange = 60, reach = 12, healthFraction = 0.3 })):toBe(
				false
			)
			expect(pcall(Module.revive, { windowSec = 30, nearbyRange = 60, reach = 12, healthFraction = 0 })):toBe(
				false
			)
		end)
	end)
end
