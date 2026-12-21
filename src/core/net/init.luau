--!strict

local Messages = require("./net/messages")
local Payload = require("./net/payload")
local RateLimit = require("./net/rate-limit")

export type RateLimitConfig = RateLimit.Config
export type RateLimitBucket = RateLimit.Bucket
export type RateLimitKeyedState = RateLimit.KeyedState
export type PayloadBounds = Payload.Bounds
export type PayloadArguments = Payload.Arguments
export type PayloadConfig = Payload.Config
export type MessagesDirection = Messages.Direction
export type MessagesSide = Messages.Side
export type MessagesWire = Messages.Wire
export type MessagesDefinition = Messages.Definition
export type MessagesOptions = Messages.Options
export type MessagesDescription = Messages.Description
export type MessagesPacket = Messages.Packet
export type MessagesMessage = Messages.Message
export type MessagesRegistry = Messages.Registry

export type API = {
	read rate_limit: typeof(RateLimit),
	read payload: typeof(Payload),
	read messages: typeof(Messages),
}

local api: API = {
	rate_limit = RateLimit,
	payload = Payload,
	messages = Messages,
}

return table.freeze(api)
