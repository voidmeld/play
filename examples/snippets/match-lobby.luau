--!strict

local Match = require("@play/src/core/match")
local lobbies = Match.lobby.rules({ capacity = 4, minimum = 2, checkSeconds = 20, maximumIdLength = 32, teams = 2 })
local lobby = lobbies.empty()
lobby = assert(lobbies.join(lobby, "player-1"))
lobby = assert(lobbies.join(lobby, "player-2"))
lobby = assert(lobbies.begin(lobby, "player-1", 100))
local check = assert(lobby.check)
lobby = assert(lobbies.respond(lobby, "player-2", check.id, true, 104)).state
local outcome = lobbies.settle(lobby, 105).outcome
assert(outcome.status == "launched")
local teams = assert(outcome.launch.teams)
assert(teams[1][1] == "player-1" and teams[2][1] == "player-2")
lobby = assert(lobbies.clearLaunch(lobby, outcome.launch.checkId))
assert(lobbies.settle(lobby, 106).outcome.status == "idle")
assert(check.id == 1 and outcome.launch.checkId == 1 and outcome.launch.at == 104)
local late, reason = lobbies.respond(lobby, "player-2", check.id, true, 107)
assert(late == nil and reason == "CHECK_STALE")
lobby = assert(lobbies.begin(lobby, "player-1", 200))
assert(assert(lobby.check).id == 2 and lobby.sequence == 2 and lobby.launched == nil)
