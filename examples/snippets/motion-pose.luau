--!strict

local Pose = require("@play/src/core/motion/pose")

local codec = Pose.codec({ gaits = { "idle", "walk", "run" }, actions = { "swing" }, elapsedStep = 0.02 })
local last: Pose.Sample? = nil
local seq = 255
local function send(gait: string, action: string?, elapsed: number, yaw: number): string?
	local sample: Pose.Sample = { gait = gait, action = action, elapsed = elapsed, yaw = yaw, seq = seq }
	if not codec.changed(last, sample) then
		return nil
	end
	last, seq = sample, Pose.following(seq)
	return (codec.encode(sample))
end
local shownSeq: number? = nil
local function receive(packet: unknown): Pose.Sample?
	local sample = codec.decode(packet)
	if sample == nil or not Pose.newer(shownSeq, sample.seq) then
		return nil
	end
	shownSeq = sample.seq
	return sample
end

local first = assert(send("run", nil, 0, 1.5))
assert(#first == 5 and send("run", nil, 0, 1.5) == nil)
local second = assert(send("run", "swing", 0.1, 1.5))
local shown = assert(receive(first))
assert(shown.gait == "run" and shown.action == nil and shown.seq == 255)
local acting = assert(receive(second))
assert(acting.action == "swing" and acting.seq == 0 and math.abs(acting.elapsed - 0.1) < 1e-9)
assert(receive(first) == nil and receive(second) == nil)
assert(receive("short") == nil and receive(nil) == nil)
assert(table.isfrozen(acting) and Pose.STALE_WINDOW == 8)
local restarted = assert(codec.encode({ gait = "idle", elapsed = 0, yaw = 0, seq = 200 }))
local heard = assert(receive(restarted))
assert(heard.gait == "idle" and heard.seq == 200 and receive(restarted) == nil)
