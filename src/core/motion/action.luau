--!strict

export type Timing = { anticipation: number, contact: number, recovery: number, hold: boolean? }
export type Phase = "anticipation" | "hold" | "contact" | "recovery" | "done"
export type Marks = { contact: number, recovery: number?, ending: number }

local EPSILON = 0.000001

local function phase(timing: Timing, elapsed: number, confirmed: number?, refused: boolean?): Phase
	if confirmed ~= nil then
		local starts = math.max(timing.anticipation, elapsed - confirmed)
		local into = elapsed - starts
		if into < 0 then
			return "anticipation"
		elseif into < timing.contact then
			return "contact"
		elseif into < timing.contact + timing.recovery then
			return "recovery"
		end
		return if timing.hold then "contact" else "done"
	end
	if refused then
		return if elapsed < timing.recovery then "recovery" else "done"
	end
	return if elapsed < timing.anticipation then "anticipation" else "hold"
end

local function approach(timing: Timing, elapsed: number, marks: Marks): (number, number)
	local speed = marks.contact / math.max(timing.anticipation, EPSILON)
	return elapsed * speed, speed
end

local function settled(timing: Timing, after: number, marks: Marks): (number, number)
	local recovery = marks.recovery
	if recovery == nil or recovery <= marks.contact or recovery >= marks.ending then
		local speed = (marks.ending - marks.contact) / math.max(timing.contact + timing.recovery, EPSILON)
		return math.min(marks.ending, marks.contact + after * speed), speed
	end
	if after < timing.contact then
		local speed = (recovery - marks.contact) / math.max(timing.contact, EPSILON)
		return marks.contact + after * speed, speed
	end
	local speed = (marks.ending - recovery) / math.max(timing.recovery, EPSILON)
	return math.min(marks.ending, recovery + (after - timing.contact) * speed), speed
end

local function position(timing: Timing, elapsed: number, marks: Marks): (number, number)
	if elapsed < timing.anticipation then
		return approach(timing, elapsed, marks)
	end
	return settled(timing, elapsed - timing.anticipation, marks)
end

local function waiting(timing: Timing, elapsed: number, marks: Marks): (number, number)
	if elapsed < timing.anticipation then
		return approach(timing, elapsed, marks)
	end
	return marks.contact, 0
end

local function outcomePosition(
	timing: Timing,
	elapsed: number,
	marks: Marks,
	confirmed: number?,
	refused: boolean?
): (number, number)
	if confirmed ~= nil then
		local into = elapsed - math.max(timing.anticipation, elapsed - confirmed)
		if into < 0 then
			return waiting(timing, elapsed, marks)
		end
		return settled(timing, into, marks)
	end
	if refused then
		return settled(timing, timing.contact + math.max(elapsed, 0), marks)
	end
	return waiting(timing, elapsed, marks)
end

local api: {
	read phase: (timing: Timing, elapsed: number, confirmed: number?, refused: boolean?) -> Phase,
	read position: (timing: Timing, elapsed: number, marks: Marks) -> (number, number),
	read outcomePosition: (
		timing: Timing,
		elapsed: number,
		marks: Marks,
		confirmed: number?,
		refused: boolean?
	) -> (number, number),
} =
	{ phase = phase, position = position, outcomePosition = outcomePosition }

return table.freeze(api)
