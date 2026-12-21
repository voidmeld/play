--!strict

local RemoteEvents = require("@play/src/roblox/remote-events")

type Handler = (string, ...unknown) -> ()
type Host = {
	handlers: { [string]: { Handler } },
	fire: { [string]: (string, ...unknown) -> () },
	owned: { () -> () },
	connects: number,
	disconnects: number,
	seen: { string },
}

local host: Host = { handlers = {}, fire = {}, owned = {}, connects = 0, disconnects = 0, seen = {} }

local function register(name: string, handler: Handler, _options: boolean?): () -> ()
	local rows = host.handlers[name] or {}
	host.handlers[name] = rows
	table.insert(rows, handler)
	return function()
		local index = table.find(rows, handler)
		if index ~= nil then
			table.remove(rows, index)
		end
	end
end
local function served(name: string): number
	local rows = host.handlers[name]
	return if rows ~= nil then #rows else 0
end
local function connect(event: string, callback: (string, ...unknown) -> ()): () -> ()
	host.connects += 1
	host.fire[event] = callback
	return function()
		host.disconnects += 1
		host.fire[event] = nil
	end
end
local function receive(name: string, player: string, ...: unknown)
	for _, handler in table.clone(host.handlers[name] or {}) do
		handler(player, ...)
	end
end
local function own(release: () -> ())
	table.insert(host.owned, release)
end
local function greet(player: string, ...: unknown)
	table.insert(host.seen, "greet:" .. player)
end
local function count(player: string, ...: unknown)
	table.insert(host.seen, "count:" .. player .. ":" .. select("#", ...))
end

local transport = RemoteEvents.transport({
	register = register,
	served = served,
	connect = connect,
	receive = receive,
	own = own,
})
local releaseGreet = transport.serve("hello", "hello", greet, nil)
local releaseCount = transport.serve("hello", "hello", count, nil)
host.fire.hello("player-1", "wave")
releaseGreet()
host.fire.hello("player-2", "wave", "again")

assert(host.connects == 1 and #host.owned == 2)
assert(#host.seen == 3 and host.seen[1] == "greet:player-1" and host.seen[2] == "count:player-1:1")
assert(host.seen[3] == "count:player-2:2" and host.disconnects == 0)
releaseCount()
releaseCount()
releaseGreet()
assert(host.disconnects == 1 and host.fire.hello == nil and served("hello") == 0)
