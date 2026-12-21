--!strict

local Contexts = require("@play/src/roblox/input-contexts")

type Node = { name: string, kind: string, children: { [string]: Node } }

local jump: Node = { name = "Jump", kind = "action", children = {} }
local world: Node = { name = "World", kind = "context", children = { Jump = jump } }
local root: Node = { name = "Input", kind = "folder", children = { World = world } }
local now = 0
local adoptedNames: { string } = {}
local surfaces: Contexts.Surfaces = {
	template = function(folder: string, name: string): unknown?
		return if folder == "Contexts" then name else nil
	end,
	existing = function(name: string): unknown?
		return if name == "Menu" then name else nil
	end,
	adopt = function(_template: unknown, name: string): unknown?
		table.insert(adoptedNames, name)
		return name
	end,
}
local plan: { Contexts.Template } = { { folder = "Contexts", name = "World" }, { folder = "Contexts", name = "Menu" } }
local phases = { mounted = "ready", refused = "blocked" }

local host = {
	find = function(node: Node, name: string): Node?
		return node.children[name]
	end,
	wait = function(node: Node, name: string, _seconds: number): Node?
		return node.children[name]
	end,
	clock = function(): number
		return now
	end,
	isContext = function(node: Node): boolean
		return node.kind == "context"
	end,
	asAction = function(node: Node): Node?
		return if node.kind == "action" then node else nil
	end,
	name = function(node: Node): string
		return node.name
	end,
	minimumWait = 0.25,
}

local mounted = Contexts.mount(plan, surfaces, phases)
assert(mounted.phase == "ready" and #mounted.names == 2)
local input = Contexts.create(host)
local context = input.context(root, { "World" }, { "Jump" }, 5)
assert(context == world)
local action = input.action(context, "Jump")
assert(action == jump)

assert(#adoptedNames == 1 and adoptedNames[1] == "World" and mounted.reason == nil)
local refused = Contexts.mount({ { folder = "Elsewhere", name = "Shop" } }, surfaces, phases)
assert(refused.phase == "blocked" and refused.reason == "template_missing:Shop" and #refused.names == 0)
assert(Contexts.mount(plan, nil, phases).reason == "surfaces_invalid")
assert(not pcall(input.action, context, "Dodge"))
assert(not pcall(input.context, root, { "Menu" }, {}, 5))
