--!strict

local Chat = require("@play/src/roblox/chat")

type Channel = { name: string, open: boolean, members: { number }, destroyed: boolean }

local general: Channel = { name = "general", open = true, members = {}, destroyed = false }
local trade: Channel = { name = "trade", open = false, members = {}, destroyed = false }
local legacy: Channel = { name = "legacy", open = true, members = {}, destroyed = false }
local channels = { general, trade }
local children = { general, trade, legacy }
local waits: { number } = {}
local queries = 0

local function nameOf(channel: Channel): string
	return channel.name
end
local function addUser(channel: Channel, userId: number): boolean
	if channel.open then
		table.insert(channel.members, userId)
	end
	return channel.open
end
local function canChat(): boolean
	queries += 1
	if queries == 1 then
		error("unavailable", 0)
	end
	return true
end
local function waitFor(seconds: number)
	table.insert(waits, seconds)
end
local function canWhisper(_requester: number, targets: { number }): { number }
	local allowed: { number } = {}
	for _, target in targets do
		if target == 8 then
			table.insert(allowed, target)
		end
	end
	return allowed
end
local function isChannel(_channel: Channel): boolean
	return true
end
local function keep(name: string): boolean
	return name ~= "legacy"
end
local function destroy(channel: Channel)
	channel.destroyed = true
end

local permission = Chat.permission(canChat, waitFor, false, 7, 3, 0.5)
assert(permission == "allowed")
local refusals = Chat.seat(channels, 7, nameOf, addUser)
assert(#refusals == 1 and refusals[1] == "trade:chat_off_or_absent")
assert(Chat.directAllowed(canWhisper, 7, 8) and not Chat.directAllowed(canWhisper, 7, 9))
local removed = Chat.removeForeign(children, nameOf, isChannel, keep, destroy)
assert(#removed == 1 and removed[1] == "legacy")

assert(queries == 2 and #waits == 1 and waits[1] == 0.5)
assert(general.members[1] == 7 and #trade.members == 0)
assert(legacy.destroyed and not general.destroyed and not trade.destroyed)
