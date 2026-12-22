--!strict

local Bdd = require("@verify/src/bdd")
local Protocol = require("./protocol")
local Scene = require("./scene")
local State = require("./state")
local Verify = require("@verify/src/core")

type Fixture = typeof(Scene.new())
type Client = typeof((Scene.new().connect(11)))

local function saved(scene: Fixture): State.World
	return assert(State.copy(scene.values["world:Harbor"]))
end

local function pause(scene: Fixture)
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

local function earn(scene: Fixture, client: Client, userId: number)
	client.request({ kind = "accept" })
	assert(scene.mount.world.hit(userId, 30))
	client.request({ kind = "loot", defeatId = assert(scene.mount.world.view(userId)).loot[1] })
	client.request({ kind = "claim" })
	assert(assert(scene.mount.world.view(userId)).coin == 25, "reward_missing")
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("one sender's overlapping requests", function()
		it("settles a trade once while the confirming sender repeats its trade requests", function(own)
			for _, committed in { false, true } do
				local scene = Scene.new()
				own(scene.dispose)
				local first = scene.connect(11)
				local second = scene.connect(22)
				own(first.dispose)
				own(second.dispose)
				first.request({ kind = "trade", targetId = 22 })
				first.request({
					kind = "offer",
					revision = 0,
					offer = { coin = 0, items = { { itemId = "shield", count = 1 } } },
				})
				first.request({ kind = "lock", revision = 1 })
				second.request({ kind = "lock", revision = 1 })
				first.request({ kind = "confirm", revision = 1 })
				local before = saved(scene)
				local held, hold, resume = pause(scene)
				if committed then
					scene.control.afterUpdate = hold
				else
					scene.control.onUpdate = hold
				end
				second.request({ kind = "confirm", revision = 1 })
				expect(#held):toBe(1)
				local attempts = scene.updates()
				local function refused(request: Protocol.Request)
					second.request(request)
					expect(assert(second.latest()).ok):toBe(false)
					expect(assert(second.latest()).reason):toBe("busy")
				end
				refused({ kind = "confirm", revision = 1 })
				refused({ kind = "lock", revision = 1 })
				refused({ kind = "offer", revision = 1, offer = { coin = 0, items = {} } })
				refused({ kind = "trade", targetId = 11 })
				expect(scene.updates()):toBe(attempts)
				expect(#held):toBe(1)
				resume()
				local settled = assert(second.latest())
				expect(settled.ok):toBe(true)
				expect(assert(settled.trade).phase):toBe("settled")
				local after = saved(scene)
				expect(after.revision):toBe(before.revision + 1)
				expect(after.players["11"].inventory.shield):toBe(nil)
				expect(after.players["22"].inventory.shield):toBe(2)
				second.request({ kind = "confirm", revision = 1 })
				expect(assert(second.latest()).reason):toBe("trade_locked")
				expect(saved(scene)):toEqual(after)
				expect(scene.engine.scheduler.failures):toEqual({})
				expect(scene.mount.shutdown()):toBe(true)
			end
		end)

		it("fills one listing once while the buyer repeats the purchase", function(own)
			for _, committed in { false, true } do
				local scene = Scene.new()
				own(scene.dispose)
				local buyer = scene.connect(11)
				local firstSeller = scene.connect(22)
				local secondSeller = scene.connect(33)
				own(buyer.dispose)
				own(firstSeller.dispose)
				own(secondSeller.dispose)
				earn(scene, buyer, 11)
				firstSeller.request({ kind = "list" })
				secondSeller.request({ kind = "list" })
				local before = saved(scene)
				expect(#assert(before.market).listings):toBe(2)
				local held, hold, resume = pause(scene)
				if committed then
					scene.control.afterUpdate = hold
				else
					scene.control.onUpdate = hold
				end
				buyer.request({ kind = "buy" })
				expect(#held):toBe(1)
				local attempts = scene.updates()
				for _ = 1, 2 do
					buyer.request({ kind = "buy" })
					expect(assert(buyer.latest()).reason):toBe("busy")
				end
				buyer.request({ kind = "list" })
				expect(assert(buyer.latest()).reason):toBe("busy")
				expect(scene.updates()):toBe(attempts)
				resume()
				expect(assert(buyer.latest()).ok):toBe(true)
				local after = saved(scene)
				expect(after.revision):toBe(before.revision + 1)
				expect(after.players["11"].coin):toBe(20)
				expect(after.players["11"].inventory.shield):toBe(2)
				expect(after.players["22"].coin + after.players["33"].coin):toBe(4)
				expect(#assert(after.market).listings):toBe(1)
				expect(#assert(after.market).receipts):toBe(0)
				expect(assert(after.market).burnedCoin):toBe(1)
				expect(scene.engine.scheduler.failures):toEqual({})
				expect(scene.mount.shutdown()):toBe(true)
			end
		end)

		it("applies each saved change once while its sender repeats the request", function(own)
			local scene = Scene.new()
			own(scene.dispose)
			local client = scene.connect(11)
			own(client.dispose)
			local held, hold, resume = pause(scene)
			local function once(request: Protocol.Request)
				local revision = saved(scene).revision
				scene.control.onUpdate = hold
				client.request(request)
				expect(#held):toBe(1)
				local attempts = scene.updates()
				client.request(request)
				expect(assert(client.latest()).reason):toBe("busy")
				expect(scene.updates()):toBe(attempts)
				resume()
				expect(assert(client.latest()).ok):toBe(true)
				expect(saved(scene).revision):toBe(revision + 1)
			end
			once({ kind = "accept" })
			expect(scene.mount.world.hit(11, 30)):toBe(true)
			once({ kind = "loot", defeatId = assert(scene.mount.world.view(11)).loot[1] })
			once({ kind = "claim" })
			scene.clock.advance(1)
			once({ kind = "craft" })
			once({ kind = "list" })
			local after = saved(scene)
			expect(after.players["11"].coin):toBe(25)
			expect(after.players["11"].xp):toBe(150)
			expect(after.players["11"].inventory):toEqual({ training_sword = 1, shield = 1 })
			expect(after.players["11"].loot):toEqual({})
			expect(#assert(after.market).listings):toBe(1)
			expect(scene.engine.scheduler.failures):toEqual({})
			expect(scene.mount.shutdown()):toBe(true)
		end)

		it("delivers one sender's chat lines in the order sent while another sender still speaks", function(own)
			local scene = Scene.new()
			own(scene.dispose)
			local sender = scene.connect(11)
			local listener = scene.connect(22)
			own(sender.dispose)
			own(listener.dispose)
			local held, hold, resume = pause(scene)
			scene.control.onFilter = function(_sender: number, text: string, recipient: number): string?
				if text == "first" and recipient == 22 then
					hold()
				end
				return text
			end
			local first: Protocol.ChatRequest = { kind = "chat", text = "first" }
			local second: Protocol.ChatRequest = { kind = "chat", text = "second" }
			local other: Protocol.ChatRequest = { kind = "chat", text = "other" }
			sender.request(first)
			expect(#held):toBe(1)
			sender.request(second)
			expect(assert(sender.latest()).ok):toBe(false)
			expect(assert(sender.latest()).reason):toBe("busy")
			expect(#listener.lines()):toBe(0)
			listener.request(other)
			expect(assert(listener.latest()).ok):toBe(true)
			resume()
			expect(assert(sender.latest()).ok):toBe(true)
			sender.request(second)
			expect(assert(sender.latest()).ok):toBe(true)
			for _, client in { sender, listener } do
				local texts: { string } = {}
				for _, line in client.lines() do
					table.insert(texts, line.text)
				end
				expect(texts):toEqual({ "other", "first", "second" })
			end
			expect(scene.engine.scheduler.failures):toEqual({})
			expect(scene.mount.shutdown()):toBe(true)
		end)

		it("refuses a sender's further requests while one waits on the filter, the store or contact", function(own)
			for _, wait in { "filter", "store", "contact" } do
				local scene = Scene.new()
				own(scene.dispose)
				local client = scene.connect(11)
				local other = scene.connect(22)
				own(client.dispose)
				own(other.dispose)
				local equip: Protocol.EquipRequest = { kind = "equip", itemId = "training_sword" }
				local chat: Protocol.ChatRequest = { kind = "chat", text = "unfiltered fixture input" }
				client.request(equip)
				local held, hold, resume = pause(scene)
				local filters, observations = 0, 0
				scene.control.onFilter = function(_sender: number, text: string, _recipient: number): string?
					filters += 1
					if wait == "filter" and filters == 1 then
						hold()
					end
					return text
				end
				scene.control.onObserve = function(_userId: number): ()
					observations += 1
					if wait == "contact" and observations == 1 then
						hold()
					end
				end
				if wait == "store" then
					scene.control.onUpdate = hold
				end
				local waiting: Protocol.Request = if wait == "filter"
					then chat
					elseif wait == "store" then { kind = "accept" }
					else { kind = "attack" }
				client.request(waiting)
				expect(#held):toBe(1)
				local attempts, filtered, observed = scene.updates(), filters, observations
				local unanswered = client.latest()
				for _, request in { chat, { kind = "accept" }, { kind = "attack" }, { kind = "snapshot" } } do
					client.request(request)
					expect(client.latest() == unanswered):toBe(false)
					unanswered = client.latest()
					expect(assert(unanswered).ok):toBe(false)
					expect(assert(unanswered).reason):toBe("busy")
				end
				expect(scene.updates()):toBe(attempts)
				expect(filters):toBe(filtered)
				expect(observations):toBe(observed)
				expect(#held):toBe(1)
				other.request({ kind = "snapshot" })
				expect(assert(other.latest()).ok):toBe(wait ~= "store")
				resume()
				expect(assert(client.latest()).ok):toBe(true)
				client.request({ kind = "snapshot" })
				expect(assert(client.latest()).ok):toBe(true)
				expect(assert(scene.mount.world.view(11)).questStatus):toBe(
					if wait == "store" then "active" else "offered"
				)
				expect(scene.engine.scheduler.failures):toEqual({})
				expect(scene.mount.shutdown()):toBe(true)
			end
		end)

		it("refuses a killing blow that lands during its sender's paused save and grants the next once", function(own)
			local scene = Scene.new()
			own(scene.dispose)
			local client = scene.connect(11)
			own(client.dispose)
			local equip: Protocol.EquipRequest = { kind = "equip", itemId = "training_sword" }
			client.request(equip)
			expect(scene.mount.world.hit(11, 20)):toBe(true)
			client.request({ kind = "attack" })
			expect(assert(client.latest()).ok):toBe(true)
			local held, hold, resume = pause(scene)
			scene.control.onUpdate = hold
			client.request({ kind = "accept" })
			expect(#held):toBe(1)
			local attempts = scene.updates()
			scene.clock.advance(0.25)
			expect(assert(client.latest()).ok):toBe(false)
			expect(assert(client.latest()).reason):toBe("busy")
			expect((scene.mount.world.enemy())):toBe(10)
			expect(scene.updates()):toBe(attempts)
			resume()
			expect(assert(client.latest()).ok):toBe(true)
			expect(assert(scene.mount.world.view(11)).xp):toBe(0)
			client.request({ kind = "attack" })
			expect(assert(client.latest()).ok):toBe(true)
			scene.clock.advance(0.25)
			expect((scene.mount.world.enemy())):toBe(0)
			local view = assert(scene.mount.world.view(11))
			expect(view.xp):toBe(100)
			expect(view.counts):toEqual({ defeat = 1, collect = 0 })
			expect(#view.loot):toBe(1)
			local defeats = 0
			for _ in saved(scene).players["11"].defeats do
				defeats += 1
			end
			expect(defeats):toBe(1)
			expect(scene.engine.scheduler.failures):toEqual({})
			expect(scene.mount.shutdown()):toBe(true)
		end)
	end)
end
