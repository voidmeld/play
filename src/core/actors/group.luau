--!strict
--!native

local Route = require("./route")

local Group = {}

export type Policy<T> = (group: T, elapsed: number) -> ()

function Group.update<T>(group: T, elapsed: number, policies: { Policy<T> })
	for _, policy in policies do
		policy(group, elapsed)
	end
end

function Group.advance(
	path: { Route.Point },
	distance: number,
	speed: number,
	elapsed: number
): (number, Route.Point, Route.Point)
	local nextDistance = math.clamp(distance + speed * math.max(0, elapsed), 0, Route.length(path))
	return nextDistance, Route.pointAt(path, nextDistance), Route.headingAt(path, nextDistance)
end

function Group.slot(anchor: Route.Point, heading: Route.Point, forward: number, lateral: number): Route.Point
	return {
		x = anchor.x + heading.x * forward - heading.z * lateral,
		z = anchor.z + heading.z * forward + heading.x * lateral,
	}
end

return table.freeze(Group)
