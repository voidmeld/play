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
		it("refuses a frequency that is zero, negative or not finite", function()
			expect(function()
				Updates.new(0)
			end):toThrow()
			expect(function()
				Updates.new(-4)
			end):toThrow()
			expect(function()
				Updates.new(math.huge)
			end):toThrow()
			expect(function()
				Updates.new(math.nan)
			end):toThrow()
		end)

		it("exposes the configured frequency and interval on a frozen core", function()
			local update = Updates.new(4)
			expect(update.UPDATE_HZ):toBe(4)
			expect(update.UPDATE_INTERVAL_SECONDS):toBe(0.25)
			expect(table.isfrozen(update)):toBe(true)
			expect(Updates.new(0.5).UPDATE_INTERVAL_SECONDS):toBe(2)
			expect(update.emptyState()):toEqual({})
			expect(update.emptyState() == update.emptyState()):toBe(false)
		end)

		it("emits both the pan and the markers for the first sample, including at a negative time", function()
			local update = Updates.new(4)
			local first = assert(update.transition(update.emptyState(), sample(-5, 0)))
			expect(first.state):toEqual({ lastSampleAtSeconds = -5, lastPanAtSeconds = -5, markerRevision = 0 })
			expect(first.output.pan):toEqual({ atSeconds = -5, player = { u = 0.25, v = 0.75 } })
			expect(first.output.markers):toEqual({ atSeconds = -5, player = { u = 0.25, v = 0.75 }, revision = 0 })
		end)

		it("emits nothing for a repeated timestamp with an unchanged revision", function()
			local update = Updates.new(4)
			local again = assert(update.transition(settled(), sample(10, 3)))
			expect(again.output.pan):toBeNil()
			expect(again.output.markers):toBeNil()
			expect(again.state):toEqual(settled())
		end)

		it("holds the pan until one full interval has passed since the last pan", function()
			local update = Updates.new(4)
			local early = assert(update.transition(settled(), sample(10.24, 3)))
			expect(early.output.pan):toBeNil()
			expect(early.state):toEqual({ lastSampleAtSeconds = 10.24, lastPanAtSeconds = 10, markerRevision = 3 })
			local due = assert(update.transition(early.state, sample(10.25, 3)))
			expect(due.output.pan):toEqual({ atSeconds = 10.25, player = { u = 0.25, v = 0.75 } })
			expect(due.output.markers):toBeNil()
			expect(due.state):toEqual({ lastSampleAtSeconds = 10.25, lastPanAtSeconds = 10.25, markerRevision = 3 })
			local late = assert(update.transition(settled(), sample(500, 3)))
			expect(assert(late.output.pan).atSeconds):toBe(500)
		end)

		it("emits markers when the revision rises, without waiting for the pan", function()
			local update = Updates.new(4)
			local raised = assert(update.transition(settled(), sample(10.1, 4)))
			expect(raised.output.pan):toBeNil()
			expect(raised.output.markers):toEqual({ atSeconds = 10.1, player = { u = 0.25, v = 0.75 }, revision = 4 })
			expect(raised.state.markerRevision):toBe(4)
			local leapt = assert(update.transition(settled(), sample(10.1, 900)))
			expect(assert(leapt.output.markers).revision):toBe(900)
			expect(leapt.state.markerRevision):toBe(900)
		end)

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

		it("refuses a sample older than the last one and an elapsed time that overflows", function()
			local update = Updates.new(4)
			expect(update.transition(settled(), sample(9.99, 3))):toBeNil()
			local ancient = { lastSampleAtSeconds = -1e308, lastPanAtSeconds = -1e308, markerRevision = 0 }
			expect(update.transition(ancient, sample(1e308, 0))):toBeNil()
		end)

		it("refuses a malformed prior state", function()
			local update = Updates.new(4)
			local incoming = sample(11, 3)
			expect(update.transition(nil, incoming)):toBeNil()
			expect(update.transition("state", incoming)):toBeNil()
			expect(update.transition({ lastSampleAtSeconds = 10 }, incoming)):toBeNil()
			expect(update.transition({ lastSampleAtSeconds = 10, lastPanAtSeconds = 10 }, incoming)):toBeNil()
			expect(
				update.transition({ lastSampleAtSeconds = 10, lastPanAtSeconds = 10.5, markerRevision = 3 }, incoming)
			):toBeNil()
			expect(
				update.transition({ lastSampleAtSeconds = 10, lastPanAtSeconds = 10, markerRevision = -1 }, incoming)
			):toBeNil()
			expect(
				update.transition({ lastSampleAtSeconds = 10, lastPanAtSeconds = 10, markerRevision = 1.5 }, incoming)
			):toBeNil()
			expect(
				update.transition(
					{ lastSampleAtSeconds = math.nan, lastPanAtSeconds = 10, markerRevision = 3 },
					incoming
				)
			):toBeNil()
			expect(
				update.transition(
					{ lastSampleAtSeconds = 10, lastPanAtSeconds = -math.huge, markerRevision = 3 },
					incoming
				)
			):toBeNil()
			expect(
				update.transition({ lastSampleAtSeconds = "10", lastPanAtSeconds = 10, markerRevision = 3 }, incoming)
			):toBeNil()
			expect(
				update.transition(
					{ lastSampleAtSeconds = 10, lastPanAtSeconds = 10, markerRevision = 3, extra = true },
					incoming
				)
			):toBeNil()
		end)

		it("refuses a malformed sample", function()
			local update = Updates.new(4)
			expect(update.transition({}, nil)):toBeNil()
			expect(update.transition({}, {})):toBeNil()
			expect(update.transition({}, { atSeconds = 1, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 0.5 } })):toBeNil()
			expect(update.transition({}, { atSeconds = math.nan, player = { u = 0.5, v = 0.5 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = math.huge, player = { u = 0.5, v = 0.5 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = -1 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = 0.5 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = "0" })):toBeNil()
			expect(
				update.transition(
					{},
					{ atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = 0, zoneId = "hall" }
				)
			):toBeNil()
		end)

		it("refuses a sample whose player is outside the unit square or malformed", function()
			local update = Updates.new(4)
			expect(update.transition({}, { atSeconds = 1, player = { u = -0.01, v = 0.5 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 1.01 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = math.nan, v = 0.5 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = { u = 0.5, v = 0.5, w = 0 }, markerRevision = 0 })):toBeNil()
			expect(update.transition({}, { atSeconds = 1, player = "centre", markerRevision = 0 })):toBeNil()
			local corner =
				assert(update.transition({}, { atSeconds = 1, player = { u = 0, v = 1 }, markerRevision = 0 }))
			expect(assert(corner.output.pan).player):toEqual({ u = 0, v = 1 })
		end)

		it("copies the player into each output and leaves the prior state and sample unchanged", function()
			local update = Updates.new(4)
			local before = settled()
			local incoming = sample(20, 9)
			local result = assert(update.transition(before, incoming))
			local pan, markers = assert(result.output.pan), assert(result.output.markers)
			expect(pan.player == incoming.player):toBe(false)
			expect(markers.player == incoming.player):toBe(false)
			expect(pan.player == markers.player):toBe(false)
			expect(result.state == before):toBe(false)
			expect(before):toEqual(settled())
			expect(incoming):toEqual(sample(20, 9))
		end)

		it("accepts frozen input and repeats the same transition for the same input", function()
			local update = Updates.new(8)
			local before = table.freeze(settled())
			local incoming = table.freeze(sample(10.125, 4))
			local first = assert(update.transition(before, incoming))
			local second = assert(update.transition(before, incoming))
			expect(first):toEqual(second)
			expect(assert(first.output.pan).atSeconds):toBe(10.125)
			expect(Updates.new(4).transition(before, incoming)):toEqual({
				state = { lastSampleAtSeconds = 10.125, lastPanAtSeconds = 10, markerRevision = 4 },
				output = { markers = { atSeconds = 10.125, player = { u = 0.25, v = 0.75 }, revision = 4 } },
			})
		end)
	end)

	it("returns a frozen map update schedule", function()
		expect(table.isfrozen(Updates.new(4))):toBe(true)
	end)
end
