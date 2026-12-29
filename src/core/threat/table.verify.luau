--!strict

local Bdd = require("@verify/src/bdd")
local Scene = require("../../../tools/fixtures/threat")
local Spec = require("../../../tools/fixtures/spec")
local Threat = require("./table")
local Verify = require("@verify/src/core")

local config: Threat.Config = { meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("table", function()
		it("accumulation uses strict melee and ranged takeover boundaries", function()
			for _, inMelee in { true, false } do
				local scene = Scene.new(config)
				scene.add("holder", 10, true)
				local before = scene.snapshot()
				scene.add("challenger", if inMelee then 11 else 13, inMelee)
				expect(scene.snapshot().targetActorId):toBe("holder")
				scene.add("challenger", 0.01, inMelee)
				Spec.is(scene.snapshot().targetActorId, "challenger", before.threat.challenger, nil)
				Spec.is(before.threat.holder, 10, scene.refreshes(), 1)
			end
		end)
		it("holder additions retain selection and missing holders reselect deterministically", function()
			local law = Threat.rules(config)
			local state: Threat.State = { threat = { z = 5, a = 5 }, targetActorId = "missing" }
			local updated, refresh = law.add(state, "b", 5, false)
			Spec.is(updated.targetActorId, "a", refresh, true)
			local held, heldRefresh = law.add(updated, "a", -5, true)
			Spec.is(held.targetActorId, "a", held.threat.a, 0, heldRefresh, false)
			expect(Threat.targetFor({ z = 0, a = 0, negative = -1 })):toBe("a")
			Spec.is(Threat.targetFor({ negative = -1 }), "", Threat.targetFor({}), "", state.threat.b, nil)
		end)
		it("taunt raises above the whole table and repeated taunts accumulate", function()
			local scene = Scene.new(config)
			scene.add("holder", 100, true)
			scene.add("ranged", 120, false)
			local before = scene.snapshot()
			scene.taunt("tank")
			Spec.is(scene.snapshot().threat.tank, 121, scene.snapshot().targetActorId, "tank")
			scene.taunt("tank")
			Spec.is(scene.snapshot().threat.tank, 122, before.threat.tank, nil, scene.refreshes(), 1)
			local negative: Threat.State = { threat = { a = -10 }, targetActorId = "" }
			expect(Threat.rules(config).taunt(negative, "b").threat.b):toBe(1)
		end)
		it("pruning removes absent dead forbidden and outside actors in stable order", function()
			local scene = Scene.new(config)
			for _, id in { "z", "dead", "forbidden", "outside", "a" } do
				scene.add(id, 10, true)
			end
			local before = scene.snapshot()
			local result = scene.prune({
				a = { alive = true, eligible = true, insideLeash = true },
				dead = { alive = false, eligible = true, insideLeash = false },
				forbidden = { alive = true, eligible = false, insideLeash = true },
				outside = { alive = true, eligible = true, insideLeash = false },
			})
			expect(result.removed):toEqual({ "dead", "forbidden", "outside", "z" })
			expect(result.outsideLeash):toEqual({ "outside" })
			expect(result.wasEngaged):toBe(true)
			expect(scene.snapshot()):toEqual({ threat = { a = 10 }, targetActorId = "a" })
			expect(before.threat.z):toBe(10)
			local retained = scene.snapshot()
			scene.prune({ a = { alive = true, eligible = true, insideLeash = true } })
			expect(scene.snapshot() == retained):toBe(true)
			local last = scene.prune({ a = { alive = true, eligible = false, insideLeash = false } })
			expect(last.outsideLeash):toEqual({ "a" })
			expect(scene.snapshot()):toEqual(Threat.empty())
			expect(scene.prune({}).wasEngaged):toBe(false)
		end)
		it("death departure and reset clear references and owners remain isolated without decay", function()
			local scene, other = Scene.new(config), Scene.new(config)
			scene.add("holder", 10, true)
			scene.add("z", 5, true)
			scene.add("a", 5, true)
			other.add("holder", 20, true)
			scene.clock.advance(1000)
			expect(scene.snapshot().threat.holder):toBe(10)
			scene.remove("holder")
			Spec.is(scene.snapshot().targetActorId, "a", scene.snapshot().threat.holder, nil)
			local before = scene.snapshot()
			scene.reset()
			expect(scene.snapshot()):toEqual(Threat.empty())
			Spec.is(before.threat.a, 5, other.snapshot().threat.holder, 20)
		end)
		it("configuration is captured and nonfinite operations fail without mutation", function()
			local supplied = table.clone(config)
			local law = Threat.rules(supplied)
			supplied.meleeTakeover = 2
			supplied.tauntLead = 100
			local state: Threat.State = { threat = { holder = 10 }, targetActorId = "holder" }
			local updated = law.add(state, "challenger", 12, true)
			Spec.is(updated.targetActorId, "challenger", law.taunt(state, "tank").threat.tank, 11)
			for _, invalid in { math.huge, -math.huge, (math.huge - math.huge) } do
				expect((pcall(law.add, state, "a", invalid, true))):toBe(false)
			end
			for _, invalid in
				{
					{ meleeTakeover = 0, rangedTakeover = 1.3, tauntLead = 1 },
					{ meleeTakeover = 1.1, rangedTakeover = math.huge, tauntLead = 1 },
					{ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 0 },
				}
			do
				expect((pcall(Threat.rules, invalid))):toBe(false)
			end
			Spec.is(pcall(law.add, state, "", 1, true), false, pcall(law.taunt, state, ""), false)
			local huge: Threat.State = { threat = { a = 1e308 }, targetActorId = "a" }
			Spec.is(pcall(law.add, huge, "a", 1e308, true), false, pcall(law.taunt, huge, "a"), false)
			Spec.is(state.threat.a, nil, state.threat.holder, 10)
		end)
	end)
end
