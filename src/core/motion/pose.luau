--!strict

local Value = require("../../kernel/value")

export type Config = { gaits: { string }, actions: { string }, elapsedStep: number, yawBytes: number? }
export type Sample = {
	read gait: string,
	read action: string?,
	read elapsed: number,
	read yaw: number,
	read seq: number,
}
export type Codec = {
	read size: number,
	read encode: (sample: Sample) -> (string?, string?),
	read decode: (value: unknown) -> (Sample?, string?),
	read changed: (previous: Sample?, sample: Sample) -> boolean,
}

type Quantized = { gait: number, action: number, elapsed: number, yaw: number }

local INDEX_LIMIT = 255
local ELAPSED_LIMIT = 255
local SEQUENCE_MODULUS = 256
local STALE_WINDOW = 8
local TURN = math.pi * 2

local function newer(previous: number?, seq: number): boolean
	if previous == nil then
		return true
	end
	return (previous - seq) % SEQUENCE_MODULUS >= STALE_WINDOW
end

local function following(seq: number): number
	return (seq + 1) % SEQUENCE_MODULUS
end

local function indexed(names: { string }, limit: number, kind: string): { [string]: number }
	assert(#names <= limit, `pose_too_many_{kind}s`)
	local indexes: { [string]: number } = {}
	for index, name in names do
		assert(type(name) == "string" and name ~= "", `pose_{kind}_name_invalid`)
		assert(indexes[name] == nil, `pose_{kind}_repeated`)
		indexes[name] = index
	end
	return indexes
end

local function codec(config: Config): Codec
	assert(#config.gaits > 0, "pose_needs_a_gait")
	local gaits = table.clone(config.gaits)
	local actions = table.clone(config.actions)
	local gaitIndex = indexed(gaits, INDEX_LIMIT, "gait")
	local actionIndex = indexed(actions, INDEX_LIMIT, "action")
	local elapsedStep = config.elapsedStep
	assert(Value.finite(elapsedStep) and elapsedStep > 0, "pose_elapsed_step_must_be_positive")
	local yawBytes = config.yawBytes or 1
	assert(yawBytes == 1 or yawBytes == 2, "pose_yaw_bytes_must_be_one_or_two")
	local yawSteps = if yawBytes == 1 then 256 else 65536
	local size = 4 + yawBytes

	local function quantize(sample: Sample): (Quantized?, string?)
		local gait = if type(sample.gait) == "string" then gaitIndex[sample.gait] else nil
		if gait == nil then
			return nil, "gait_unknown"
		end
		local action = 0
		local elapsed = 0
		local named = sample.action
		if named ~= nil then
			local found = if type(named) == "string" then actionIndex[named] else nil
			if found == nil then
				return nil, "action_unknown"
			end
			if not Value.finite(sample.elapsed) or sample.elapsed < 0 then
				return nil, "elapsed_invalid"
			end
			action = found
			elapsed = math.min(math.round(sample.elapsed / elapsedStep), ELAPSED_LIMIT)
		end
		if not Value.finite(sample.yaw) then
			return nil, "yaw_invalid"
		end
		local yaw = math.round((sample.yaw % TURN) / TURN * yawSteps) % yawSteps
		return { gait = gait, action = action, elapsed = elapsed, yaw = yaw }, nil
	end

	local function encode(sample: Sample): (string?, string?)
		local quantized, reason = quantize(sample)
		if quantized == nil then
			return nil, reason
		end
		if Value.whole(sample.seq, 0, math.huge) == nil then
			return nil, "seq_invalid"
		end
		local seq = sample.seq % SEQUENCE_MODULUS
		if yawBytes == 1 then
			return string.char(quantized.gait, quantized.action, quantized.elapsed, quantized.yaw, seq), nil
		end
		return string.char(
			quantized.gait,
			quantized.action,
			quantized.elapsed,
			quantized.yaw % 256,
			quantized.yaw // 256,
			seq
		),
			nil
	end

	local function decode(value: unknown): (Sample?, string?)
		if type(value) ~= "string" then
			return nil, "pose_not_string"
		end
		if #value ~= size then
			return nil, "pose_wrong_length"
		end
		local gait, action, elapsed, low, high, last = string.byte(value, 1, size)
		local yaw = if yawBytes == 1 then low else low + high * 256
		local seq = if yawBytes == 1 then high else last
		local gaitName = gaits[gait]
		if gaitName == nil then
			return nil, "gait_unknown"
		end
		local actionName: string? = nil
		if action ~= 0 then
			actionName = actions[action]
			if actionName == nil then
				return nil, "action_unknown"
			end
		elseif elapsed ~= 0 then
			return nil, "elapsed_without_action"
		end
		return table.freeze({
			gait = gaitName,
			action = actionName,
			elapsed = elapsed * elapsedStep,
			yaw = yaw / yawSteps * TURN,
			seq = seq,
		}),
			nil
	end

	local function changed(previous: Sample?, sample: Sample): boolean
		if previous == nil then
			return true
		end
		local current = quantize(sample)
		local before = quantize(previous)
		if current == nil or before == nil then
			return true
		end
		return current.gait ~= before.gait
			or current.action ~= before.action
			or current.elapsed ~= before.elapsed
			or current.yaw ~= before.yaw
	end

	return table.freeze({ size = size, encode = encode, decode = decode, changed = changed })
end

return table.freeze({
	SEQUENCE_MODULUS = SEQUENCE_MODULUS,
	STALE_WINDOW = STALE_WINDOW,
	codec = codec,
	newer = newer,
	following = following,
})
