--!strict

local Chat = require("../../src/core/chat")
local Match = require("../../src/core/match")

local lobbies = Match.lobby.rules({ capacity = 4, minimum = 2, checkSeconds = 20, maximumIdLength = 32, teams = 2 })
local phrases = Chat.phrases.rules({
	maximumPhrases = 8,
	maximumLength = 32,
	phrases = {
		{ id = "hello", text = "phrase.hello", category = "greeting" },
		{ id = "ready", text = "phrase.ready", category = "lobby", channels = { "lobby" } },
		{ id = "push", text = "phrase.push", category = "tactics", channels = { "team" } },
	},
})
local budget: Chat.ChannelsBudget = { capacity = 2, refillPerSec = 0.5 }

local function seat(state: Match.LobbyState, memberId: string): Match.LobbyState
	return assert(lobbies.join(state, memberId))
end

local function answer(state: Match.LobbyState, memberId: string, checkId: string, now: number): Match.LobbyStep
	return assert(lobbies.respond(state, memberId, checkId, true, now))
end

local lobby = lobbies.empty()
for _, memberId in { "player-1", "player-2", "player-3", "player-4" } do
	lobby = seat(lobby, memberId)
end
assert(lobby.host == "player-1" and #lobby.members == 4)
local crowded, full = lobbies.join(lobby, "player-5")
assert(crowded == nil and full == "lobby_full")

lobby = assert(lobbies.leave(lobby, "player-1"))
assert(lobby.host == "player-2" and table.concat(lobby.members, ",") == "player-2,player-3,player-4")
local usurped, forbidden = lobbies.begin(lobby, "player-3", "check-1", 100)
assert(usurped == nil and forbidden == "not_host")

lobby = assert(lobbies.begin(lobby, "player-2", "check-1", 100))
lobby = answer(lobby, "player-3", "check-1", 105).state
local waiting = lobbies.settle(lobby, 119).outcome
assert(waiting.status == "waiting" and table.concat(waiting.pending, ",") == "player-4")
local expired = lobbies.settle(lobby, 120)
local lapse = expired.outcome
assert(lapse.status == "expired" and lapse.checkId == "check-1" and table.concat(lapse.idle, ",") == "player-4")
lobby = expired.state
assert(lobby.check == nil and lobby.launched == nil and lobby.ready["player-4"] == false)

lobby = seat(lobby, "player-5")
lobby = assert(lobbies.begin(lobby, "player-2", "check-2", 130))
local stale, staleReason = lobbies.respond(lobby, "player-4", "check-1", true, 131)
assert(stale == nil and staleReason == "check_stale")
for _, memberId in { "player-3", "player-4", "player-5" } do
	lobby = answer(lobby, memberId, "check-2", 132).state
end
local start = lobbies.settle(lobby, 133).outcome
assert(start.status == "launched" and start.launch.checkId == "check-2" and start.launch.at == 132)
local teams = assert(start.launch.teams)
assert(table.concat(teams[1], ",") == "player-2,player-4" and table.concat(teams[2], ",") == "player-3,player-5")
local replay = answer(lobby, "player-5", "check-2", 400).outcome
assert(replay.status == "launched" and replay.launch == start.launch)
local again, reused = lobbies.begin(lobby, "player-2", "check-2", 400)
assert(again == nil and reused == "check_reused")

local buckets: { [string]: Chat.ChannelsBucket } = {}
local function say(memberId: string, phraseId: string, channel: string, now: number): (string?, string?)
	local admitted, reason, bucket = phrases.admit(buckets[memberId], budget, now, phraseId, channel)
	if bucket ~= nil then
		buckets[memberId] = bucket
	end
	return if admitted ~= nil then admitted.text else nil, reason
end

local menu: { string } = {}
for _, phrase in phrases.catalog("lobby") do
	table.insert(menu, phrase.id)
end
assert(table.concat(menu, ",") == "hello,ready")
assert(say("player-2", "hello", "lobby", 140) == "phrase.hello")
assert(say("player-3", "ready", "lobby", 140) == "phrase.ready")
assert(select(2, say("player-3", "push", "lobby", 140)) == "channel_not_allowed")
assert(select(2, say("player-3", "cheer", "lobby", 140)) == "phrase_unknown")
local typed, afterText = Chat.channels.consume(buckets["player-3"], budget, 141)
buckets["player-3"] = afterText
assert(typed and afterText.tokens == 0.5)
assert(select(2, say("player-3", "push", "team", 141)) == "rate_limited")
assert(say("player-3", "push", "team", 142) == "phrase.push")

print("Casual lobby: host succession, an expired ready check, a two-team launch and budgeted quick phrases passed")
