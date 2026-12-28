--!strict

local Contact = require("./combat/contact")
local Hits = require("./combat/hits")
local Targeting = require("./combat/targeting")

export type HitsStream = Hits.Stream
export type HitsRoll = Hits.Roll
export type HitsMiss = Hits.Miss
export type HitsSkill = Hits.Skill
export type HitsCrit = Hits.Crit
export type HitsConfig = Hits.Config
export type HitsStrikeKeys = Hits.StrikeKeys
export type HitsStrike = Hits.Strike
export type HitsStrikeOutcome = Hits.StrikeOutcome
export type HitsStrikeResult = Hits.StrikeResult
export type HitsDefendKeys = Hits.DefendKeys
export type HitsDefend = Hits.Defend
export type HitsDefendOutcome = Hits.DefendOutcome
export type HitsDefendResult = Hits.DefendResult
export type HitsRules = Hits.Rules
export type TargetingConfig = Targeting.Config
export type TargetingSource = Targeting.Source
export type TargetingSubject = Targeting.Subject
export type TargetingRefusal = Targeting.Refusal
export type TargetingCandidate = Targeting.Candidate
export type TargetingTap = Targeting.Tap
export type TargetingCycle = Targeting.Cycle
export type TargetingPick = Targeting.Pick
export type TargetingStanding = Targeting.Standing
export type TargetingTrack = Targeting.Track
export type TargetingRules = Targeting.Rules

export type API = { read contact: typeof(Contact), read hits: typeof(Hits), read targeting: typeof(Targeting) }
local api: API = { contact = Contact, hits = Hits, targeting = Targeting }
return table.freeze(api)
