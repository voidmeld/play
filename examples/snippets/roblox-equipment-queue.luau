--!strict

local Queue = require("@play/src/roblox/equipment-queue")

local threads: { thread } = {}
local applied: { string } = {}
local fences: { boolean } = {}
local warnings: { string } = {}
local bodies: { [string]: string } = { ["player-1"] = "body-b" }

local function spawn(body: () -> ())
	local thread = coroutine.create(body)
	table.insert(threads, thread)
	assert(coroutine.resume(thread))
end
local function resume()
	for _, thread in threads do
		if coroutine.status(thread) == "suspended" then
			assert(coroutine.resume(thread))
		end
	end
end
local function perform(_player: string, character: string, fence: () -> boolean)
	coroutine.yield()
	table.insert(fences, fence())
	if fence() then
		table.insert(applied, character)
	end
end

local function active(): boolean
	return true
end
local function current(player: string, character: string): boolean
	return bodies[player] == character
end
local function warn(message: string)
	table.insert(warnings, message)
end

local queue = Queue.create({ spawn = spawn, active = active, current = current, perform = perform, warn = warn })
queue.request("player-1", "body-a")
queue.request("player-1", "body-b")
assert(queue.running("player-1") and queue.generation("player-1") == 2)

resume()
assert(#fences == 1 and fences[1] == false and #applied == 0)
resume()
assert(#fences == 2 and fences[2] == true and applied[1] == "body-b")
assert(not queue.running("player-1") and #warnings == 0)
queue.request("player-1", "body-b")
queue.invalidate("player-1")
resume()
assert(#applied == 1 and queue.generation("player-1") == 4)
queue.forget("player-1")
assert(queue.generation("player-1") == nil)
queue.dispose()
