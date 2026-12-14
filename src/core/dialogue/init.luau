--!strict

local Choice = require("./dialogue/choice")
local Conversation = require("./dialogue/conversation")
local Session = require("./dialogue/session")

export type ChoiceSender<P> = Choice.Sender<P>
export type ConversationPageKind = Conversation.PageKind
export type ConversationPage = Conversation.Page
export type ConversationRewardItem = Conversation.RewardItem
export type ConversationRewards = Conversation.Rewards
export type ConversationConversation = Conversation.Conversation
export type ConversationRequest = Conversation.Request
export type ConversationPoint = Conversation.Point
export type ConversationConfig = Conversation.Config
export type ConversationRules = Conversation.Rules
export type SessionToken = Session.Token
export type SessionRefusal = Session.Refusal
export type SessionChoice<O> = Session.Choice<O>
export type SessionSelection<O> = Session.Selection<O>
export type SessionConfig<A, S, O> = Session.Config<A, S, O>
export type SessionSessions<A, S, O> = Session.Sessions<A, S, O>

export type API = {
	read choice: typeof(Choice),
	read conversation: typeof(Conversation),
	read session: typeof(Session),
}

local api: API = {
	choice = Choice,
	conversation = Conversation,
	session = Session,
}

return table.freeze(api)
