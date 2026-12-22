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
local audiences = Chat.channels.audiences({
	lobby = { audience = "realm", sameRealm = true, selfDelivery = true },
	team = { audience = "party", sameRealm = true, selfDelivery = true },
})
local budget: Chat.ChannelsBudget = { capacity = 2, refillPerSec = 0.5 }

local function seat(state: Match.LobbyState, memberId: string): Match.LobbyState
	return assert(lobbies.join(state, memberId))
end

local function open(state: Match.LobbyState, hostId: string, now: number): (Match.LobbyState, number)
	local opened = assert(lobbies.begin(state, hostId, now))
	return opened, assert(opened.check).id
end

local function answer(state: Match.LobbyState, memberId: string, checkId: number, now: number): Match.LobbyStep
	return assert(lobbies.respond(state, memberId, checkId, true, now))
end

local lobby = lobbies.empty()
for _, memberId in { "player-1", "player-2", "player-3", "player-4" } do
	lobby = seat(lobby, memberId)
end
assert(lobby.host == "player-1" and #lobby.members == 4)
local crowded, full = lobbies.join(lobby, "player-5")
assert(crowded == nil and full == "FULL")

lobby = assert(lobbies.leave(lobby, "player-1"))
assert(lobby.host == "player-2" and table.concat(lobby.members, ",") == "player-2,player-3,player-4")
local usurped, forbidden = lobbies.begin(lobby, "player-3", 100)
assert(usurped == nil and forbidden == "NOT_HOST")

local first: number
lobby, first = open(lobby, "player-2", 100)
lobby = answer(lobby, "player-3", first, 105).state
local waiting = lobbies.settle(lobby, 119).outcome
assert(waiting.status == "waiting" and table.concat(waiting.pending, ",") == "player-4")
local expired = lobbies.settle(lobby, 120)
local lapse = expired.outcome
assert(lapse.status == "expired" and lapse.checkId == first and table.concat(lapse.idle, ",") == "player-4")
lobby = expired.state
assert(lobby.check == nil and lobby.launched == nil and lobby.ready["player-4"] == false)

lobby = seat(lobby, "player-5")
local second: number
lobby, second = open(lobby, "player-2", 130)
assert(first == 1 and second == 2)
local stale, staleReason = lobbies.respond(lobby, "player-4", first, true, 131)
assert(stale == nil and staleReason == "CHECK_STALE")
lobby = answer(lobby, "player-3", second, 131).state
lobby = assert(lobbies.setReady(lobby, "player-3", false))
lobby = answer(lobby, "player-4", second, 132).state
local held = answer(lobby, "player-5", second, 132)
local withdrawn = held.outcome
assert(withdrawn.status == "waiting" and table.concat(withdrawn.pending, ",") == "player-3")
lobby = answer(held.state, "player-3", second, 133).state

local matches: { Match.LobbyLaunch } = {}
for poll = 134, 136 do
	local step = lobbies.settle(lobby, poll)
	local polled = step.outcome
	lobby = step.state
	if polled.status == "launched" then
		local replay = answer(lobby, "player-5", second, poll).outcome
		assert(replay.status == "launched" and replay.launch == polled.launch)
		local again, pending = lobbies.begin(lobby, "player-2", poll)
		assert(again == nil and pending == "LAUNCH_PENDING")
		table.insert(matches, polled.launch)
		lobby = assert(lobbies.clearLaunch(lobby, polled.launch.checkId))
	end
end
assert(#matches == 1 and matches[1].checkId == second and matches[1].at == 133)
local teams = assert(matches[1].teams)
assert(table.concat(teams[1], ",") == "player-2,player-4" and table.concat(teams[2], ",") == "player-3,player-5")
assert(lobbies.settle(lobby, 137).outcome.status == "idle")
local third: number
lobby, third = open(lobby, "player-2", 140)
assert(third == 3 and lobby.launched == nil)

local buckets: { [string]: Chat.ChannelsBucket } = {}
local function say(memberId: string, phraseId: string, channel: string, now: number): (string?, string?)
	if audiences.rule(channel) == nil then
		return nil, "channel_unknown"
	end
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
assert(select(2, say("player-3", "hello", "spectators", 140)) == "channel_unknown")
local typed, afterText = Chat.channels.consume(buckets["player-3"], budget, 141)
buckets["player-3"] = afterText
assert(typed and afterText.tokens == 0.5)
assert(select(2, say("player-3", "push", "team", 141)) == "rate_limited")
assert(say("player-3", "push", "team", 142) == "phrase.push")

local function listener(id: number, team: number): Chat.ChannelsMember
	return { id = id, realm = "lobby-1", party = "team-" .. team, guild = nil, warband = nil }
end
local speaker, teammate, opponent = listener(3, 2), listener(5, 2), listener(2, 1)
assert(audiences.allows("team", speaker, teammate, false) and not audiences.allows("team", speaker, opponent, false))
assert(audiences.allows("lobby", speaker, opponent, false) and table.concat(audiences.names(), ",") == "lobby,team")

print(
	"Casual lobby: host succession, an expired ready check, a withdrawn accept, one two-team launch cleared by the host and budgeted quick phrases on declared channels passed"
)
