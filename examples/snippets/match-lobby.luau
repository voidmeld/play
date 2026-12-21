--!strict

local Match = require("@play/src/core/match")
local lobbies = Match.lobby.rules({ capacity = 4, minimum = 2, checkSeconds = 20, maximumIdLength = 32, teams = 2 })
local lobby = lobbies.empty()
lobby = assert(lobbies.join(lobby, "player-1"))
lobby = assert(lobbies.join(lobby, "player-2"))
lobby = assert(lobbies.begin(lobby, "player-1", "check-1", 100))
local step = assert(lobbies.respond(lobby, "player-2", "check-1", true, 104))
local outcome = step.outcome
assert(outcome.status == "launched")
local teams = assert(outcome.launch.teams)
assert(teams[1][1] == "player-1" and teams[2][1] == "player-2")
assert(lobbies.settle(step.state, 500).outcome.status == "launched")
local reopened, reason = lobbies.begin(step.state, "player-1", "check-1", 500)
assert(reopened == nil and reason == "check_reused")
assert(lobby.launched == nil and step.state.check == nil)
