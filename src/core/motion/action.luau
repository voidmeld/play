--!strict
--!native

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

local function position(timing: Timing, elapsed: number, marks: Marks): (number, number)
	if elapsed < timing.anticipation then
		local speed = marks.contact / math.max(timing.anticipation, EPSILON)
		return elapsed * speed, speed
	end
	local after = elapsed - timing.anticipation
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

return table.freeze({ phase = phase, position = position })
