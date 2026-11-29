--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./release")
local Verify = require("@verify/src/core")

local Release = Module.release({ holdSec = 2.5 })

local ANCHOR = { x = 0, y = 5, z = 0 }
local CORPSE = { x = 40, y = 5, z = 40 }
local RELEASE = { x = 10, y = 5, z = 0 }
local POST = { x = 20, y = 5, z = 0 }
local BIND = { x = 30, y = 5, z = 0 }

local function reset(change: ((Module.ResetState) -> ())?): Module.ResetState
	local state: Module.ResetState = {
		playerPresent = true,
		characterStatePresent = true,
		engineCharacterPresent = true,
		humanoidHealth = 100,
		actorHp = 100,
	}
	if change ~= nil then
		change(state)
	end
	return state
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("release timing", function()
		it("holds a defeated character down for at least the configured time", function()
			expect(Release.delaySec(0)):toBe(2.5)
			expect(Release.delaySec(1)):toBe(2.5)
			expect(Release.delaySec(6)):toBe(6)
			expect(Release.delaySec(math.nan)):toBe(2.5)
			expect(Release.HOLD_SEC):toBe(2.5)
		end)

		it("requires a saved dead actor and an elapsed fall before a requested release", function()
			expect(Release.canRecover(0, true, 10, 12.5, 2.5)):toBe(true)
			expect(Release.canRecover(0, true, 10, 12.4, 2.5)):toBe(false)
			expect(Release.canRecover(0, false, 10, 20, 2.5)):toBe(false)
			expect(Release.canRecover(5, true, 10, 20, 2.5)):toBe(false)
			expect(Release.canRecover(nil, true, 10, 20, 2.5)):toBe(false)
			expect(Release.canRecover(0, true, nil, 20, 2.5)):toBe(false)
		end)
	end)

	describe("engine death and reset intent", function()
		it("turns an engine death of a living actor into exactly its remaining health", function()
			expect(Release.lethalForEngineDeath(37, false)):toBe(37)
			expect(Release.lethalForEngineDeath(37, nil)):toBe(37)
			expect(Release.lethalForEngineDeath(0, false)):toBeNil()
			expect(Release.lethalForEngineDeath(37, true)):toBeNil()
		end)

		it("turns a reset of a living actor into exact lethal damage and ignores a dead one", function()
			expect(Release.lethalForReset(12)):toBe(12)
			expect(Release.lethalForReset(0)):toBeNil()
		end)

		it("accepts a reset only for a present, loaded and living body and actor", function()
			expect(Release.acceptsReset(reset())):toBe(true)
			for _, change in
				{
					function(s: Module.ResetState)
						s.playerPresent = false
					end,
					function(s: Module.ResetState)
						s.characterStatePresent = false
					end,
					function(s: Module.ResetState)
						s.engineCharacterPresent = false
					end,
					function(s: Module.ResetState)
						s.humanoidHealth = 0
					end,
					function(s: Module.ResetState)
						s.humanoidHealth = nil
					end,
					function(s: Module.ResetState)
						s.actorHp = 0
					end,
					function(s: Module.ResetState)
						s.actorHp = nil
					end,
				}
			do
				expect(Release.acceptsReset(reset(change))):toBe(false)
			end
		end)
	end)

	describe("pending release bookkeeping", function()
		it("queues a dead actor that was never observed alive", function()
			expect(Release.nextPendingAt(false, false, nil, 9, true)):toBe(9)
			expect(Release.nextPendingAt(nil, false, nil, 9, nil)):toBe(9)
		end)

		it("stamps the moment of a living-to-dead edge, replacing a stale stamp", function()
			expect(Release.nextPendingAt(true, false, nil, 5)):toBe(5)
			expect(Release.nextPendingAt(true, false, 1, 5)):toBe(5)
		end)

		it("clears the stamp when health returns before release", function()
			expect(Release.nextPendingAt(false, true, 5, 6)):toBeNil()
			expect(Release.nextPendingAt(false, true, nil, 6)):toBeNil()
		end)

		it("leaves repeated observations untouched", function()
			expect(Release.nextPendingAt(false, false, 5, 8)):toBe(5)
			expect(Release.nextPendingAt(true, true, nil, 8)):toBeNil()
			expect(Release.nextPendingAt(nil, false, 3, 8)):toBe(3)
			expect(Release.nextPendingAt(nil, true, nil, 8)):toBeNil()
		end)
	end)

	describe("zone lookup", function()
		it("searches the home zone first and then the rest in a stable order", function()
			local tracked = { home = true, zeta = true, alpha = true }
			expect(Release.zoneOrder(tracked, "home")):toEqual({ "home", "alpha", "zeta" })
			expect(Release.zoneOrder({}, "home")):toEqual({ "home" })
		end)

		it("returns the first zone that holds the actor and falls back to home", function()
			local tracked = { home = true, zeta = true, alpha = true }
			expect(Release.zoneHolding(tracked, "home", function(zoneId)
				return zoneId == "zeta"
			end)):toBe("zeta")
			expect(Release.zoneHolding(tracked, "home", function()
				return false
			end)):toBe("home")
		end)
	end)

	describe("respawn choice", function()
		local points: Module.Points = { anchor = ANCHOR, corpse = CORPSE, release = RELEASE, post = POST, bind = BIND }

		it("returns to the saved anchor by default and keeps any debt", function()
			expect(Release.choose("anchor", points)):toEqual({
				target = ANCHOR,
				revive = false,
				clearsEcho = false,
				debt = "keep",
			})
		end)

		it("releases to the release point or the anchor when none is known", function()
			expect(Release.choose("release", points).target):toEqual(RELEASE)
			expect(Release.choose("release", { anchor = ANCHOR, corpse = CORPSE }).target):toEqual(ANCHOR)
			expect(Release.choose("post", points).target):toEqual(POST)
			expect(Release.choose("post", { anchor = ANCHOR, corpse = CORPSE }).target):toEqual(ANCHOR)
		end)

		it("forgives the debt and clears the echo only when a bind point exists", function()
			expect(Release.choose("bind", points)):toEqual({
				target = BIND,
				revive = false,
				clearsEcho = true,
				debt = "forgive",
			})
			expect(Release.choose("bind", { anchor = ANCHOR, corpse = CORPSE, release = RELEASE })):toEqual({
				target = RELEASE,
				revive = false,
				clearsEcho = false,
				debt = "keep",
			})
		end)

		it("revives in place, clears the echo and restores the debt", function()
			expect(Release.choose("revive", points)):toEqual({
				target = CORPSE,
				revive = true,
				clearsEcho = true,
				debt = "restore",
			})
		end)

		it("returns detached points", function()
			local outcome = Release.choose("anchor", points)
			outcome.target.x = 99
			expect(ANCHOR.x):toBe(0)
		end)
	end)

	it("refuses a malformed hold", function()
		expect(pcall(Module.release, { holdSec = -1 })):toBe(false)
		expect(pcall(Module.release, { holdSec = math.huge })):toBe(false)
	end)
end
