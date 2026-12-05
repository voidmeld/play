--!strict

local Aggro = require("./actors/aggro")
local Circuit = require("./actors/circuit")
local Engagement = require("./actors/engagement")
local Group = require("./actors/group")
local Leash = require("./actors/leash")
local Respawn = require("./actors/respawn")
local Route = require("./actors/route")

export type AggroPoint = Aggro.Point
export type AggroAlert = Aggro.Alert
export type AggroCurve = Aggro.Curve
export type AggroConfig = Aggro.Config
export type AggroView<T> = Aggro.View<T>
export type AggroRules = Aggro.Rules
export type LeashPoint = Leash.Point
export type LeashPursuit = Leash.Pursuit
export type LeashWatch = Leash.Watch
export type LeashVerdict = Leash.Verdict
export type LeashConfig = Leash.Config
export type LeashRules = Leash.Rules
export type RespawnConfig = Respawn.Config
export type RespawnGrace = Respawn.Grace
export type RespawnRules = Respawn.Rules

export type CircuitStop = Circuit.Stop
export type CircuitSample = Circuit.Sample
export type GroupPolicy<T> = Group.Policy<T>
export type EngagementFighter = Engagement.Fighter
export type EngagementPolicy<T> = Engagement.Policy<T>

export type RoutePoint = Route.Point
export type RouteAvoid = Route.Avoid
export type RouteRoads = Route.Roads

export type API = {
	read circuit: typeof(Circuit),
	read group: typeof(Group),
	read engagement: typeof(Engagement),
	read route: typeof(Route),
	read aggro: typeof(Aggro),
	read leash: typeof(Leash),
	read respawn: typeof(Respawn),
}

local api: API = {
	circuit = Circuit,
	group = Group,
	engagement = Engagement,
	route = Route,
	aggro = Aggro,
	leash = Leash,
	respawn = Respawn,
}

return table.freeze(api)
