--!strict

local Bdd = require("@verify/src/bdd")
local Prompts = require("./world-prompts")
local Verify = require("@verify/src/core")

type Probe = {
	now: number,
	actor: Prompts.Actor?,
	calls: { string },
	fired: { string },
	holds: { string },
	bound: ((boolean) -> ())?,
	binds: number,
	unbinds: number,
}

local function point(x: number, z: number): Prompts.Point
	return { x = x, y = 0, z = z }
end

local function fixture(margin: number)
	local probe: Probe = {
		now = 0,
		actor = { position = point(0, 0), look = point(1, 0) },
		calls = {},
		fired = {},
		holds = {},
		bound = nil,
		binds = 0,
		unbinds = 0,
	}
	local prompts = Prompts.create({
		action = "interact",
		margin = margin,
		host = {
			actor = function(): Prompts.Actor?
				return probe.actor
			end,
			clock = function(): number
				return probe.now
			end,
			show = function(id: string, view: Prompts.View)
				table.insert(probe.calls, "show:" .. id .. ":" .. view.label .. ":" .. view.action)
			end,
			hide = function(id: string)
				table.insert(probe.calls, "hide:" .. id)
			end,
			bind = function(action: string, callback: (boolean) -> ()): () -> ()
				assert(action == "interact")
				probe.binds += 1
				probe.bound = callback
				return function()
					probe.unbinds += 1
					probe.bound = nil
				end
			end,
			hold = function(id: string, phase: Prompts.HoldPhase)
				table.insert(probe.holds, id .. ":" .. phase)
			end,
		},
	})
	local function prompt(id: string, x: number, z: number, range: number): Prompts.Prompt
		return {
			id = id,
			position = function(): Prompts.Point?
				return point(x, z)
			end,
			range = range,
			label = "use_" .. id,
			onTrigger = function(fired: string)
				table.insert(probe.fired, fired)
			end,
		}
	end
	return prompts, probe, prompt
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("world prompts", function()
		it("admits a prompt at its range boundary and drops it one step beyond", function()
			local prompts, probe, prompt = fixture(0)
			prompts.register(prompt("crate", 5, 0, 5))
			expect(prompts.update()):toBe("crate")
			probe.actor = { position = point(-0.01, 0), look = point(1, 0) }
			expect(prompts.update()):toBeNil()
			probe.actor = nil
			expect(prompts.update()):toBeNil()
			expect(probe.calls):toEqual({ "show:crate:use_crate:interact", "hide:crate" })
		end)

		it("requires the actor to look within the facing cone when one is configured", function()
			local prompts, probe, prompt = fixture(0)
			local lever = prompt("lever", 3, 3, 10)
			lever.facing = math.pi / 4
			prompts.register(lever)
			expect(prompts.update()):toBe("lever")
			probe.actor = { position = point(0, 0), look = point(1, -0.01) }
			expect(prompts.update()):toBeNil()
			probe.actor = { position = point(0, 0), look = point(0, 0) }
			expect(prompts.update()):toBeNil()
			probe.actor = { position = point(3, 3), look = point(-1, 0) }
			expect(prompts.update()):toBe("lever")
			local actor: Prompts.Actor = { position = point(0, 0), look = point(0, 2) }
			expect(Prompts.facing(actor, point(0, 9), 0)):toBe(true)
			expect(Prompts.facing(actor, point(1, 0), math.pi / 2)):toBe(true)
			expect(Prompts.facing(actor, point(1, -0.1), math.pi / 2)):toBe(false)
		end)

		it("widens the facing cone up to every direction and never narrows it past a half turn", function()
			local actor: Prompts.Actor = { position = point(0, 0), look = point(1, 0) }
			local behind = point(-4, 0)
			expect(Prompts.facing(actor, behind, math.pi * 0.75)):toBe(false)
			expect(Prompts.facing(actor, behind, math.pi)):toBe(true)
			expect(Prompts.facing(actor, behind, math.pi * 1.5)):toBe(true)
			expect(Prompts.facing(actor, behind, math.huge)):toBe(true)
			expect(Prompts.facing(actor, point(4, 0), -0.1)):toBe(false)
			expect(Prompts.facing(actor, point(4, 0), math.nan)):toBe(false)
			expect(Prompts.facing(actor, point(0, 0), -0.1)):toBe(false)
			local faint: Prompts.Actor = { position = point(0, 0), look = point(1e-12, 0) }
			expect(Prompts.facing(faint, point(4, 0), math.pi / 4)):toBe(false)
			expect(Prompts.facing(faint, point(4, 0), math.pi * 2)):toBe(false)
			local prompts, _, prompt = fixture(0)
			for _, angle in { math.pi + 0.001, math.pi * 1.5, -0.001, math.nan, math.huge } do
				local lever = prompt("lever", 3, 0, 10)
				lever.facing = angle
				expect(function()
					prompts.register(lever)
				end):toThrow("prompt_facing_invalid")
			end
			local around = prompt("around", -3, 0, 10)
			around.facing = math.pi
			prompts.register(around)
			expect(prompts.update()):toBe("around")
		end)

		it("prefers priority over distance, then distance, then id order", function()
			local prompts, _, prompt = fixture(0)
			local far = prompt("far", 8, 0, 10)
			far.priority = 2
			local removeFar = prompts.register(far)
			prompts.register(prompt("near", 2, 0, 10))
			local removeTieB = prompts.register(prompt("tie-b", 0, 4, 10))
			prompts.register(prompt("tie-a", 0, -4, 10))
			expect(prompts.update()):toBe("far")
			removeFar()
			expect(prompts.winner()):toBeNil()
			expect(prompts.update()):toBe("near")
			removeTieB()
			expect(prompts.update()):toBe("near")
		end)

		it("breaks an exact tie by id whatever the registration order", function()
			for _, order in { { "b", "a" }, { "a", "b" } } do
				local prompts, _, prompt = fixture(0)
				for _, id in order do
					prompts.register(prompt(id, if id == "a" then 3 else -3, 0, 10))
				end
				expect(prompts.update()):toBe("a")
			end
		end)

		it("keeps the winner inside the hysteresis margin and yields beyond it or to priority", function()
			local prompts, probe, prompt = fixture(1)
			prompts.register(prompt("left", -3, 0, 10))
			prompts.register(prompt("right", 3, 0, 10))
			probe.actor = { position = point(-0.2, 0), look = point(1, 0) }
			expect(prompts.update()):toBe("left")
			probe.actor = { position = point(0.4, 0), look = point(1, 0) }
			expect(prompts.update()):toBe("left")
			probe.actor = { position = point(0.5, 0), look = point(1, 0) }
			expect(prompts.update()):toBe("left")
			probe.actor = { position = point(0.6, 0), look = point(1, 0) }
			expect(prompts.update()):toBe("right")
			probe.actor = { position = point(0.2, 0), look = point(1, 0) }
			expect(prompts.update()):toBe("right")
			local urgent = prompt("urgent", 9, 0, 20)
			urgent.priority = 1
			prompts.register(urgent)
			expect(prompts.update()):toBe("urgent")
			expect(probe.calls):toEqual({
				"show:left:use_left:interact",
				"hide:left",
				"show:right:use_right:interact",
				"hide:right",
				"show:urgent:use_urgent:interact",
			})
		end)

		it("skips a disabled or unplaced prompt and returns to it once enabled", function()
			local prompts, _, prompt = fixture(0)
			local enabled = false
			local placed = true
			local door = prompt("door", 1, 0, 5)
			door.enabled = function(): boolean
				return enabled
			end
			door.position = function(): Prompts.Point?
				return if placed then point(1, 0) else nil
			end
			prompts.register(door)
			prompts.register(prompt("bench", 4, 0, 5))
			expect(prompts.update()):toBe("bench")
			enabled = true
			expect(prompts.update()):toBe("door")
			placed = false
			expect(prompts.update()):toBe("bench")
		end)

		it("fires once per press through the bound input and refuses without a winner", function()
			local prompts, probe, prompt = fixture(0)
			expect({ prompts.trigger() }):toEqual({ nil, "no_winner" })
			prompts.register(prompt("crate", 1, 0, 5))
			prompts.update()
			local bound = assert(probe.bound)
			bound(true)
			bound(true)
			expect({ prompts.trigger() }):toEqual({ nil, "already_pressed" })
			expect(probe.fired):toEqual({ "crate" })
			bound(false)
			expect(prompts.trigger()):toBe("triggered")
			expect(probe.fired):toEqual({ "crate", "crate" })
			expect(probe.holds):toEqual({})
		end)

		it("rechecks the winner when the press arrives and refuses a stale one with its reason", function()
			local prompts, probe, prompt = fixture(0)
			local enabled, placed = true, true
			local lever = prompt("lever", 3, 0, 5)
			lever.facing = math.pi / 4
			lever.holdSeconds = 2
			lever.enabled = function(): boolean
				return enabled
			end
			lever.position = function(): Prompts.Point?
				return if placed then point(3, 0) else nil
			end
			prompts.register(lever)
			expect(prompts.update()):toBe("lever")
			local bound = assert(probe.bound)
			probe.actor = { position = point(-2.01, 0), look = point(1, 0) }
			expect({ prompts.trigger() }):toEqual({ nil, "out_of_range" })
			probe.actor = { position = point(0, 0), look = point(-1, 0) }
			expect({ prompts.trigger() }):toEqual({ nil, "not_facing" })
			probe.actor = { position = point(0, 0), look = point(1, 0) }
			placed = false
			expect({ prompts.trigger() }):toEqual({ nil, "out_of_range" })
			placed = true
			enabled = false
			expect({ prompts.trigger() }):toEqual({ nil, "prompt_disabled" })
			bound(true)
			bound(false)
			enabled = true
			probe.actor = nil
			expect({ prompts.trigger() }):toEqual({ nil, "no_actor" })
			expect({ prompts.winner(), prompts.holding() }):toEqual({ "lever" })
			expect(probe.holds):toEqual({})
			expect(probe.calls):toEqual({ "show:lever:use_lever:interact" })
			probe.actor = { position = point(-2, 0), look = point(1, 0) }
			expect(prompts.trigger()):toBe("holding")
			probe.now = 2
			prompts.update()
			expect(probe.fired):toEqual({ "lever" })
		end)

		it("ignores an old unregister after its id is registered again", function()
			local prompts, probe, prompt = fixture(0)
			local removeOld = prompts.register(prompt("crate", 1, 0, 5))
			removeOld()
			local renewed = prompt("crate", 1, 0, 5)
			renewed.label = "use_renewed"
			local removeNew = prompts.register(renewed)
			expect(prompts.update()):toBe("crate")
			removeOld()
			expect(prompts.winner()):toBe("crate")
			expect(prompts.update()):toBe("crate")
			expect(prompts.trigger()):toBe("triggered")
			expect(probe.fired):toEqual({ "crate" })
			expect(probe.calls):toEqual({ "show:crate:use_renewed:interact" })
			removeNew()
			expect(prompts.update()):toBeNil()
			expect(probe.calls):toEqual({ "show:crate:use_renewed:interact", "hide:crate" })
		end)

		it("completes a hold after its seconds and cancels it on release", function()
			local prompts, probe, prompt = fixture(0)
			local chest = prompt("chest", 1, 0, 5)
			chest.holdSeconds = 2
			prompts.register(chest)
			prompts.update()
			expect(prompts.trigger()):toBe("holding")
			expect(prompts.holding()):toBe("chest")
			probe.now = 1.9
			prompts.update()
			expect(probe.fired):toEqual({})
			prompts.release()
			expect(prompts.holding()):toBeNil()
			probe.now = 5
			prompts.update()
			expect(probe.fired):toEqual({})
			expect(prompts.trigger()):toBe("holding")
			probe.now = 7
			prompts.update()
			expect(probe.fired):toEqual({ "chest" })
			probe.now = 20
			prompts.update()
			expect(probe.fired):toEqual({ "chest" })
			expect(probe.holds):toEqual({
				"chest:started",
				"chest:cancelled",
				"chest:started",
				"chest:completed",
			})
		end)

		it("cancels a hold when the winner leaves or is removed and waits for a new press", function()
			local prompts, probe, prompt = fixture(0)
			local chest = prompt("chest", 1, 0, 5)
			chest.holdSeconds = 2
			local remove = prompts.register(chest)
			prompts.update()
			prompts.trigger()
			probe.actor = { position = point(-10, 0), look = point(1, 0) }
			prompts.update()
			probe.actor = { position = point(0, 0), look = point(1, 0) }
			probe.now = 10
			expect(prompts.update()):toBe("chest")
			expect(probe.fired):toEqual({})
			expect({ prompts.trigger() }):toEqual({ nil, "already_pressed" })
			prompts.release()
			prompts.trigger()
			remove()
			remove()
			probe.now = 20
			expect(prompts.update()):toBeNil()
			expect(probe.fired):toEqual({})
			expect(probe.holds):toEqual({ "chest:started", "chest:cancelled", "chest:started", "chest:cancelled" })
			expect(probe.calls):toEqual({
				"show:chest:use_chest:interact",
				"hide:chest",
				"show:chest:use_chest:interact",
				"hide:chest",
			})
		end)

		it("shows and hides once per winner change however many updates run", function()
			local prompts, probe, prompt = fixture(0)
			prompts.register(prompt("crate", 1, 0, 5))
			for _ = 1, 5 do
				prompts.update()
			end
			expect(probe.calls):toEqual({ "show:crate:use_crate:interact" })
			probe.actor = nil
			for _ = 1, 5 do
				prompts.update()
			end
			expect(probe.calls):toEqual({ "show:crate:use_crate:interact", "hide:crate" })
		end)

		it("rejects invalid registrations and duplicate ids", function()
			local prompts, _, prompt = fixture(0)
			prompts.register(prompt("crate", 1, 0, 5))
			expect(function()
				prompts.register(prompt("crate", 2, 0, 5))
			end):toThrow("prompt_duplicate")
			expect(function()
				prompts.register(prompt("zero", 2, 0, 0))
			end):toThrow("prompt_range_invalid")
			expect(function()
				prompts.register(prompt("", 2, 0, 1))
			end):toThrow("prompt_id_invalid")
		end)

		it("disposes once: hides the winner, cancels the hold, unbinds and goes quiet", function()
			local prompts, probe, prompt = fixture(0)
			local chest = prompt("chest", 1, 0, 5)
			chest.holdSeconds = 2
			prompts.register(chest)
			prompts.update()
			prompts.trigger()
			prompts.dispose()
			prompts.dispose()
			expect(probe.calls):toEqual({ "show:chest:use_chest:interact", "hide:chest" })
			expect(probe.holds):toEqual({ "chest:started", "chest:cancelled" })
			expect({ probe.binds, probe.unbinds }):toEqual({ 1, 1 })
			probe.now = 50
			expect(prompts.update()):toBeNil()
			expect({ prompts.trigger() }):toEqual({ nil, "disposed" })
			expect(probe.fired):toEqual({})
			expect(function()
				prompts.register(prompt("late", 1, 0, 5))
			end):toThrow("prompts_disposed")
		end)

		it("gives the server one inclusive reach check with a tolerance over the prompt's own position", function()
			local function at(): Prompts.Point?
				return { x = 3, y = 0, z = 4 }
			end
			local prompt: Prompts.Reach = { position = at, range = 5 }
			local origin = { x = 0, y = 0, z = 0 }
			local beside = { x = 3, y = 0, z = 4 }
			expect(Prompts.reach(origin, prompt, 0)):toBe(true)
			expect(Prompts.reach({ x = -0.5, y = 0, z = 0 }, prompt, 0)):toBe(false)
			expect(Prompts.reach({ x = -0.5, y = 0, z = 0 }, prompt, 1)):toBe(true)
			expect(Prompts.reach({ x = 0, y = 12, z = 0 }, prompt, 1)):toBe(false)
			expect(Prompts.reach({ x = math.nan, y = 0, z = 0 }, prompt, 1)):toBe(false)
			expect(Prompts.reach(origin, { position = at, range = math.huge }, 0)):toBe(false)
			expect(Prompts.reach(beside, prompt, -1)):toBe(false)
			expect(Prompts.reach(beside, prompt, math.nan)):toBe(false)
			expect(Prompts.reach(beside, prompt, math.huge)):toBe(false)
			expect(Prompts.reach(beside, { position = at, range = -1 }, 5)):toBe(false)
			expect(Prompts.reach(beside, { position = at, range = math.nan }, 5)):toBe(false)
			expect(Prompts.reach(beside, { position = at, range = 0 }, 0)):toBe(true)
			expect(Prompts.reach(beside, {
				position = function(): Prompts.Point?
					return nil
				end,
				range = 5,
			}, 1)):toBe(false)
		end)

		it("admits a prompt on the client exactly where the reach check admits the same prompt", function()
			local prompts, probe, prompt = fixture(0)
			local crate = prompt("crate", 5, 0, 5)
			prompts.register(crate)
			for _, x in { -1, -0.001, 0, 2.5, 5, 9.999, 10, 10.001, 14 } do
				local position = point(x, 0)
				probe.actor = { position = position, look = point(1, 0) }
				expect(prompts.update() == "crate"):toBe(Prompts.reach(position, crate, 0))
			end
			expect(Prompts.reach(point(10, 0), crate, 0)):toBe(true)
			expect(Prompts.reach(point(10.001, 0), crate, 0)):toBe(false)
		end)
	end)
end
