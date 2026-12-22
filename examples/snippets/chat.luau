--!strict

local Chat = require("@play/src/core/chat")

local function member(id: number, realm: string, group: string): Chat.ChannelsMember
	return { id = id, realm = realm, party = group, guild = group, warband = group }
end
local speaker, ally, stranger =
	member(1, "realm-a", "group-a"), member(2, "realm-a", "group-a"), member(3, "realm-a", "group-b")

local channels = Chat.channels
local scope, text = channels.parse("/p regroup at the gate", { p = "party", w = "whisper" })
assert(scope == "party" and text == "regroup at the gate")
local party: Chat.ChannelsRule = { audience = "party", sameRealm = true, selfDelivery = true }
assert(channels.allows(party, speaker, ally, false))
assert(not channels.allows(party, speaker, stranger, true))
local budget: Chat.ChannelsBudget = { capacity = 1, refillPerSec = 0.5 }
local sent, bucket = channels.consume(nil, budget, 10)
local again, drained = channels.consume(bucket, budget, 10)
assert(sent and not again and drained.tokens == 0)
assert((channels.consume(drained, budget, 12)))

assert(channels.allows(party, speaker, speaker, false))
local whisper: Chat.ChannelsRule = { audience = "whisper", sameRealm = false, selfDelivery = false }
assert(channels.allows(whisper, speaker, stranger, false, { 1, 3 }))
assert(not channels.allows(whisper, speaker, ally, true, { 1, 3 }))
local say: Chat.ChannelsRule = { audience = "say", sameRealm = true, selfDelivery = false }
assert(channels.allows(say, speaker, stranger, true) and not channels.allows(say, speaker, stranger, false))
local unknown, raw = channels.parse("/dance now", { p = "party" })
assert(unknown == nil and raw == "/dance now")
assert(channels.pairName("pair_", 9, 4) == "pair_4_9" and channels.pairName("pair_", 4, 9) == "pair_4_9")
local lines = { 1, 2, 3, 4 }
local dropped = channels.trim(lines, 2)
assert(#dropped == 2 and dropped[1] == 1 and #lines == 2 and lines[1] == 3)
local recent = channels.window({ 1, 2, 3, 4, 5 }, 4, 2, function(line: number): number
	return line
end)
assert(#recent == 3 and recent[1] == 2 and recent[3] == 4)

local audiences = Chat.channels.audiences({
	team = { audience = "party", sameRealm = true, selfDelivery = true },
	lobby = { audience = "realm", sameRealm = true, selfDelivery = true },
})
assert(audiences.rule("team") ~= nil and audiences.rule("spectators") == nil)
assert(table.concat(audiences.names(), ",") == "lobby,team")
local history = { "one", "two", "three" }
local removed = Chat.channels.trim(history, 2)
assert(#history == 2 and history[1] == "two" and removed[1] == "one")
