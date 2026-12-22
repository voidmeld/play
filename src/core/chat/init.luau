--!strict

local Channels = require("./chat/channels")
local Phrases = require("./chat/phrases")

export type ChannelsMember = Channels.Member
export type ChannelsAudience = Channels.Audience
export type ChannelsRule = Channels.Rule
export type ChannelsAudiences = Channels.Audiences
export type ChannelsBucket = Channels.Bucket
export type ChannelsBudget = Channels.Budget
export type PhrasesPhrase = Phrases.Phrase
export type PhrasesConfig = Phrases.Config
export type PhrasesAdmitted = Phrases.Admitted
export type PhrasesRefusal = Phrases.Refusal
export type PhrasesAPI = Phrases.API

export type API = {
	read channels: typeof(Channels),
	read phrases: typeof(Phrases),
}

local api: API = {
	channels = Channels,
	phrases = Phrases,
}

return table.freeze(api)
