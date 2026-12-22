--!strict

local Payload = require("@play/src/core/net/payload")
local RemoteAdmission = require("@play/src/roblox/remote-admission")

type Player = { userId: number }
type Host = {
	now: number,
	fire: { [string]: (Player, ...unknown) -> () },
	owned: { () -> () },
	notices: { string },
	refusals: { string },
	moves: { string },
}

local host: Host = { now = 0, fire = {}, owned = {}, notices = {}, refusals = {}, moves = {} }
local first: Player = { userId = 1 }
local second: Player = { userId = 2 }

local admission = RemoteAdmission.new({
	clock = function(): number
		return host.now
	end,
	keyFor = function(player: Player): string
		return tostring(player.userId)
	end,
	budget = function(_channel: string)
		return { capacity = 4, refillPerSec = 2 }
	end,
	payload = { bounds = { maxArguments = 1, maxEntries = 8, maxDepth = 2, maxString = 16, maxKey = 16 } },
	maxChannels = 4,
	maxHandlers = 4,
	maxKeys = 64,
	maxText = 32,
	refusalWindow = 1,
	connect = function(event: string, callback: (Player, ...unknown) -> ()): () -> ()
		host.fire[event] = callback
		return function()
			host.fire[event] = nil
		end
	end,
	own = function(release: () -> ())
		table.insert(host.owned, release)
	end,
	notify = function(channel: string, player: Player, reason: string)
		table.insert(host.notices, channel .. ":" .. player.userId .. ":" .. reason)
	end,
})

local function move(player: Player, args: Payload.Arguments)
	table.insert(host.moves, player.userId .. ":" .. tostring(args[1]))
end
local release = admission.serve("move", "move", move, {
	lane = { capacity = 2, refillPerSec = 1 },
	refused = function(player: Player, reason: string)
		table.insert(host.refusals, player.userId .. ":" .. reason)
	end,
})
for _ = 1, 3 do
	host.fire.move(first, "north")
end
local passed = admission.receive("move", second, "south")
local malformed = admission.receive("move", second, "south", "extra")
admission.forget(tostring(first.userId))

assert(#host.moves == 3 and host.moves[1] == "1:north" and host.moves[3] == "2:south")
assert(passed.accepted == 1 and passed.refused == 0 and passed.reason == nil)
assert(malformed.accepted == 0 and malformed.refused == 1 and malformed.reason == "payload_invalid")
assert(#host.refusals == 2 and host.refusals[1] == "1:lane_limited" and host.refusals[2] == "2:payload_invalid")
assert(#host.notices == 2 and host.notices[1] == "move:1:lane_limited")

host.fire.move(first, "north")
host.fire.move(first, "north")
host.fire.move(first, "north")
host.fire.move(first, "north")
assert(#host.moves == 5 and #host.refusals == 4 and #host.notices == 3)
host.now = 2
host.fire.move(first, "north")
host.fire.move(first, "north")
host.fire.move(first, "north")
assert(#host.moves == 7 and #host.notices == 4 and admission.served("move") == 1)

release()
release()
assert(host.fire.move == nil and admission.served("move") == 0)
assert(admission.receive("move", first, "north").reason == "channel_missing")
admission.dispose()
