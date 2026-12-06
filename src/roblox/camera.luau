--!strict

export type Spring = { position: number, velocity: number }
export type Obstruction = {
	anchored: boolean,
	transparency: number,
	collidable: boolean,
	structural: boolean,
	actor: boolean,
	effect: boolean,
}
export type Tuning = {
	MIN_ZOOM: number,
	MAX_ZOOM: number,
	CLASSIC_MIN_ZOOM: number,
	CLASSIC_MAX_ZOOM: number,
	SHOULDER_RIGHT: number,
	SHOULDER_UP: number,
	BASE_FOV: number,
	MAX_FOV_WIDEN: number,
	SPRINT_SPEED_RATIO: number,
	STRUCTURE_ALPHA: number,
	OBSTRUCTION_OMEGA: number,
	OBSTRUCTION_PADDING: number,
	SPRINT_LEAD: number,
	SPRINT_SPAN: number,
}

local Module = {}

export type Subject = { right: number, up: number, forward: number, radius: number }

function Module.fitDistance(subjects: { Subject }, aspect: number, verticalFov: number, coverage: number): number
	assert(aspect > 0 and verticalFov > 0 and verticalFov < 180 and coverage > 0 and coverage <= 1)
	local vertical = math.tan(math.rad(verticalFov) / 2) * coverage
	local horizontal = vertical * aspect
	local distance = 0
	for _, subject in subjects do
		assert(subject.radius >= 0)
		local across = (math.abs(subject.right) + subject.radius * math.sqrt(1 + horizontal * horizontal)) / horizontal
		local above = (math.abs(subject.up) + subject.radius * math.sqrt(1 + vertical * vertical)) / vertical
		distance = math.max(distance, math.max(across, above) - subject.forward)
	end
	return distance
end

function Module.chooseFit<T>(pitches: { number }, yaws: { number }, observe: (number, number) -> (T, number, number)): T?
	local best: T? = nil
	local fraction = 0
	for _, pitch in pitches do
		for _, yaw in yaws do
			local pose, clear, requested = observe(pitch, yaw)
			assert(requested > 0 and clear >= 0)
			if clear >= requested then
				return pose
			end
			if clear / requested > fraction then
				best, fraction = pose, clear / requested
			end
		end
	end
	return best
end

Module.ENCOUNTER_YAWS = table.freeze({ 45, 75, 30 })
Module.ENCOUNTER_FALLBACK = 165

function Module.encounterYaws(side: number, preferred: { number }?, fallback: (number | false)?): { number }
	local sign = if side < 0 then -1 else 1
	local yaws: { number } = {}
	for _, yaw in preferred or Module.ENCOUNTER_YAWS do
		assert(yaw >= 0 and yaw <= 180)
		table.insert(yaws, yaw * sign)
		if yaw ~= 0 and yaw ~= 180 then
			table.insert(yaws, -yaw * sign)
		end
	end
	local last = if fallback == nil then Module.ENCOUNTER_FALLBACK else fallback
	if last ~= false then
		assert(last >= 0 and last <= 180)
		table.insert(yaws, last * sign)
	end
	return yaws
end

function Module.create(tuning: Tuning)
	local Camera = {}
	function Camera.zoomLimits(classic: boolean): (number, number)
		if classic then
			return tuning.CLASSIC_MIN_ZOOM, tuning.CLASSIC_MAX_ZOOM
		end
		return tuning.MIN_ZOOM, tuning.MAX_ZOOM
	end

	function Camera.isCameraStructure(part: Obstruction): boolean
		return part.anchored
			and part.transparency < tuning.STRUCTURE_ALPHA
			and not part.actor
			and not part.effect
			and (part.collidable or part.structural)
	end

	function Camera.smoothObstruction(previous: number, limit: number, dt: number): number
		return math.min(
			limit,
			previous + (limit - previous) * (1 - math.exp(-tuning.OBSTRUCTION_OMEGA * math.max(0, dt)))
		)
	end

	function Camera.obstructedDistance(distance: number, hitDistance: number?): number
		if hitDistance == nil then
			return distance
		end
		return math.clamp(hitDistance - tuning.OBSTRUCTION_PADDING, 0, distance)
	end

	function Camera.newSpring(position: number): Spring
		return { position = position, velocity = 0 }
	end

	function Camera.springStep(spring: Spring, target: number, omega: number, dt: number): Spring
		if dt <= 0 then
			return spring
		end
		local offset = spring.position - target
		local decay = math.exp(-omega * dt)
		local carry = spring.velocity + omega * offset
		return {
			position = target + (offset + carry * dt) * decay,
			velocity = (spring.velocity - carry * omega * dt) * decay,
		}
	end

	function Camera.shoulderOffset(blend: number): (number, number)
		local t = math.clamp(blend, 0, 1)
		return tuning.SHOULDER_RIGHT * t, tuning.SHOULDER_UP * t
	end

	function Camera.sprintWiden(speed: number, walkSpeed: number, autoRun: boolean): number
		if autoRun then
			return tuning.MAX_FOV_WIDEN
		end
		if walkSpeed <= 0 then
			return 0
		end
		local ratio = speed / walkSpeed
		local t = math.clamp((ratio - tuning.SPRINT_SPEED_RATIO + tuning.SPRINT_LEAD) / tuning.SPRINT_SPAN, 0, 1)
		return tuning.MAX_FOV_WIDEN * t
	end

	function Camera.fovTarget(widen: number): number
		return tuning.BASE_FOV + math.clamp(widen, 0, tuning.MAX_FOV_WIDEN)
	end

	function Camera.yields(cameraIsCustom: boolean, scriptedStateActive: boolean, classic: boolean): boolean
		return classic or scriptedStateActive or not cameraIsCustom
	end

	return table.freeze(Camera)
end

return table.freeze(Module)
