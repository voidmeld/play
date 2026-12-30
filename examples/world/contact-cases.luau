--!strict

local Bdd = require("@verify/src/bdd")
local Harness = require("./harness")
local Roblox = require("@verify/src/roblox")
local Spec = require("../../tools/fixtures/spec")

local solo, join, pause = Harness.solo, Harness.join, Harness.pause
local swing, strike = Harness.swing, Harness.strike
local accepted, refused, finish = Harness.accepted, Harness.refused, Harness.finish

return function(test: Bdd.Bdd)
	local it, expect = test.it, test.expect
	it("releases completed combat timers during a continuing session", function(own)
		local scene, client = solo(own)
		client.request(Harness.equip)
		local baseline = scene.ownedTaskCount()
		for _ = 1, 8 do
			for _ = 1, 3 do
				accepted(client, { kind = "attack" })
				scene.clock.advance(0.25)
				scene.clock.advance(0.3)
			end
			scene.clock.advance(3)
			Spec.is((scene.mount.world.enemy()), 30, scene.ownedTaskCount(), baseline)
		end
		expect(assert(scene.mount.world.view(11)).xp):toBe(800)
		expect(scene.engine.scheduler.failures):toEqual({})
		accepted(client, { kind = "attack" })
		Spec.is(scene.mount.shutdown(), true, scene.ownedTaskCount(), 0)
		scene.clock.advance(4)
		expect((scene.mount.world.enemy())):toBe(30)
		expect(scene.engine.scheduler.failures):toEqual({})
	end)
	it("admits one attack when its sender repeats the request during contact observation", function(own)
		local scene, client = solo(own)
		client.request(Harness.equip)
		local held, hold, resume = pause(scene)
		local observations = 0
		scene.control.onObserve = function(_userId: number): ()
			observations += 1
			if observations == 1 then
				hold()
			end
		end
		client.request({ kind = "attack" })
		expect(#held):toBe(1)
		refused(client, "busy", { kind = "attack" })
		expect(observations):toBe(1)
		resume()
		accepted(client)
		scene.clock.advance(0.25)
		Spec.is((scene.mount.world.enemy()), 20, observations, 2)
		refused(client, "recovering", { kind = "attack" })
		scene.clock.advance(0.3)
		accepted(client, { kind = "attack" })
		scene.clock.advance(0.25)
		expect((scene.mount.world.enemy())):toBe(10)
		finish(scene)
	end)
	it("fences pending contact when the native source dies or changes bodies", function(own)
		for _, replace in { false, true } do
			local scene, client = solo(own)
			client.request(Harness.equip)
			local body = scene.bodies[11]
			local function replacement()
				local nextBody = scene.engine.createInstance("Model", { Name = "Replacement", Parent = body.Parent })
				scene.engine.createInstance(
					"Part",
					{ Name = "Root", Parent = nextBody, Anchored = true, Position = Roblox.datatypes.Vector3.zero }
				)
				scene.engine.createInstance("Humanoid", { Parent = nextBody })
				scene.engine.poke(scene.instances[11], "Character", nextBody)
			end
			client.request({ kind = "attack" })
			if replace then
				replacement()
			else
				assert(body:FindFirstChild("Humanoid")).Health = 0
			end
			scene.clock.advance(0.25)
			local health, target = scene.mount.world.enemy()
			Spec.is(health, 30, target, "", assert(scene.mount.world.view(11)).xp, 0)
			scene.clock.advance(0.3)
			if not replace then
				replacement()
			end
			swing(scene, client)
			Spec.is((scene.mount.world.enemy()), 20, scene.mount.shutdown(), true)
		end
	end)
	it("rechecks the target generation after a yielding contact observation", function(own)
		local scene, first = solo(own)
		local second = join(own, scene, 22)
		first.request(Harness.equip)
		second.request(Harness.equip)
		expect(scene.mount.world.hit(22, 20)):toBe(true)
		first.request({ kind = "attack" })
		local held, hold, resume = pause(scene)
		scene.control.onObserve = function(userId: number): ()
			if userId == 11 then
				hold()
			end
		end
		scene.clock.advance(0.25)
		expect(#held):toBe(1)
		swing(scene, second)
		expect((scene.mount.world.enemy())):toBe(0)
		scene.clock.advance(3)
		expect((scene.mount.world.enemy())):toBe(30)
		scene.control.onObserve = nil
		resume()
		local health, target = scene.mount.world.enemy()
		Spec.is(health, 30, target, "", assert(scene.mount.world.view(11)).xp, 0)
		Spec.is(assert(scene.mount.world.view(22)).xp, 100, scene.mount.shutdown(), true)
	end)
	it("discards an old intention when its session changes during admission observation", function(own)
		local scene, first = solo(own)
		first.request(Harness.equip)
		local held, hold, resume = pause(scene)
		scene.control.onObserve = function(_userId: number): ()
			hold()
		end
		first.request({ kind = "attack" })
		Spec.is(#held, 1, scene.disconnect(11), true)
		first.dispose()
		local second = join(own, scene, 11)
		scene.control.onObserve = nil
		resume()
		scene.clock.advance(0.25)
		refused(second, "attack_unavailable")
		Spec.is((scene.mount.world.enemy()), 30, assert(scene.mount.world.view(11)).xp, 0)
		expect(scene.mount.shutdown()):toBe(true)
	end)
	it("refuses failed native observations without wedging later attacks", function(own)
		local scene, client = solo(own)
		client.request(Harness.equip)
		local function unavailable(_userId: number): ()
			error("observation_unavailable", 0)
		end
		scene.control.onObserve = unavailable
		refused(client, "contact_unavailable", { kind = "attack" })
		scene.control.onObserve = nil
		swing(scene, client)
		expect((scene.mount.world.enemy())):toBe(20)
		scene.clock.advance(0.3)
		client.request({ kind = "attack" })
		scene.control.onObserve = unavailable
		scene.clock.advance(0.25)
		expect((scene.mount.world.enemy())):toBe(20)
		scene.control.onObserve = nil
		scene.clock.advance(0.3)
		swing(scene, client)
		expect((scene.mount.world.enemy())):toBe(10)
		expect(scene.reports()):toEqual({ "contact_unavailable", "contact_unavailable" })
		finish(scene)
	end)
	it("keeps a lost combat reward reply refused instead of publishing a successful notice", function(own)
		local scene, client = solo(own)
		client.request({ kind = "accept" })
		client.request(Harness.equip)
		for _ = 1, 2 do
			strike(scene, client)
		end
		scene.control.loseReply = true
		swing(scene, client)
		refused(client, "storage_held")
		expect(scene.mount.shutdown()):toBe(false)
	end)
end
