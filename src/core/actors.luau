--!strict

local Aggro = require("./actors/aggro")
local Leash = require("./actors/leash")
local Respawn = require("./actors/respawn")
local Route = require("./actors/route")
local Warband = require("./actors/warband")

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

export type WarbandPoint = Warband.Point
export type WarbandStation = Warband.Station
export type WarbandGround = Warband.Ground
export type WarbandBandSpec = Warband.BandSpec
export type WarbandScout = Warband.Scout
export type WarbandSkirmish = Warband.Skirmish
export type WarbandFill = Warband.Fill
export type WarbandMend = Warband.Mend
export type WarbandBattle = Warband.Battle
export type WarbandFront = Warband.Front
export type WarbandLine = Warband.Line
export type WarbandReinforce = Warband.Reinforce
export type WarbandContent = Warband.Content
export type WarbandConfig = Warband.Config
export type WarbandAfter = Warband.After
export type WarbandResult = Warband.Result
export type WarbandClash = Warband.Clash
export type WarbandBandState = Warband.BandState
export type WarbandStates = Warband.States
export type WarbandPending = Warband.Pending
export type WarbandMob = Warband.Mob
export type WarbandStats = Warband.Stats
export type WarbandPerson = Warband.Person
export type WarbandBeacon = Warband.Beacon
export type WarbandSiegePad = Warband.SiegePad
export type WarbandSiegeEngine = Warband.SiegeEngine
export type WarbandSiege = Warband.Siege
export type WarbandView = Warband.View

export type RoutePoint = Route.Point
export type RouteStation = Route.Station
export type RouteStage = Route.Stage
export type RouteBuilt = Route.Built
export type RouteAvoid = Route.Avoid
export type RouteRoads = Route.Roads

export type API = {
	read warband: typeof(Warband),
	read route: typeof(Route),
	read aggro: typeof(Aggro),
	read leash: typeof(Leash),
	read respawn: typeof(Respawn),
}

local api: API = {
	warband = Warband,
	route = Route,
	aggro = Aggro,
	leash = Leash,
	respawn = Respawn,
}

return table.freeze(api)
