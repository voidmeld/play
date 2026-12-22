--!strict

local Prompts = require("@play/src/roblox/world-prompts")

local shown: { [string]: Prompts.View } = {}
local opened: { string } = {}
local bound: { [string]: (boolean) -> () } = {}
local actor: Prompts.Actor = { position = { x = 0, y = 0, z = 0 }, look = { x = 1, y = 0, z = 0 } }
local host: Prompts.Host = {
	actor = function(): Prompts.Actor?
		return actor
	end,
	clock = function(): number
		return 0
	end,
	show = function(id: string, view: Prompts.View)
		shown[id] = view
	end,
	hide = function(id: string)
		shown[id] = nil
	end,
	bind = function(action: string, callback: (boolean) -> ()): () -> ()
		bound[action] = callback
		return function()
			bound[action] = nil
		end
	end,
}

local function cratePosition(): Prompts.Point?
	return { x = 4, y = 0, z = 0 }
end
local crate: Prompts.Reach = { position = cratePosition, range = 6 }
local prompts = Prompts.create({ action = "interact", margin = 1, host = host })
local unregister = prompts.register({
	id = "crate",
	position = crate.position,
	range = crate.range,
	facing = math.rad(60),
	label = "open_crate",
	onTrigger = function(id: string)
		table.insert(opened, id)
	end,
})
local winner = prompts.update()
local outcome = prompts.trigger()
prompts.release()

assert(winner == "crate" and outcome == "triggered" and opened[1] == "crate")
assert(shown.crate.label == "open_crate" and shown.crate.action == "interact")
bound.interact(true)
bound.interact(false)
assert(#opened == 2)
local tolerance = 1
assert(Prompts.reach(actor.position, crate, tolerance))
assert(not Prompts.reach({ x = -4, y = 0, z = 0 }, crate, tolerance))
assert(not Prompts.reach(actor.position, crate, -tolerance))
assert(Prompts.facing(actor, assert(crate.position()), math.rad(60)))
actor = { position = { x = 0, y = 0, z = 0 }, look = { x = -1, y = 0, z = 0 } }
local stale, why = prompts.trigger()
assert(stale == nil and why == "not_facing" and #opened == 2)
assert(prompts.update() == nil and shown.crate == nil)
local refused, reason = prompts.trigger()
assert(refused == nil and reason == "no_winner")
unregister()
prompts.dispose()
assert(bound.interact == nil)
