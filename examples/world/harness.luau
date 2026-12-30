--!strict

local Bdd = require("@verify/src/bdd")
local Mount = require("./roblox-server")
local Protocol = require("./protocol")
local Scene = require("./scene")
local State = require("./state")
local Verify = require("@verify/src/core")

local expect = Verify.expect
local Harness = {}

export type Fixture = typeof(Scene.new())
export type Client = typeof((Scene.new().connect(11)))
type Subject = Mount.Subject

local equip: Protocol.EquipRequest = { kind = "equip", itemId = "training_sword" }
Harness.equip = equip

function Harness.open(
	own: Bdd.Own,
	values: { [string]: unknown }?,
	startTime: number?,
	faults: { failRead: boolean? }?
): Fixture
	local scene = Scene.new(values, startTime, nil, faults)
	own(scene.dispose)
	return scene
end

function Harness.join(own: Bdd.Own, scene: Fixture, userId: number, admitted: boolean?): (Client, Subject)
	local client, player = scene.connect(userId)
	own(client.dispose)
	expect(scene.mount.admission.isAdmitted(player)):toBe(admitted ~= false)
	return client, player
end

function Harness.solo(own: Bdd.Own): (Fixture, Client, Subject)
	local scene = Harness.open(own)
	return scene, Harness.join(own, scene, 11)
end

function Harness.stored(scene: Fixture): State.World
	return assert(State.copy(scene.values["world:Harbor"]))
end

function Harness.pause(scene: Fixture): ({ thread }, () -> (), () -> ())
	local held: { thread } = {}
	local function hold()
		scene.engine.scheduler.block(function(pending)
			table.insert(held, pending)
		end)
	end
	local function resume()
		local pending = table.remove(held, 1)
		scene.engine.scheduler.resume(assert(pending, "nothing_held"))
		scene.clock.advance(0)
	end
	return held, hold, resume
end

function Harness.earn(scene: Fixture, client: Client, userId: number)
	client.request({ kind = "accept" })
	expect(scene.mount.world.hit(userId, 30)):toBe(true)
	client.request({ kind = "loot", defeatId = assert(scene.mount.world.view(userId)).loot[1] })
	client.request({ kind = "claim" })
	expect(assert(scene.mount.world.view(userId)).coin):toBe(25)
end

function Harness.swing(scene: Fixture, client: Client)
	client.request({ kind = "attack" })
	scene.clock.advance(0.25)
end

function Harness.strike(scene: Fixture, client: Client)
	Harness.swing(scene, client)
	scene.clock.advance(0.3)
end

function Harness.offerShield(first: Client, second: Client)
	first.request({ kind = "trade", targetId = 22 })
	first.request({
		kind = "offer",
		revision = 0,
		offer = { coin = 0, items = { { itemId = "shield", count = 1 } } },
	})
	first.request({ kind = "lock", revision = 1 })
	second.request({ kind = "lock", revision = 1 })
	first.request({ kind = "confirm", revision = 1 })
end

function Harness.accepted(client: Client, request: Protocol.Request?)
	if request ~= nil then
		client.request(request)
	end
	expect(assert(client.latest()).ok):toBe(true)
end

function Harness.refused(client: Client, reason: string, request: Protocol.Request?)
	if request ~= nil then
		client.request(request)
	end
	local response = assert(client.latest())
	expect(response.ok):toBe(false)
	expect(response.reason):toBe(reason)
end

function Harness.finish(scene: Fixture)
	expect(scene.engine.scheduler.failures):toEqual({})
	expect(scene.mount.shutdown()):toBe(true)
end

return table.freeze(Harness)
