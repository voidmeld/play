--!strict

local Sheet = require("./stats/sheet")

export type SheetValues = Sheet.Values
export type SheetEquipment = Sheet.Equipment
export type SheetContribution = Sheet.Contribution
export type SheetResolver = Sheet.Resolver
export type SheetTerm = Sheet.Term
export type SheetFormula = Sheet.Formula
export type SheetTier = Sheet.Tier
export type SheetHealth = Sheet.Health
export type SheetArmor = Sheet.Armor
export type SheetChanceInputs = Sheet.ChanceInputs
export type SheetConfig = Sheet.Config
export type SheetSheet = Sheet.Sheet
export type SheetRules = Sheet.Rules

export type API = {
	read sheet: typeof(Sheet),
}

local api: API = {
	sheet = Sheet,
}

return table.freeze(api)
