--!strict

local Whispers = require("@play/src/roblox/social-whispers")

type Host = {
	realms: { [number]: string },
	names: { [number]: string },
	asked: number,
	blocked: boolean,
	closed: { string },
}

local host: Host = {
	realms = { "hall", "hall", "yard" },
	names = { "player-1", "player-2" },
	asked = 0,
	blocked = false,
	closed = {},
}

local function openChannel(actorUserId: number, targetUserId: number): (string?, string?)
	host.asked += 1
	if host.blocked then
		return nil, "direct_chat_blocked"
	end
	return "direct-" .. math.min(actorUserId, targetUserId) .. "-" .. math.max(actorUserId, targetUserId), nil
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

assert(opened.ok and opened.channelName == "direct-1-2")
assert(not absent.ok and absent.reason == "direct_chat_target_absent" and host.asked == 1)
assert(#listed == 1 and listed[1].userId == 1 and listed[1].displayName == "player-1")
assert(listed[1].channelName == "direct-1-2")
assert(#affected == 1 and affected[1] == 2 and host.closed[1] == "direct-1-2")
assert(#whispers.projection(2) == 0)

local reopened = whispers.open(2, 1)
local repeated = whispers.open(1, 2)
assert(reopened.channelName == "direct-1-2" and repeated.channelName == "direct-1-2" and host.asked == 3)
host.blocked = true
local refused = whispers.open(1, 2)
assert(not refused.ok and refused.reason == "direct_chat_blocked" and host.closed[2] == "direct-1-2")
assert(#whispers.projection(1) == 0 and #whispers.projection(2) == 0)
host.blocked = false
assert(whispers.open(2, 1).ok and #whispers.projection(1) == 1 and #host.closed == 2)
