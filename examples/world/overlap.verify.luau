--!strict

local Bdd = require("@verify/src/bdd")
local Harness = require("./harness")
local Protocol = require("./protocol")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local open, solo, join = Harness.open, Harness.solo, Harness.join
local stored, pause = Harness.stored, Harness.pause
local accepted, refused, finish = Harness.accepted, Harness.refused, Harness.finish

local function holdUpdate(scene: Harness.Fixture, committed: boolean, hold: () -> ())
	if committed then
		scene.control.afterUpdate = hold
	else
		scene.control.onUpdate = hold
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("one sender's overlapping requests", function()
		it("settles a trade once while the confirming sender repeats its trade requests", function(own)
			for _, committed in { false, true } do
				local scene, first = solo(own)
				local second = join(own, scene, 22)
				Harness.offerShield(first, second)
				local before = stored(scene)
				local held, hold, resume = pause(scene)
				holdUpdate(scene, committed, hold)
				second.request({ kind = "confirm", revision = 1 })
				expect(#held):toBe(1)
				local attempts = scene.updates()
				local repeats: { Protocol.Request } = {
					{ kind = "confirm", revision = 1 },
					{ kind = "lock", revision = 1 },
					{ kind = "offer", revision = 1, offer = { coin = 0, items = {} } },
					{ kind = "trade", targetId = 11 },
				}
				for _, request in repeats do
					refused(second, "busy", request)
				end
				Spec.is(scene.updates(), attempts, #held, 1)
				resume()
				local settled = assert(second.latest())
				Spec.is(settled.ok, true, assert(settled.trade).phase, "settled")
				local after = stored(scene)
				Spec.is(after.revision, before.revision + 1, after.players["11"].inventory.shield, nil)
				expect(after.players["22"].inventory.shield):toBe(2)
				refused(second, "trade_locked", { kind = "confirm", revision = 1 })
				expect(stored(scene)):toEqual(after)
				finish(scene)
			end
		end)

		it("fills one listing once while the buyer repeats the purchase", function(own)
			for _, committed in { false, true } do
				local scene, buyer = solo(own)
				local firstSeller = join(own, scene, 22)
				local secondSeller = join(own, scene, 33)
				Harness.earn(scene, buyer, 11)
				firstSeller.request({ kind = "list" })
				secondSeller.request({ kind = "list" })
				local before = stored(scene)
				expect(#assert(before.market).listings):toBe(2)
				local held, hold, resume = pause(scene)
				holdUpdate(scene, committed, hold)
				buyer.request({ kind = "buy" })
				expect(#held):toBe(1)
				local attempts = scene.updates()
				for _ = 1, 2 do
					refused(buyer, "busy", { kind = "buy" })
				end
				refused(buyer, "busy", { kind = "list" })
				expect(scene.updates()):toBe(attempts)
				resume()
				accepted(buyer)
				local after = stored(scene)
				Spec.is(after.revision, before.revision + 1, after.players["11"].coin, 20)
				expect(after.players["11"].inventory.shield):toBe(2)
				Spec.is(after.players["22"].coin + after.players["33"].coin, 4, #assert(after.market).listings, 1)
				Spec.is(#assert(after.market).receipts, 0, assert(after.market).burnedCoin, 1)
				finish(scene)
			end
		end)

		it("applies each saved change once while its sender repeats the request", function(own)
			local scene, client = solo(own)
			local held, hold, resume = pause(scene)
			local function once(request: Protocol.Request)
				local revision = stored(scene).revision
				scene.control.onUpdate = hold
				client.request(request)
				expect(#held):toBe(1)
				local attempts = scene.updates()
				refused(client, "busy", request)
				expect(scene.updates()):toBe(attempts)
				resume()
				accepted(client)
				expect(stored(scene).revision):toBe(revision + 1)
			end
			once({ kind = "accept" })
			expect(scene.mount.world.hit(11, 30)):toBe(true)
			once({ kind = "loot", defeatId = assert(scene.mount.world.view(11)).loot[1] })
			once({ kind = "claim" })
			scene.clock.advance(1)
			once({ kind = "craft" })
			once({ kind = "list" })
			local after = stored(scene)
			Spec.is(after.players["11"].coin, 25, after.players["11"].xp, 150)
			expect(after.players["11"].inventory):toEqual({ training_sword = 1, shield = 1 })
			expect(after.players["11"].loot):toEqual({})
			expect(#assert(after.market).listings):toBe(1)
			finish(scene)
		end)

		it("delivers one sender's chat lines in the order sent while another sender still speaks", function(own)
			local scene = open(own)
			local sender = join(own, scene, 11)
			local listener = join(own, scene, 22)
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
			refused(sender, "busy", second)
			expect(#listener.lines()):toBe(0)
			accepted(listener, other)
			resume()
			accepted(sender)
			accepted(sender, second)
			for _, client in { sender, listener } do
				local texts: { string } = {}
				for _, line in client.lines() do
					table.insert(texts, line.text)
				end
				expect(texts):toEqual({ "other", "first", "second" })
			end
			finish(scene)
		end)

		it("refuses a sender's further requests while one waits on the filter, the store or contact", function(own)
			for _, wait in { "filter", "store", "contact" } do
				local scene, client = solo(own)
				local other = join(own, scene, 22)
				local chat: Protocol.ChatRequest = { kind = "chat", text = "unfiltered fixture input" }
				client.request(Harness.equip)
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
					Spec.is(assert(unanswered).ok, false, assert(unanswered).reason, "busy")
				end
				Spec.is(scene.updates(), attempts, filters, filtered, observations, observed, #held, 1)
				other.request({ kind = "snapshot" })
				expect(assert(other.latest()).ok):toBe(wait ~= "store")
				resume()
				accepted(client)
				accepted(client, { kind = "snapshot" })
				expect(assert(scene.mount.world.view(11)).questStatus):toBe(
					if wait == "store" then "active" else "offered"
				)
				finish(scene)
			end
		end)

		it("refuses a killing blow that lands during its sender's paused save and grants the next once", function(own)
			local scene, client = solo(own)
			client.request(Harness.equip)
			expect(scene.mount.world.hit(11, 20)):toBe(true)
			accepted(client, { kind = "attack" })
			local held, hold, resume = pause(scene)
			scene.control.onUpdate = hold
			client.request({ kind = "accept" })
			expect(#held):toBe(1)
			local attempts = scene.updates()
			scene.clock.advance(0.25)
			refused(client, "busy")
			Spec.is((scene.mount.world.enemy()), 10, scene.updates(), attempts)
			resume()
			accepted(client)
			expect(assert(scene.mount.world.view(11)).xp):toBe(0)
			accepted(client, { kind = "attack" })
			scene.clock.advance(0.25)
			expect((scene.mount.world.enemy())):toBe(0)
			local view = assert(scene.mount.world.view(11))
			expect(view.xp):toBe(100)
			expect(view.counts):toEqual({ defeat = 1, collect = 0 })
			expect(#view.loot):toBe(1)
			local defeats = 0
			for _ in stored(scene).players["11"].defeats do
				defeats += 1
			end
			expect(defeats):toBe(1)
			finish(scene)
		end)
	end)
end
