--!strict
local Bdd = require("@verify/src/bdd")
local Gathering = require("./gathering")
local Verify = require("@verify/src/core")

type Fields = { [string]: unknown }

local kernel = Gathering.create({
	realms = { team = true, rival = false },
	minYieldMultiplier = 0.5,
	maxYieldMultiplier = 4,
	resolveYield = function(row: Gathering.Node, realm: unknown, multiplier: unknown): number?
		if realm == nil and multiplier == nil then
			return row.baseYield
		end
		return if type(multiplier) == "number" then math.floor(row.baseYield * multiplier + 0.5) else nil
	end,
})

local function node(): Gathering.Node
	return {
		id = "node-a",
		materialId = "copper_ore",
		spaceKind = "pve",
		gatherDurationSec = 2,
		respawnPeriodSec = 10,
		baseYield = 3,
	}
end

local function nodeWith(key: string, value: unknown): Fields
	local fields: Fields = {
		id = "node-a",
		materialId = "copper_ore",
		spaceKind = "pve",
		gatherDurationSec = 2,
		respawnPeriodSec = 10,
		baseYield = 3,
	}
	fields[key] = value
	return fields
end

local function gathering(): Gathering.State
	return { lastClockSec = 1, phase = "gathering", startedAtSec = 1, completesAtSec = 3, claims = {} }
end

local function readyFields(): Fields
	return { lastClockSec = 0, phase = "ready", claims = {} }
end

local function gatheringFields(): Fields
	return { lastClockSec = 1, phase = "gathering", startedAtSec = 1, completesAtSec = 3, claims = {} }
end

local function stateWith(base: Fields, key: string, value: unknown): Fields
	local fields: Fields = {}
	for name, entry in base do
		fields[name] = entry
	end
	fields[key] = value
	return fields
end

local start: Gathering.Command = { kind = "start" }
local interrupt: Gathering.Command = { kind = "interrupt" }

local function complete(eventId: string): Gathering.Command
	return { kind = "complete", eventId = eventId }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession gathering", function()
		it("starts from a fresh ready state and exposes its frozen configuration", function()
			expect(kernel.emptyState()):toEqual({ lastClockSec = 0, phase = "ready", claims = {} })
			expect(kernel.emptyState() == kernel.emptyState()):toBe(false)
			expect(kernel.emptyState().claims == kernel.emptyState().claims):toBe(false)
			expect(kernel.MIN_YIELD_MULTIPLIER):toBe(0.5)
			expect(kernel.MAX_YIELD_MULTIPLIER):toBe(4)
			expect(kernel.REALMS):toEqual({ team = true, rival = false })
			expect(table.isfrozen(kernel.REALMS)):toBe(true)
			expect(table.isfrozen(kernel)):toBe(true)
		end)

		it("copies the realm list and leaves the configured table untouched", function()
			local realms = { team = true, rival = false }
			local configured = Gathering.create({
				realms = realms,
				minYieldMultiplier = 0.5,
				maxYieldMultiplier = 4,
				resolveYield = function(row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
					return row.baseYield
				end,
			})
			expect(table.isfrozen(realms)):toBe(false)
			expect(configured.REALMS == realms):toBe(false)
			expect(configured.REALMS):toEqual({ team = true, rival = false })
			expect(table.isfrozen(configured.REALMS)):toBe(true)
			realms.team, realms.rival = false, true
			expect(configured.REALMS):toEqual({ team = true, rival = false })
			local function claim(realm: string): Gathering.Result?
				return configured.step(gathering(), node(), {
					kind = "complete",
					eventId = "claim-a",
					gatheringRealmId = realm,
					populationMultiplier = 1,
				}, 3)
			end
			expect(claim("team") ~= nil):toBe(true)
			expect(claim("rival")):toBeNil()
		end)

		it("projects a valid node to a frozen copy", function()
			local source = node()
			local projected = assert(kernel.projectNode(source))
			expect(projected):toEqual(node())
			expect(projected == source):toBe(false)
			expect(table.isfrozen(projected)):toBe(true)
			expect(table.isfrozen(source)):toBe(false)
			expect(kernel.projectNode(nodeWith("spaceKind", "contested")) ~= nil):toBe(true)
			expect(kernel.projectNode(nodeWith("gatherDurationSec", 0.001)) ~= nil):toBe(true)
			expect(kernel.projectNode(nodeWith("baseYield", 1)) ~= nil):toBe(true)
		end)

		it("refuses a node with a missing, unknown, empty or out-of-range field", function()
			expect(kernel.projectNode(nil)):toBeNil()
			expect(kernel.projectNode("node-a")):toBeNil()
			expect(kernel.projectNode({})):toBeNil()
			expect(kernel.projectNode(nodeWith("extra", true))):toBeNil()
			expect(kernel.projectNode({ node() })):toBeNil()
			expect(kernel.projectNode(nodeWith("id", ""))):toBeNil()
			expect(kernel.projectNode(nodeWith("id", 7))):toBeNil()
			expect(kernel.projectNode(nodeWith("materialId", ""))):toBeNil()
			expect(kernel.projectNode(nodeWith("materialId", nil))):toBeNil()
			expect(kernel.projectNode(nodeWith("spaceKind", "open"))):toBeNil()
			for _, field in { "gatherDurationSec", "respawnPeriodSec" } do
				for _, value in { 0, -1, math.huge, math.nan } do
					expect(kernel.projectNode(nodeWith(field, value))):toBeNil()
				end
				expect(kernel.projectNode(nodeWith(field, "2"))):toBeNil()
			end
			for _, value in { 0, -1, 1.5, math.huge, math.nan } do
				expect(kernel.projectNode(nodeWith("baseYield", value))):toBeNil()
			end
		end)

		it("computes a yield through the caller policy only for a valid node", function()
			expect(kernel.computeYield(node(), nil, nil)):toBe(3)
			expect(kernel.computeYield(node(), "team", 1.5)):toBe(5)
			expect(kernel.computeYield(node(), "team", nil)):toBeNil()
			expect(kernel.computeYield(nodeWith("baseYield", 0), nil, nil)):toBeNil()
			expect(kernel.computeYield(nil, nil, nil)):toBeNil()
		end)

		it("starts gathering on a ready node and records when it will complete", function()
			local result = assert(kernel.step(kernel.emptyState(), node(), start, 5))
			expect(result.state):toEqual({
				lastClockSec = 5,
				phase = "gathering",
				startedAtSec = 5,
				completesAtSec = 7,
				claims = {},
			})
			expect(result.phase):toBe("gathering")
			expect(result.available):toBe(true)
			expect(result.completed):toBe(false)
			expect(result.interrupted):toBe(false)
			expect(result.replayed):toBe(false)
			expect(result.yieldAmount):toBe(0)
			expect(result.materialId):toBe("copper_ore")
			expect(result.eventId):toBeNil()
		end)

		it("reports an early completion as still gathering and awards nothing", function()
			local result = assert(kernel.step(gathering(), node(), complete("claim-a"), 2.999))
			expect(result.available):toBe(true)
			expect(result.completed):toBe(false)
			expect(result.yieldAmount):toBe(0)
			expect(result.phase):toBe("gathering")
			expect(result.state.claims):toEqual({})
			expect(result.state.lastClockSec):toBe(2.999)
			expect(result.state.completesAtSec):toBe(3)
		end)

		it("completes exactly at the completion time, records the claim and marks the slot harvested", function()
			local result = assert(kernel.step(gathering(), node(), complete("claim-a"), 3))
			expect(result.completed):toBe(true)
			expect(result.available):toBe(true)
			expect(result.yieldAmount):toBe(3)
			expect(result.materialId):toBe("copper_ore")
			expect(result.eventId):toBe("claim-a")
			expect(result.state):toEqual({
				lastClockSec = 3,
				phase = "ready",
				harvestedSlot = 0,
				claims = { ["claim-a"] = 3 },
			})
			local later = assert(kernel.step(gathering(), node(), complete("claim-a"), 47))
			expect(later.state.harvestedSlot):toBe(4)
		end)

		it("scales a completion by an admitted realm and multiplier, including both limits", function()
			local function scaled(multiplier: number): number
				local command = {
					kind = "complete",
					eventId = "claim-a",
					gatheringRealmId = "team",
					populationMultiplier = multiplier,
				}
				return assert(kernel.step(gathering(), node(), command, 3)).yieldAmount
			end
			expect(scaled(0.5)):toBe(2)
			expect(scaled(2)):toBe(6)
			expect(scaled(4)):toBe(12)
		end)

		it("keeps the node unavailable until the next respawn slot", function()
			local harvested = assert(kernel.step(gathering(), node(), complete("claim-a"), 3)).state
			local sameSlot = assert(kernel.step(harvested, node(), start, 9.999))
			expect(sameSlot.available):toBe(false)
			expect(sameSlot.phase):toBe("ready")
			expect(sameSlot.materialId):toBe("copper_ore")
			expect(sameSlot.state.lastClockSec):toBe(9.999)
			expect(sameSlot.state.startedAtSec):toBeNil()
			local nextSlot = assert(kernel.step(harvested, node(), start, 10))
			expect(nextSlot.available):toBe(true)
			expect(nextSlot.state.completesAtSec):toBe(12)
			expect(nextSlot.state.harvestedSlot):toBe(0)
			expect(nextSlot.state.claims):toEqual({ ["claim-a"] = 3 })
		end)

		it("releases a gather that finishes in a slot already harvested without awarding it", function()
			local raced = gathering()
			raced.harvestedSlot = 0
			local result = assert(kernel.step(raced, node(), complete("claim-b"), 3))
			expect(result.completed):toBe(false)
			expect(result.available):toBe(false)
			expect(result.yieldAmount):toBe(0)
			expect(result.materialId):toBe("copper_ore")
			expect(result.eventId):toBeNil()
			expect(result.state):toEqual({ lastClockSec = 3, phase = "ready", harvestedSlot = 0, claims = {} })
			expect(assert(kernel.step(raced, node(), complete("claim-b"), 10)).completed):toBe(true)
		end)

		it("replays a recorded claim in any phase without changing the phase or the amount", function()
			local claimed = gathering()
			claimed.claims["claim-a"] = 9
			local replay = assert(kernel.step(claimed, node(), complete("claim-a"), 1))
			expect(replay.replayed):toBe(true)
			expect(replay.completed):toBe(false)
			expect(replay.available):toBe(true)
			expect(replay.yieldAmount):toBe(9)
			expect(replay.eventId):toBe("claim-a")
			expect(replay.phase):toBe("gathering")
			expect(replay.state.claims):toEqual({ ["claim-a"] = 9 })
		end)

		it("interrupts a gather back to ready and reports whether one was running", function()
			local stopped = assert(kernel.step(gathering(), node(), interrupt, 2))
			expect(stopped.interrupted):toBe(true)
			expect(stopped.phase):toBe("ready")
			expect(stopped.available):toBe(false)
			expect(stopped.materialId):toBeNil()
			expect(stopped.state):toEqual({ lastClockSec = 2, phase = "ready", claims = {} })
			local idle = assert(kernel.step(kernel.emptyState(), node(), interrupt, 2))
			expect(idle.interrupted):toBe(false)
			expect(idle.phase):toBe("ready")
		end)

		it("refuses a command that does not fit the current phase", function()
			expect(kernel.step(gathering(), node(), start, 2)):toBeNil()
			expect(kernel.step(kernel.emptyState(), node(), complete("claim-a"), 2)):toBeNil()
		end)

		it("refuses a clock that is negative, not finite, not a number or behind the state", function()
			expect(kernel.step(kernel.emptyState(), node(), start, -0.001)):toBeNil()
			expect(kernel.step(kernel.emptyState(), node(), start, math.huge)):toBeNil()
			expect(kernel.step(kernel.emptyState(), node(), start, math.nan)):toBeNil()
			expect(kernel.step(kernel.emptyState(), node(), start, "5")):toBeNil()
			expect(kernel.step(kernel.emptyState(), node(), start, nil)):toBeNil()
			expect(kernel.step(gathering(), node(), interrupt, 0.999)):toBeNil()
			expect(kernel.step(gathering(), node(), interrupt, 1) ~= nil):toBe(true)
			expect(kernel.step(kernel.emptyState(), node(), start, 0) ~= nil):toBe(true)
			expect(kernel.step(kernel.emptyState(), nodeWith("gatherDurationSec", 1e308), start, 1e308)):toBeNil()
		end)

		it("refuses a malformed command", function()
			local ready = kernel.emptyState()
			expect(kernel.step(ready, node(), nil, 1)):toBeNil()
			expect(kernel.step(ready, node(), "start", 1)):toBeNil()
			expect(kernel.step(ready, node(), {}, 1)):toBeNil()
			expect(kernel.step(ready, node(), { kind = "restart" }, 1)):toBeNil()
			expect(kernel.step(ready, node(), { kind = "start", extra = true }, 1)):toBeNil()
			expect(kernel.step(ready, node(), { kind = "start", eventId = "claim-a" }, 1)):toBeNil()
			expect(kernel.step(ready, node(), { kind = "start", gatheringRealmId = "team" }, 1)):toBeNil()
			expect(kernel.step(ready, node(), { kind = "interrupt", populationMultiplier = 1 }, 1)):toBeNil()
			local active = gathering()
			expect(kernel.step(active, node(), { kind = "complete" }, 3)):toBeNil()
			expect(kernel.step(active, node(), { kind = "complete", eventId = "" }, 3)):toBeNil()
			expect(kernel.step(active, node(), { kind = "complete", eventId = 7 }, 3)):toBeNil()
		end)

		it("refuses a completion with an unlisted realm or a multiplier outside the limits", function()
			local function attempt(realm: unknown, multiplier: unknown): Gathering.Result?
				return kernel.step(gathering(), node(), {
					kind = "complete",
					eventId = "claim-a",
					gatheringRealmId = realm,
					populationMultiplier = multiplier,
				}, 3)
			end
			expect(attempt("absent", 1)):toBeNil()
			expect(attempt("rival", 1)):toBeNil()
			expect(attempt(7, 1)):toBeNil()
			expect(attempt("team", 0.499)):toBeNil()
			expect(attempt("team", 4.001)):toBeNil()
			expect(attempt("team", math.nan)):toBeNil()
			expect(attempt("team", math.huge)):toBeNil()
			expect(attempt("team", "2")):toBeNil()
			expect(attempt("team", nil)):toBeNil()
			expect(attempt("team", 1) ~= nil):toBe(true)
		end)

		it("refuses a malformed prior state", function()
			local ready = readyFields()
			expect(kernel.step(ready, node(), start, 5) ~= nil):toBe(true)
			expect(kernel.step(nil, node(), start, 5)):toBeNil()
			expect(kernel.step({}, node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "extra", true), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "lastClockSec", -1), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "lastClockSec", math.nan), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "phase", "resting"), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "claims", nil), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "claims", { ["claim-a"] = 0 }), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "claims", { ["claim-a"] = 1.5 }), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "claims", { [""] = 1 }), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "claims", { 1 }), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "harvestedSlot", -1), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "harvestedSlot", 0.5), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "startedAtSec", 0), node(), start, 5)):toBeNil()
			expect(kernel.step(stateWith(ready, "completesAtSec", 1), node(), start, 5)):toBeNil()
		end)

		it("refuses a gathering state with missing or inconsistent timing", function()
			local active = gatheringFields()
			expect(kernel.step(active, node(), interrupt, 5) ~= nil):toBe(true)
			expect(kernel.step(stateWith(active, "startedAtSec", nil), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(stateWith(active, "completesAtSec", nil), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(stateWith(active, "startedAtSec", -1), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(stateWith(active, "startedAtSec", 1.5), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(stateWith(active, "completesAtSec", 1), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(stateWith(active, "completesAtSec", math.huge), node(), interrupt, 5)):toBeNil()
			expect(kernel.step(active, nodeWith("baseYield", 0), interrupt, 5)):toBeNil()
		end)

		it("returns nothing and awards nothing when the yield policy declines", function()
			local strict = Gathering.create({
				realms = {},
				minYieldMultiplier = 1,
				maxYieldMultiplier = 1,
				resolveYield = function(_row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
					return nil
				end,
			})
			local active = gathering()
			expect(strict.step(active, node(), complete("claim-a"), 3)):toBeNil()
			expect(active):toEqual(gathering())
			expect(strict.computeYield(node(), nil, nil)):toBeNil()
		end)

		it(
			"awards nothing when the yield policy answers an amount that is not a whole number of at least one",
			function()
				for _, amount in { 0, -2, 2.5, math.nan, math.huge, -math.huge } do
					local loose = Gathering.create({
						realms = {},
						minYieldMultiplier = 1,
						maxYieldMultiplier = 1,
						resolveYield = function(_row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
							return amount
						end,
					})
					local active = gathering()
					expect(loose.step(active, node(), complete("claim-a"), 3)):toBeNil()
					expect(active):toEqual(gathering())
					expect(loose.computeYield(node(), nil, nil)):toBeNil()
				end
				local single = Gathering.create({
					realms = {},
					minYieldMultiplier = 1,
					maxYieldMultiplier = 1,
					resolveYield = function(_row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
						return 1
					end,
				})
				local awarded = assert(single.step(gathering(), node(), complete("claim-a"), 3))
				expect(awarded.yieldAmount):toBe(1)
				expect(single.computeYield(node(), nil, nil)):toBe(1)
				expect(single.step(awarded.state, node(), start, 10) ~= nil):toBe(true)
			end
		)

		it("leaves the state, node and command unchanged and repeats the same step", function()
			local before = table.freeze(gathering())
			local row = table.freeze(node())
			local command = table.freeze(complete("claim-a"))
			local first = assert(kernel.step(before, row, command, 3))
			local second = assert(kernel.step(before, row, command, 3))
			expect(first):toEqual(second)
			expect(first.state == before):toBe(false)
			expect(first.state.claims == before.claims):toBe(false)
			expect(before):toEqual(gathering())
			expect(before.claims):toEqual({})
			expect(row):toEqual(node())
			expect(command):toEqual({ kind = "complete", eventId = "claim-a" })
		end)
	end)
end
