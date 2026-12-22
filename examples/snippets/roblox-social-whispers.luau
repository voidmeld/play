--!strict

local Whispers = require("@play/src/roblox/social-whispers")

type Host = { realms: { [number]: string }, names: { [number]: string }, channels: number, closed: { string } }

local host: Host =
	{ realms = { "hall", "hall", "yard" }, names = { "player-1", "player-2" }, channels = 0, closed = {} }

local function openChannel(_actorUserId: number, _targetUserId: number): (string?, string?)
	host.channels += 1
	return "direct-" .. host.channels, nil
end
local function closeChannel(channelName: string)
	table.insert(host.closed, channelName)
end
local function realmFor(userId: number): string?
	return host.realms[userId]
end
local function nameFor(userId: number): string?
	return host.names[userId]
end

local whispers = Whispers.configure({
	pairName = function(first: number, second: number): string
		return math.min(first, second) .. ":" .. math.max(first, second)
	end,
	memberFallback = function(userId: number): string
		return "player-" .. userId
	end,
}).create({ openWhisper = openChannel, closeWhisper = closeChannel, realmFor = realmFor }, nameFor)
local opened = whispers.open(1, 2)
local absent = whispers.open(1, 3)
local listed = whispers.projection(2)
local affected = whispers.close(1)

assert(opened.ok and opened.channelName == "direct-1")
assert(not absent.ok and absent.reason == "direct_chat_target_absent" and host.channels == 1)
assert(#listed == 1 and listed[1].userId == 1 and listed[1].displayName == "player-1")
assert(listed[1].channelName == "direct-1")
assert(#affected == 1 and affected[1] == 2 and host.closed[1] == "direct-1")
assert(#whispers.projection(2) == 0)

local reopened = whispers.open(2, 1)
local repeated = whispers.open(1, 2)
assert(reopened.channelName == "direct-2" and repeated.channelName == "direct-2" and host.channels == 2)
