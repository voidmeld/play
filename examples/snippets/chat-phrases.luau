--!strict

local Chat = require("@play/src/core/chat")
local phrases = Chat.phrases.rules({
	maximumPhrases = 8,
	maximumLength = 32,
	phrases = {
		{ id = "hello", text = "phrase.hello" },
		{ id = "push", text = "phrase.push", channels = { "team" } },
	},
})
local budget = { capacity = 1, refillPerSec = 1 }
local admitted, _, bucket = phrases.admit(nil, budget, 10, "push", "team")
local _, wrongChannel = phrases.admit(bucket, budget, 10, "push", "lobby")
local _, limited = phrases.admit(bucket, budget, 10, "hello", "lobby")
assert(admitted ~= nil and admitted.text == "phrase.push" and admitted.channel == "team")
assert(wrongChannel == "channel_not_allowed" and limited == "rate_limited")
assert(bucket ~= nil and bucket.tokens == 0)
assert(not Chat.channels.consume(bucket, budget, 10))
assert(#phrases.catalog() == 2 and phrases.catalog("lobby")[1].id == "hello")
local _, malformed, same = phrases.admit(bucket, budget, 10, "hello", string.rep("c", 33))
assert(malformed == "channel_invalid" and same == bucket and table.isfrozen(admitted))

local audiences = Chat.channels.audiences({
	team = { audience = "party", sameRealm = true, selfDelivery = true },
	lobby = { audience = "realm", sameRealm = true, selfDelivery = true },
})
assert(audiences.rule("team") ~= nil and audiences.rule("spectators") == nil)
assert(table.concat(audiences.names(), ",") == "lobby,team")
local history = table.freeze({ "one", "two", "three" })
local kept, dropped = Chat.channels.keep(history, 2)
assert(#history == 3 and kept[1] == "two" and dropped[1] == "one")
