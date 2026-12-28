--!strict
--!native

local Pose = require("./pose")

export type Fade = { weights: { [string]: number } }
export type Track = {
	read clip: Pose.Clip,
	read position: number,
	read weight: number,
	read joints: { read [string]: boolean }?,
}
export type Layer = { read pose: Pose.Pose, read weight: number }
export type Request = { read base: { Track }, read overlays: { Track }?, read layers: { Layer }? }

local Blend = {}

function Blend.smooth(u: number): number
	local x = math.clamp(u, 0, 1)
	return x * x * (3 - 2 * x)
end

function Blend.approach(current: number, target: number, dt: number, seconds: number): number
	return if seconds <= 0 then target else target + (current - target) * math.exp(-math.max(dt, 0) / seconds)
end

function Blend.ramp(current: number, target: number, dt: number, seconds: number): number
	local step = if seconds <= 0 then math.huge else math.max(dt, 0) / seconds
	return if target > current then math.min(target, current + step) else math.max(target, current - step)
end

function Blend.envelope(elapsed: number, attack: number, release: number): number
	if elapsed < 0 or elapsed >= attack + release then
		return 0
	end
	return if elapsed < attack then Blend.smooth(elapsed / attack) else 1 - Blend.smooth((elapsed - attack) / release)
end

function Blend.new(name: string): Fade
	return { weights = { [name] = 1 } }
end

function Blend.fade(state: Fade, target: string, dt: number, seconds: number): { [string]: number }
	local weights = state.weights
	local before = weights[target] or 0
	local after = Blend.ramp(before, 1, dt, seconds)
	local scale = if after >= 1 then 0 else (1 - after) / (1 - before)
	for name, weight in weights do
		if name ~= target then
			weights[name] = if scale > 0 then weight * scale else nil
		end
	end
	weights[target] = after
	return weights
end

function Blend.accumulate(layers: { Layer }): Pose.Pose
	local out: Pose.Pose = {}
	for _, layer in layers do
		if layer.weight ~= 0 then
			for name, joint in layer.pose do
				local total = out[name]
				if total == nil then
					total = { 0, 0, 0, 0, 0, 0 }
					out[name] = total
				end
				for axis = 1, 6 do
					total[axis] += (joint[axis] or 0) * layer.weight
				end
			end
		end
	end
	return out
end

local function covers(track: Track, name: string): boolean
	return track.joints == nil or track.joints[name] == true
end

function Blend.solve(request: Request): Pose.Transforms
	local out: Pose.Transforms = {}
	local sampled: { { transforms: Pose.Transforms, weight: number } } = {}
	local names: { [string]: boolean } = {}
	for _, track in request.base do
		if track.weight > 0 then
			local transforms: Pose.Transforms = {}
			for name, transform in Pose.sample(track.clip, track.position) do
				if covers(track, name) then
					transforms[name] = transform
					names[name] = true
				end
			end
			table.insert(sampled, { transforms = transforms, weight = track.weight })
		end
	end
	for name in names do
		local total = 0
		local mixed = Pose.identity()
		for _, entry in sampled do
			total += entry.weight
			mixed = Pose.interpolate(mixed, entry.transforms[name] or Pose.identity(), entry.weight / total)
		end
		out[name] = mixed
	end
	for _, track in request.overlays or {} do
		local weight = math.clamp(track.weight, 0, 1)
		if weight > 0 then
			for name, transform in Pose.sample(track.clip, track.position) do
				if covers(track, name) then
					out[name] = Pose.interpolate(out[name] or Pose.identity(), transform, weight)
				end
			end
		end
	end
	for name, joint in Blend.accumulate(request.layers or {}) do
		out[name] = Pose.multiply(out[name] or Pose.identity(), Pose.transform(joint))
	end
	return out
end

return table.freeze(Blend)
