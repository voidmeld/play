--!strict

local Messaging = require("@play/src/roblox/messaging")
local Value = require("@play/src/kernel/value")

type Notice = { room: string }

local listeners: { [string]: { (unknown) -> () } } = {}
local warnings: { string } = {}
local online = true
local host: Messaging.Host<Notice> = {
	available = function(): boolean
		return online
	end,
	spawn = function(callback: () -> ())
		callback()
	end,
	publish = function(topic: string, payload: Notice)
		for _, receive in listeners[topic] or {} do
			receive(payload)
		end
	end,
	subscribe = function(topic: string, receive: (unknown) -> ()): () -> ()
		local list = listeners[topic] or {}
		listeners[topic] = list
		table.insert(list, receive)
		return function()
			table.remove(list, assert(table.find(list, receive)))
		end
	end,
	warn = function(stage: string, failure: string)
		table.insert(warnings, stage .. ":" .. failure)
	end,
}

local function decode(message: unknown): Notice?
	local raw = Value.raw(message)
	local room = if raw ~= nil then raw.room else nil
	return if type(room) == "string" then { room = room } else nil
end

local received: { string } = {}
local rooms = Messaging.bind(host, "rooms", decode)
local release = assert(rooms.subscribe(function(notice: Notice)
	table.insert(received, notice.room)
end))
rooms.publish({ room = "hall" })
assert(#received == 1 and received[1] == "hall")
release()
rooms.publish({ room = "vault" })
assert(#received == 1)

for _, receive in listeners.rooms do
	receive("malformed")
end
assert(#received == 1 and #warnings == 0)

online = false
rooms.publish({ room = "cellar" })
assert(rooms.subscribe(function(_notice: Notice) end) == nil)
assert(#warnings == 2 and warnings[1] == "publish:messaging_unavailable")
assert(warnings[2] == "subscribe:messaging_unavailable" and #received == 1)
