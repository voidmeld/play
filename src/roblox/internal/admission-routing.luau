--!strict

local Ops = require("./account-ops")
local Routing = require("../../core/identity/routing")
local Types = require("./admission-types")
local Value = require("../../kernel/value")

type Route = Types.Route
export type Recovery = {
	read characterId: string,
	read destinationId: string,
	read routeId: string,
	read fence: number,
}

local function counted(...: Routing.Policy?): (number, Routing.Policy?)
	local policy = ...
	return select("#", ...), policy
end

local function project<P, F>(host: Types.NativePorts<P, F>): Routing.Policy?
	local projectPolicy, content = host.routing.projectPolicy, host.routingContent
	local source = {
		binding = content.binding,
		budget = content.budget,
		handoff = content.handoff,
		refusals = content.refusals,
		unroutedChannels = content.unroutedChannels,
		destinations = host.catalog.destinations,
	}
	local ok, count, policy = pcall(function()
		return counted(projectPolicy(source))
	end)
	return if ok
			and count == 1
			and Ops.plain(policy)
			and type(policy) == "table"
			and table.isfrozen(policy)
		then policy
		else nil
end

local function refusalReason(decision: unknown): unknown
	if not Ops.plain(decision) then
		return nil
	end
	local fields = assert(Value.raw(decision))
	return if Ops.plain(fields.refusal) then assert(Value.raw(fields.refusal)).reason else fields.reason
end

local function resolver<P, F>(host: Types.NativePorts<P, F>, policy: Routing.Policy, idLimit: number)
	local binding = policy.binding

	local function text(value: unknown): boolean
		return Value.opaque(value, idLimit) ~= nil
	end

	local function arrived(
		subjectId: number,
		recovery: Recovery?,
		joinData: unknown,
		boundRouteId: string?,
		nowUnix: number
	): Route?
		local routed: boolean, route: Route? = true, nil
		if recovery ~= nil then
			route = {
				userId = subjectId,
				characterId = recovery.characterId,
				destinationId = recovery.destinationId,
				routeId = recovery.routeId,
				sourcePlaceId = nil,
				fence = recovery.fence,
			}
		else
			routed, route = pcall(host.route.arrive, joinData, {
				userId = subjectId,
				sourceUniverseId = binding.universeId,
				sourcePlaceId = binding.sourcePlaceId,
				destinationPlaceId = host.placeId,
				boundRouteId = boundRouteId or false,
				nowUnix = nowUnix,
			})
		end
		if (not routed or type(route) ~= "table") and host.warAdmission ~= nil then
			local restored, recovered = pcall(host.warAdmission.reconnect, subjectId)
			if restored and type(recovered) == "table" then
				return recovered
			end
		end
		return if routed and type(route) == "table" then route else nil
	end

	return function(
		need: Ops.Need,
		subjectId: number,
		recovery: Recovery?,
		joinData: unknown,
		boundRouteId: string?,
		nowUnix: number
	): (Route, Routing.Route)
		local route = need(arrived(subjectId, recovery, joinData, boundRouteId, nowUnix), "route_shape_invalid")
		local shaped = route.userId == subjectId
			and text(route.characterId)
			and text(route.destinationId)
			and text(route.routeId)
			and Ops.whole(route.fence, 1)
		need(if shaped then true else nil, "route_shape_invalid")
		local decided, decision = pcall(host.routing.accept, policy, {
			channel = binding.channel,
			universeId = binding.universeId,
			placeId = host.placeId,
			sourceUniverseId = binding.universeId,
			sourcePlaceId = if Ops.whole(route.sourcePlaceId, 1) then route.sourcePlaceId else binding.sourcePlaceId,
			destinationId = route.destinationId,
			characterId = route.characterId,
		})
		local accepted = decided and Ops.plain(decision) and decision.outcome == "accepted"
		local granted = if accepted and Ops.plain(decision.route) then decision.route else nil
		if granted == nil then
			need(nil, Ops.detailed("routing_refused", refusalReason(decision)))
		end
		return route, assert(granted)
	end
end

return table.freeze({ project = project, resolver = resolver })
