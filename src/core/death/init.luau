--!strict

local Debt = require("./death/debt")
local Places = require("./death/places")
local Release = require("./death/release")
local Revive = require("./death/revive")

export type DebtConfig = Debt.Config
export type DebtDebt = Debt.Debt
export type PlacesOffset = Places.Offset
export type PlacesPoint = Places.Point
export type PlacesPlace = Places.Place
export type PlacesPost = Places.Post
export type PlacesBeacon = Places.Beacon
export type PlacesOffer = Places.Offer
export type PlacesRefusal = Places.Refusal
export type PlacesConfig = Places.Config
export type PlacesPlaces = Places.Places
export type ReleasePoint = Release.Point
export type ReleaseChoice = Release.Choice
export type ReleaseDebtAction = Release.DebtAction
export type ReleasePoints = Release.Points
export type ReleaseOutcome = Release.Outcome
export type ReleaseResetState = Release.ResetState
export type ReleaseConfig = Release.Config
export type ReleaseRelease = Release.Release
export type RevivePoint = Revive.Point
export type ReviveAlly = Revive.Ally
export type ReviveRefusal = Revive.Refusal
export type ReviveWindow = Revive.Window
export type ReviveClaim = Revive.Claim
export type ReviveConfig = Revive.Config
export type ReviveRevive = Revive.Revive

export type API = {
	read debt: typeof(Debt),
	read places: typeof(Places),
	read release: typeof(Release),
	read revive: typeof(Revive),
}

local api: API = {
	debt = Debt,
	places = Places,
	release = Release,
	revive = Revive,
}

return table.freeze(api)
