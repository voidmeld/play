--!strict
--!native

export type Vector = { number }
export type Matrix = { number }
export type Pose = { [string]: { number } }
export type Transforms = { [string]: Matrix }
export type Motor = { read parent: string, read child: string, read c0: Matrix, read c1: Matrix }
export type Rig = { read root: string, read motors: { read [string]: Motor } }
export type Frame = { read time: number, read pose: Pose, read marker: string? }
export type Clip = { read frames: { Frame }, read easing: ("Linear" | "Cubic")?, read looped: boolean? }
export type Chain = { read first: string, read second: string, read last: string }
export type Reach = { read joints: Transforms, read frames: Transforms }

local EPSILON = 1e-6
local Pose = {}

local function identity(): Matrix
	return { 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1 }
end
Pose.identity = identity

local function point(m: Matrix, v: Vector): Vector
	return {
		m[1] + m[4] * v[1] + m[5] * v[2] + m[6] * v[3],
		m[2] + m[7] * v[1] + m[8] * v[2] + m[9] * v[3],
		m[3] + m[10] * v[1] + m[11] * v[2] + m[12] * v[3],
	}
end
Pose.point = point

local function multiply(a: Matrix, b: Matrix): Matrix
	local out: Matrix = point(a, b)
	for row = 4, 10, 3 do
		for column = 0, 2 do
			out[row + column] = a[row] * b[4 + column] + a[row + 1] * b[7 + column] + a[row + 2] * b[10 + column]
		end
	end
	return out
end
Pose.multiply = multiply

local function inverse(m: Matrix): Matrix
	local out: Matrix = { 0, 0, 0, m[4], m[7], m[10], m[5], m[8], m[11], m[6], m[9], m[12] }
	local p = point(out, { -m[1], -m[2], -m[3] })
	out[1], out[2], out[3] = p[1], p[2], p[3]
	return out
end
Pose.inverse = inverse

function Pose.transform(joint: { number }): Matrix
	local x, y, z = math.rad(joint[1]), math.rad(joint[2]), math.rad(joint[3])
	local cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
	return {
		joint[4] or 0,
		joint[5] or 0,
		joint[6] or 0,
		cy * cz,
		-cy * sz,
		sy,
		cx * sz + sx * sy * cz,
		cx * cz - sx * sy * sz,
		-sx * cy,
		sx * sz - cx * sy * cz,
		sx * cz + cx * sy * sz,
		cx * cy,
	}
end

function Pose.joint(m: Matrix): { number }
	local y = math.asin(math.clamp(m[6], -1, 1))
	local steep = math.abs(math.cos(y)) <= EPSILON
	local x = if steep then math.atan2(m[7], m[8]) else math.atan2(-m[9], m[12])
	local z = if steep then 0 else math.atan2(-m[5], m[4])
	return { math.deg(x), math.deg(y), math.deg(z), m[1], m[2], m[3] }
end

local function quaternion(m: Matrix): { number }
	local trace = m[4] + m[8] + m[12]
	if trace > 0 then
		local s = math.sqrt(trace + 1) * 2
		return { (m[11] - m[9]) / s, (m[6] - m[10]) / s, (m[7] - m[5]) / s, s / 4 }
	end
	local i = if m[4] > m[8] and m[4] > m[12] then 0 elseif m[8] > m[12] then 1 else 2
	local j, k = (i + 1) % 3, (i + 2) % 3
	local s = math.sqrt(1 + m[4 + i * 4] - m[4 + j * 4] - m[4 + k * 4]) * 2
	local q = { 0, 0, 0, (m[4 + k * 3 + j] - m[4 + j * 3 + k]) / s }
	q[i + 1] = s / 4
	q[j + 1] = (m[4 + j * 3 + i] + m[4 + i * 3 + j]) / s
	q[k + 1] = (m[4 + k * 3 + i] + m[4 + i * 3 + k]) / s
	return q
end

local function interpolate(a: Matrix, b: Matrix, u: number): Matrix
	local qa, qb = quaternion(a), quaternion(b)
	local dot = qa[1] * qb[1] + qa[2] * qb[2] + qa[3] * qb[3] + qa[4] * qb[4]
	local sign = if dot < 0 then -1 else 1
	dot *= sign
	local wa, wb = 1 - u, u
	if dot < 0.9995 then
		local angle = math.acos(math.clamp(dot, -1, 1))
		wa, wb = math.sin((1 - u) * angle) / math.sin(angle), math.sin(u * angle) / math.sin(angle)
	end
	wb *= sign
	local x, y = qa[1] * wa + qb[1] * wb, qa[2] * wa + qb[2] * wb
	local z, w = qa[3] * wa + qb[3] * wb, qa[4] * wa + qb[4] * wb
	local norm = math.sqrt(x * x + y * y + z * z + w * w)
	x, y, z, w = x / norm, y / norm, z / norm, w / norm
	return {
		a[1] + (b[1] - a[1]) * u,
		a[2] + (b[2] - a[2]) * u,
		a[3] + (b[3] - a[3]) * u,
		1 - 2 * (y * y + z * z),
		2 * (x * y - z * w),
		2 * (x * z + y * w),
		2 * (x * y + z * w),
		1 - 2 * (x * x + z * z),
		2 * (y * z - x * w),
		2 * (x * z - y * w),
		2 * (y * z + x * w),
		1 - 2 * (x * x + y * y),
	}
end
Pose.interpolate = interpolate

function Pose.duration(clip: Clip): number
	local frames = clip.frames
	assert(#frames > 0 and frames[1].time == 0, "motion_clip_starts_at_zero")
	for index = 2, #frames do
		assert(frames[index].time > frames[index - 1].time, "motion_clip_times_must_rise")
	end
	return frames[#frames].time
end

function Pose.sample(clip: Clip, at: number): Transforms
	local frames = clip.frames
	local count = #frames
	assert(count > 0, "motion_clip_needs_a_frame")
	local ending = frames[count].time
	local time = if clip.looped and ending > 0 then at % ending else math.clamp(at, 0, ending)
	local a, b = frames[count], frames[count]
	for index = 2, count do
		if time <= frames[index].time then
			a, b = frames[index - 1], frames[index]
			break
		end
	end
	local u = if b.time > a.time then math.clamp((time - a.time) / (b.time - a.time), 0, 1) else 0
	if clip.easing ~= "Linear" then
		u = if u < 0.5 then 4 * u ^ 3 else 1 - (2 - 2 * u) ^ 3 / 2
	end
	local out: Transforms = {}
	for name, joint in a.pose do
		local other = b.pose[name]
		out[name] = interpolate(Pose.transform(joint), if other ~= nil then Pose.transform(other) else identity(), u)
	end
	for name, joint in b.pose do
		if a.pose[name] == nil then
			out[name] = interpolate(identity(), Pose.transform(joint), u)
		end
	end
	return out
end

function Pose.forward(rig: Rig, transforms: Transforms): Transforms
	local drivers: { [string]: string } = {}
	for name, motor in rig.motors do
		assert(motor.child ~= rig.root and drivers[motor.child] == nil, "motion_rig_part_driven_twice")
		drivers[motor.child] = name
	end
	local out: Transforms = { [rig.root] = identity() }
	local resolving: { [string]: boolean } = {}
	local function resolve(part: string): Matrix
		local known = out[part]
		if known ~= nil then
			return known
		end
		local name = drivers[part]
		assert(name ~= nil, "motion_rig_part_without_motor")
		assert(not resolving[part], "motion_rig_cycle")
		resolving[part] = true
		local motor = rig.motors[name]
		local frame = multiply(resolve(motor.parent), motor.c0)
		local transform = transforms[name]
		if transform ~= nil then
			frame = multiply(frame, transform)
		end
		frame = multiply(frame, inverse(motor.c1))
		out[part] = frame
		return frame
	end
	for part in drivers do
		resolve(part)
	end
	return out
end

local function subtract(a: Vector, b: Vector): Vector
	return { a[1] - b[1], a[2] - b[2], a[3] - b[3] }
end

local function along(origin: Vector, direction: Vector, distance: number): Vector
	return {
		origin[1] + direction[1] * distance,
		origin[2] + direction[2] * distance,
		origin[3] + direction[3] * distance,
	}
end

local function dot(a: Vector, b: Vector): number
	return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

local function unit(a: Vector): Vector?
	local length = math.sqrt(dot(a, a))
	return if length > EPSILON then { a[1] / length, a[2] / length, a[3] / length } else nil
end

local function align(a: Vector, b: Vector): Matrix
	local c = math.clamp(dot(a, b), -1, 1)
	if c < -1 + EPSILON then
		local other: Vector = if math.abs(a[1]) < 0.9 then { 1, 0, 0 } else { 0, 1, 0 }
		local n = assert(unit(along(other, a, -dot(other, a))))
		local x, y, z = n[1], n[2], n[3]
		return {
			0,
			0,
			0,
			2 * x * x - 1,
			2 * x * y,
			2 * x * z,
			2 * x * y,
			2 * y * y - 1,
			2 * y * z,
			2 * x * z,
			2 * y * z,
			2 * z * z - 1,
		}
	end
	local x, y, z = a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]
	local f = 1 / (1 + c)
	return {
		0,
		0,
		0,
		c + x * x * f,
		x * y * f - z,
		x * z * f + y,
		x * y * f + z,
		c + y * y * f,
		y * z * f - x,
		x * z * f - y,
		y * z * f + x,
		c + z * z * f,
	}
end

function Pose.reach(rig: Rig, frames: Transforms, chain: Chain, target: Matrix, pole: Vector): (Reach?, string?)
	local a, b, c = rig.motors[chain.first], rig.motors[chain.second], rig.motors[chain.last]
	assert(a ~= nil and b ~= nil and c ~= nil, "motion_chain_unknown_joint")
	assert(a.child == b.parent and b.child == c.parent, "motion_chain_not_connected")
	local parent = frames[a.parent]
	assert(parent ~= nil, "motion_chain_unknown_parent")
	local start, finish = point(parent, a.c0), point(target, c.c1)
	local delta = subtract(finish, start)
	local distance = math.sqrt(dot(delta, delta))
	local upper, lower = subtract(b.c0, a.c1), subtract(c.c0, b.c1)
	local l1, l2 = math.sqrt(dot(upper, upper)), math.sqrt(dot(lower, lower))
	local direction, upperBone, lowerBone = unit(delta), unit(upper), unit(lower)
	if
		direction == nil
		or upperBone == nil
		or lowerBone == nil
		or not (distance > math.abs(l1 - l2) and distance < l1 + l2)
	then
		return nil, "target_unreachable"
	end
	local bend = unit(along(pole, direction, -dot(pole, direction)))
	if bend == nil then
		return nil, "pole_invalid"
	end
	local reach = (l1 * l1 - l2 * l2 + distance * distance) / (2 * distance)
	local middle = along(along(start, direction, reach), bend, math.sqrt(math.max(0, l1 * l1 - reach * reach)))
	local function limb(origin: Vector, tip: Vector, bone: Vector, anchor: Matrix): Matrix
		local frame = align(bone, assert(unit(subtract(tip, origin))))
		local offset = subtract(origin, point(frame, anchor))
		frame[1], frame[2], frame[3] = offset[1], offset[2], offset[3]
		return frame
	end
	local first, second = limb(start, middle, upperBone, a.c1), limb(middle, finish, lowerBone, b.c1)
	local function between(from: Matrix, motor: Motor, to: Matrix): Matrix
		return multiply(multiply(inverse(multiply(from, motor.c0)), to), motor.c1)
	end
	return {
		joints = {
			[chain.first] = between(parent, a, first),
			[chain.second] = between(first, b, second),
			[chain.last] = between(second, c, target),
		},
		frames = { [a.child] = first, [b.child] = second, [c.child] = table.clone(target) },
	},
		nil
end

return table.freeze(Pose)
