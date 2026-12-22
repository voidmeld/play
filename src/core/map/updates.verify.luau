--!strict
local Bdd = require("@verify/src/bdd")
local Updates = require("./updates")
local Verify = require("@verify/src/core")

local function sample(atSeconds: number, markerRevision: number): Updates.Sample
	return { atSeconds = atSeconds, player = { u = 0.25, v = 0.75 }, markerRevision = markerRevision }
end

local function settled(): Updates.State
	return { lastSampleAtSeconds = 10, lastPanAtSeconds = 10, markerRevision = 3 }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map updates", function()
		it("ignores an older revision, keeps the newer one and still accepts the sample", function()
			local update = Updates.new(4)
			local lowered = assert(update.transition(settled(), sample(10.1, 0)))
			expect(lowered.output.markers):toBeNil()
			expect(lowered.output.pan):toBeNil()
			expect(lowered.state):toEqual({ lastSampleAtSeconds = 10.1, lastPanAtSeconds = 10, markerRevision = 3 })
			local behind = assert(update.transition(settled(), sample(10.5, 2)))
			expect(behind.output.markers):toBeNil()
			expect(behind.output.pan):toEqual({ atSeconds = 10.5, player = { u = 0.25, v = 0.75 } })
			expect(behind.state):toEqual({ lastSampleAtSeconds = 10.5, lastPanAtSeconds = 10.5, markerRevision = 3 })
			local caughtUp = assert(update.transition(behind.state, sample(10.6, 3)))
			expect(caughtUp.output.markers):toBeNil()
			local ahead = assert(update.transition(caughtUp.state, sample(10.7, 4)))
			expect(assert(ahead.output.markers).revision):toBe(4)
			expect(ahead.state.markerRevision):toBe(4)
		end)

		it("draws markers again after a counter restart only from an empty state", function()
			local update = Updates.new(4)
			local restarted = sample(11, 0)
			expect(assert(update.transition(settled(), restarted)).output.markers):toBeNil()
			local fresh = assert(update.transition(update.emptyState(), restarted))
			expect(assert(fresh.output.markers).revision):toBe(0)
			expect(fresh.state.markerRevision):toBe(0)
		end)
	end)
end
