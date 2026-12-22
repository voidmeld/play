--!strict

local Contact = require("./combat/contact")
local Hits = require("./combat/hits")

export type ContactIdentity = Contact.Identity
export type ContactPlan<P> = Contact.Plan<P>
export type ContactState<P> = Contact.State<P>
export type ContactStatus = Contact.Status
export type ContactTransition<P> = Contact.Transition<P>
export type ContactConfig<P> = Contact.Config<P>
export type ContactAPI<P> = Contact.API<P>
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

export type API = { read contact: typeof(Contact), read hits: typeof(Hits) }
local api: API = { contact = Contact, hits = Hits }
return table.freeze(api)
