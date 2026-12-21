--!strict

local Markers = require("@play/src/roblox/contact-markers")

local stampId: string? = "strike"
local stampAt: number? = 1
local started: ((string) -> ())? = nil
local markers: { [string]: () -> () } = {}
local released = 0
local landed: { string } = {}
local host: Markers.Host<string, string> = {
	stamp = function(_character: string): (string?, number?)
		return stampId, stampAt
	end,
	listen = function(_character: string, callback: (string) -> ()): () -> ()
		started = callback
		return function()
			released += 1
		end
	end,
	marker = function(track: string, callback: () -> ()): () -> ()
		markers[track] = callback
		return function()
			released += 1
		end
	end,
	admit = function(_character: string, track: string, _id: string, _at: number): boolean
		return track == "swing"
	end,
}

local contacts = Markers.create(host)
local release = contacts.watch("actor-a")
assert(started)("swing")
local cancel = contacts.onContact("actor-a", "strike", 1, function()
	table.insert(landed, "strike@1")
end, true)
assert(contacts.confirmed("actor-a", "strike", 1) and #landed == 0)
markers.swing()
assert(#landed == 1 and landed[1] == "strike@1")

markers.swing()
cancel()
assert(#landed == 1)
stampAt = 2
contacts.onContact("actor-a", "strike", 2, function()
	table.insert(landed, "strike@2")
end)
markers.swing()
assert(#landed == 1)
contacts.retrigger("actor-a", "swing", stampId, stampAt)
markers.swing()
assert(#landed == 2 and landed[2] == "strike@2" and not contacts.confirmed("actor-a", "strike", 2))
assert(released == 0)
release()
release()
assert(released == 2 and not contacts.confirmed("actor-a", "strike", 1))
