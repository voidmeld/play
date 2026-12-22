--!strict
local Bdd = require("@verify/src/bdd")
local Pose = require("./pose")
local Verify = require("@verify/src/core")

local CONFIG: Pose.Config = {
	gaits = { "idle", "walk", "run" },
	actions = { "swing", "block" },
	elapsedStep = 0.02,
}
local TURN = math.pi * 2

local function names(count: number, prefix: string): { string }
	local out: { string } = {}
	for index = 1, count do
		table.insert(out, prefix .. tostring(index))
	end
	return out
end

local function apart(a: number, b: number): number
	local gap = math.abs(a - b) % TURN
	return math.min(gap, TURN - gap)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("motion pose", function()
		it("round trips a pose in five bytes within the quantization error", function()
			local codec = Pose.codec(CONFIG)
			local sample: Pose.Sample = { gait = "run", action = "block", elapsed = 0.333, yaw = 1.234, seq = 7 }
			local packed = codec.encode(sample)
			assert(packed ~= nil)
			expect(codec.size):toBe(5)
			expect(#packed):toBe(5)
			local decoded, reason = codec.decode(packed)
			assert(decoded ~= nil)
			expect(reason):toBeNil()
			expect(decoded.gait):toBe "run"
			expect(decoded.action):toBe "block"
			expect(decoded.seq):toBe(7)
			expect(math.abs(decoded.elapsed - 0.333) <= 0.01 + 1e-9):toBe(true)
			expect(apart(decoded.yaw, 1.234) <= TURN / 512 + 1e-9):toBe(true)
			expect(sample):toEqual({ gait = "run", action = "block", elapsed = 0.333, yaw = 1.234, seq = 7 })
			expect(table.isfrozen(decoded)):toBe(true)
			expect(table.isfrozen(sample)):toBe(false)
		end)

		it("carries a pose without an action as index zero and no elapsed time", function()
			local codec = Pose.codec(CONFIG)
			local packed = codec.encode({ gait = "idle", elapsed = 9, yaw = 0, seq = 0 })
			assert(packed ~= nil)
			expect(packed):toBe "\1\0\0\0\0"
			expect(codec.decode(packed)):toEqual({ gait = "idle", elapsed = 0, yaw = 0, seq = 0 })
		end)

		it("spends a second yaw byte for finer facing when configured", function()
			local codec =
				Pose.codec({ gaits = CONFIG.gaits, actions = CONFIG.actions, elapsedStep = 0.02, yawBytes = 2 })
			expect(codec.size):toBe(6)
			local packed = codec.encode({ gait = "walk", elapsed = 0, yaw = 4.5678, seq = 300 })
			assert(packed ~= nil)
			expect(#packed):toBe(6)
			local decoded = codec.decode(packed)
			assert(decoded ~= nil)
			expect(apart(decoded.yaw, 4.5678) <= TURN / 131072 + 1e-9):toBe(true)
			expect(decoded.seq):toBe(44)
			expect(codec.decode(string.sub(packed, 1, 5))):toBeNil()
		end)

		it("wraps facing into one turn and clamps a long action to the last elapsed step", function()
			local codec = Pose.codec(CONFIG)
			local wrapped = codec.encode({ gait = "walk", elapsed = 0, yaw = -math.pi / 2, seq = 1 })
			local direct = codec.encode({ gait = "walk", elapsed = 0, yaw = TURN * 3 / 4, seq = 1 })
			expect(wrapped):toBe(direct)
			local almost =
				codec.decode(assert(codec.encode({ gait = "walk", elapsed = 0, yaw = TURN - 1e-6, seq = 1 })))
			assert(almost ~= nil)
			expect(almost.yaw):toBe(0)
			local long =
				codec.decode(assert(codec.encode({ gait = "idle", action = "swing", elapsed = 60, yaw = 0, seq = 1 })))
			assert(long ~= nil)
			expect(math.abs(long.elapsed - 5.1) < 1e-9):toBe(true)
		end)

		it("refuses to encode a pose the configuration cannot name", function()
			local codec = Pose.codec(CONFIG)
			local function refusal(sample: Pose.Sample): string?
				local packed, reason = codec.encode(sample)
				expect(packed):toBeNil()
				return reason
			end
			expect(refusal({ gait = "crawl", elapsed = 0, yaw = 0, seq = 0 })):toBe "gait_unknown"
			expect(refusal({ gait = "idle", action = "kick", elapsed = 0, yaw = 0, seq = 0 })):toBe "action_unknown"
			expect(refusal({ gait = "idle", action = "swing", elapsed = -1, yaw = 0, seq = 0 })):toBe "elapsed_invalid"
			expect(refusal({ gait = "idle", action = "swing", elapsed = math.nan, yaw = 0, seq = 0 })):toBe "elapsed_invalid"
			expect(refusal({ gait = "idle", elapsed = 0, yaw = math.huge, seq = 0 })):toBe "yaw_invalid"
			expect(refusal({ gait = "idle", elapsed = 0, yaw = 0, seq = 1.5 })):toBe "seq_invalid"
			expect(refusal({ gait = "idle", elapsed = 0, yaw = 0, seq = -1 })):toBe "seq_invalid"
		end)

		it("refuses malformed, truncated, oversize and out-of-range input without raising", function()
			local codec = Pose.codec(CONFIG)
			local function refusal(value: unknown): string?
				local decoded, reason = codec.decode(value)
				expect(decoded):toBeNil()
				return reason
			end
			expect(refusal(nil)):toBe "pose_not_string"
			expect(refusal(12345)):toBe "pose_not_string"
			expect(refusal({ "\1\0\0\0\0" })):toBe "pose_not_string"
			expect(refusal("")):toBe "pose_wrong_length"
			expect(refusal("\1\0\0\0")):toBe "pose_wrong_length"
			expect(refusal("\1\0\0\0\0\0")):toBe "pose_wrong_length"
			expect(refusal(string.rep("\1", 4096))):toBe "pose_wrong_length"
			expect(refusal("\0\0\0\0\0")):toBe "gait_unknown"
			expect(refusal("\4\0\0\0\0")):toBe "gait_unknown"
			expect(refusal("\255\0\0\0\0")):toBe "gait_unknown"
			expect(refusal("\1\3\0\0\0")):toBe "action_unknown"
			expect(refusal("\1\0\9\0\0")):toBe "elapsed_without_action"
		end)

		it("decodes every possible value of every byte to a pose or a reason", function()
			local codec = Pose.codec(CONFIG)
			local accepted = 0
			for position = 1, 5 do
				for byte = 0, 255 do
					local bytes = { 1, 1, 0, 0, 0 }
					bytes[position] = byte
					local decoded, reason = codec.decode(string.char(table.unpack(bytes)))
					expect((decoded == nil) ~= (reason == nil)):toBe(true)
					if decoded ~= nil then
						accepted += 1
						expect(codec.encode(decoded)):toBe(string.char(table.unpack(bytes)))
					end
				end
			end
			expect(accepted):toBe(3 + 3 + 256 + 256 + 256)
		end)

		it("drops a repeated pose and the seven sent before it and hears every other number", function()
			expect(Pose.SEQUENCE_MODULUS):toBe(256)
			expect(Pose.STALE_WINDOW):toBe(8)
			expect(Pose.newer(nil, 9)):toBe(true)
			expect(Pose.newer(9, 10)):toBe(true)
			expect(Pose.newer(9, 9)):toBe(false)
			expect(Pose.newer(10, 9)):toBe(false)
			expect(Pose.newer(20, 13)):toBe(false)
			expect(Pose.newer(20, 12)):toBe(true)
			expect(Pose.newer(255, 0)):toBe(true)
			expect(Pose.newer(250, 3)):toBe(true)
			expect(Pose.newer(3, 252)):toBe(false)
			expect(Pose.newer(3, 251)):toBe(true)
			expect(Pose.newer(0, 127)):toBe(true)
			expect(Pose.newer(0, 128)):toBe(true)
			expect(Pose.newer(200, 0)):toBe(true)
			expect(Pose.newer(9, math.nan)):toBe(false)
			expect(Pose.following(254)):toBe(255)
			expect(Pose.following(255)):toBe(0)
		end)

		it("hears a sender that starts over from any number after at most eight dropped poses", function()
			local worst, heardAtOnce = 0, 0
			for last = 0, 255 do
				for restart = 0, 255 do
					local seq = restart
					local dropped = 0
					while not Pose.newer(last, seq) do
						dropped += 1
						seq = Pose.following(seq)
					end
					worst = math.max(worst, dropped)
					heardAtOnce += if dropped == 0 then 1 else 0
					expect(Pose.newer(seq, Pose.following(seq))):toBe(true)
				end
			end
			expect(worst):toBe(Pose.STALE_WINDOW)
			expect(heardAtOnce):toBe(256 * (256 - Pose.STALE_WINDOW))
		end)

		it("reports a change only when a quantized field other than the sequence differs", function()
			local codec = Pose.codec(CONFIG)
			local base: Pose.Sample = { gait = "walk", action = "swing", elapsed = 0.1, yaw = 1, seq = 4 }
			expect(codec.changed(nil, base)):toBe(true)
			expect(codec.changed(base, { gait = "walk", action = "swing", elapsed = 0.1, yaw = 1, seq = 5 })):toBe(
				false
			)
			expect(codec.changed(base, { gait = "walk", action = "swing", elapsed = 0.104, yaw = 1.004, seq = 4 })):toBe(
				false
			)
			expect(codec.changed(base, { gait = "run", action = "swing", elapsed = 0.1, yaw = 1, seq = 4 })):toBe(true)
			expect(codec.changed(base, { gait = "walk", action = "block", elapsed = 0.1, yaw = 1, seq = 4 })):toBe(true)
			expect(codec.changed(base, { gait = "walk", elapsed = 0.1, yaw = 1, seq = 4 })):toBe(true)
			expect(codec.changed(base, { gait = "walk", action = "swing", elapsed = 0.2, yaw = 1, seq = 4 })):toBe(true)
			expect(codec.changed(base, { gait = "walk", action = "swing", elapsed = 0.1, yaw = 2, seq = 4 })):toBe(true)
			expect(codec.changed(base, { gait = "crawl", elapsed = 0, yaw = 0, seq = 4 })):toBe(true)
			expect(
				codec.changed(
					{ gait = "idle", elapsed = 3, yaw = 0, seq = 1 },
					{ gait = "idle", elapsed = 8, yaw = 0, seq = 2 }
				)
			):toBe(false)
		end)

		it("rejects a configuration the fixed layout cannot carry", function()
			expect(function()
				Pose.codec({ gaits = {}, actions = {}, elapsedStep = 0.02 })
			end):toThrow "pose_needs_a_gait"
			expect(function()
				Pose.codec({ gaits = names(256, "gait"), actions = {}, elapsedStep = 0.02 })
			end):toThrow "pose_too_many_gaits"
			expect(function()
				Pose.codec({ gaits = { "idle" }, actions = names(256, "action"), elapsedStep = 0.02 })
			end):toThrow "pose_too_many_actions"
			expect(function()
				Pose.codec({ gaits = { "idle", "idle" }, actions = {}, elapsedStep = 0.02 })
			end):toThrow "pose_gait_repeated"
			expect(function()
				Pose.codec({ gaits = { "idle" }, actions = { "" }, elapsedStep = 0.02 })
			end):toThrow "pose_action_name_invalid"
			expect(function()
				Pose.codec({ gaits = { "idle" }, actions = {}, elapsedStep = 0 })
			end):toThrow "pose_elapsed_step_must_be_positive"
			expect(function()
				Pose.codec({ gaits = { "idle" }, actions = {}, elapsedStep = 0.02, yawBytes = 3 })
			end):toThrow "pose_yaw_bytes_must_be_one_or_two"
			local widest = Pose.codec({ gaits = names(255, "gait"), actions = names(255, "action"), elapsedStep = 1 })
			local packed =
				assert(widest.encode({ gait = "gait255", action = "action255", elapsed = 3, yaw = 0, seq = 0 }))
			expect(widest.decode(packed)):toEqual({
				gait = "gait255",
				action = "action255",
				elapsed = 3,
				yaw = 0,
				seq = 0,
			})
		end)

		it("encodes deterministically and keeps its own copy of the configured names", function()
			local gaits = { "idle", "walk" }
			local codec = Pose.codec({ gaits = gaits, actions = {}, elapsedStep = 0.05 })
			local sample: Pose.Sample = { gait = "walk", elapsed = 0, yaw = 2.5, seq = 77 }
			local first = codec.encode(sample)
			gaits[2] = "sprint"
			expect(codec.encode(sample)):toBe(first)
			expect(Pose.codec({ gaits = { "idle", "walk" }, actions = {}, elapsedStep = 0.05 }).encode(sample)):toBe(
				first
			)
			expect(table.isfrozen(codec)):toBe(true)
		end)
	end)
end
