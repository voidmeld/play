--!strict
--!native

local Route = require("./route")

export type Stop = { point: Route.Point, wait: number }
export type Sample = { point: Route.Point, index: number, resting: boolean }

local Circuit = {}

function Circuit.compile(stops: { Stop }, speed: number): (number) -> Sample
	assert(#stops > 0 and speed > 0 and speed < math.huge, "provide stops and a positive finite speed")
	local duration = 0
	local legs = {}
	for i, stop in stops do
		assert(stop.wait >= 0 and stop.wait < math.huge, "wait must be finite and nonnegative")
		local finish = stops[i % #stops + 1].point
		local start: Route.Point = { x = stop.point.x, z = stop.point.z }
		local path: { Route.Point } = { start, { x = finish.x, z = finish.z } }
		local departure = duration + stop.wait
		duration = departure + Route.length(path) / speed
		assert(duration < math.huge, "circuit duration must be finite")
		table.insert(legs, { departure = departure, arrival = duration, path = path })
	end
	return function(time: number): Sample
		assert(math.abs(time) < math.huge, "time must be finite")
		local phase = if duration > 0 then time % duration else 0
		for i, leg in legs do
			if phase < leg.arrival or duration == 0 then
				local resting = phase < leg.departure or duration == 0
				return {
					index = i,
					resting = resting,
					point = Route.pointAt(leg.path, if resting then 0 else (phase - leg.departure) * speed),
				}
			end
		end
		error("circuit phase outside duration")
	end
end

return table.freeze(Circuit)
