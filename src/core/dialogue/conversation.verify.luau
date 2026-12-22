--!strict
local Bdd = require("@verify/src/bdd")
local Conversation = require("./conversation")
local Verify = require("@verify/src/core")

local rules = Conversation.rules({ services = { "bank", "mail" } })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("speaker reach", function()
		it("includes the radius boundary and refuses missing positions", function()
			local speaker = { x = 0, y = 0, z = 0 }
			expect(Conversation.within({ x = 8, y = 0, z = 0 }, speaker, 8)):toBe(true)
			expect(Conversation.within({ x = 8.01, y = 0, z = 0 }, speaker, 8)):toBe(false)
			expect(Conversation.within({ x = 3, y = 4, z = 0 }, speaker, 5)):toBe(true)
			expect(Conversation.within(nil, speaker, 8)):toBe(false)
			expect(Conversation.within({ x = 0, y = 0, z = 0 }, nil, 8)):toBe(false)
			expect(Conversation.within(speaker, speaker, 0)):toBe(false)
		end)
	end)

	describe("conversation admission", function()
		it("drops malformed optional rows while keeping caps and rounding counts down", function()
			local objectives: { unknown } = { "One", false, "Two", "Three" }
			local pages: { unknown } = {
				false,
				{ body = "Offer", kind = "tasks", objectives = objectives },
				{ body = "Story", kind = "story" },
				{ body = "More", kind = "story" },
				{ body = "Beyond the cap", kind = "story" },
			}
			local items: { unknown } = {
				{ id = "bad", name = "Bad", count = "2" },
				{ id = "token", name = "Token", count = 2.9, iconAssetId = -4 },
			}
			local clean = assert(rules.admit({
				title = "Offer",
				body = "Speak.",
				npcId = "keeper",
				choices = { "Accept", "Decline" },
				pages = pages,
				rewards = { xp = 19.6, gold = 0.5, items = items },
			}))
			local admitted = assert(clean.pages)
			expect(#admitted):toBe(3)
			expect(admitted[1].objectives):toEqual({ "One", "Two", "Three" })
			local rewards = assert(clean.rewards)
			expect(rewards.xp):toBe(19)
			expect(rewards.gold):toBe(0)
			expect(#rewards.items):toBe(1)
			expect(rewards.items[1].count):toBe(2)
			expect(rewards.items[1].iconAssetId):toBeNil()
			local empty =
				assert(rules.admit({ title = "", body = "", npcId = "keeper", choices = {}, rewards = { gold = 0 } }))
			expect(empty.rewards):toBeNil()
			expect(empty.pages):toBeNil()
		end)

		it("honors configured page and reward item caps", function()
			local narrow = Conversation.rules({ maxPages = 1, maxRewardItems = 1 })
			local clean = assert(narrow.admit({
				title = "Offer",
				body = "",
				npcId = "keeper",
				choices = {},
				pages = { { body = "A", kind = "story" }, { body = "B", kind = "story" } },
				rewards = { items = { { id = "a", name = "A", count = 1 }, { id = "b", name = "B", count = 1 } } },
			}))
			expect(#assert(clean.pages)):toBe(1)
			expect(#assert(clean.rewards).items):toBe(1)
		end)

		it("refuses mistyped required and optional fields", function()
			local base: { [string]: unknown } =
				{ title = "Offer", body = "Speak.", npcId = "keeper", choices = { "Accept" } }
			local changes: { { [string]: unknown } } = {
				{ choices = { named = "Accept" } },
				{ choices = false },
				{ npcId = "" },
				{ title = 1 },
				{ audioAssetId = "123" },
				{ audioAssetId = 0 },
				{ trainer = "true" },
				{ rewardText = false },
				{ rewardsGranted = 1 },
				{ turnInChoiceIndex = 1.5 },
				{ turnInChoiceIndex = math.nan },
				{ turnInChoiceIndex = 2 },
			}
			for _, changeset in changes do
				local sample: { [string]: unknown } = table.clone(base)
				for key, value in changeset do
					sample[key] = value
				end
				expect(rules.admit(sample)):toBeNil()
			end
			expect(rules.admit("keeper")):toBeNil()
			local clean = assert(rules.admit(base))
			expect(clean.turnInChoiceIndex):toBeNil()
			expect(
				assert(rules.admit({ title = "", body = "", npcId = "k", choices = { "A" }, turnInChoiceIndex = 1 })).turnInChoiceIndex
			):toBe(1)
		end)

		it("admits only configured service handoffs", function()
			for _, service in { "bank", "mail" } do
				local clean =
					assert(rules.admit({ title = "Keeper", body = "", choices = {}, npcId = "k", service = service }))
				expect(clean.service):toBe(service)
			end
			local invalid: { unknown } = { "trade", "", true, 1 }
			for _, service in invalid do
				expect(rules.admit({ title = "Keeper", body = "", choices = {}, npcId = "k", service = service })):toBeNil()
			end
			expect(Conversation.rules().admit({ title = "K", body = "", choices = {}, npcId = "k", service = "bank" })):toBeNil()
		end)

		it("accepts only whole choice indices within the offered choices", function()
			local clean = assert(rules.admit({ title = "Offer", body = "", npcId = "k", choices = { "A", "B" } }))
			expect(rules.choosable(clean, 1)):toBe(true)
			expect(rules.choosable(clean, 2)):toBe(true)
			local refused: { unknown } = { "1", 1.5, 0, 3, math.nan, math.huge }
			for _, index in refused do
				expect(rules.choosable(clean, index)):toBe(false)
			end
		end)

		it("rejects invalid configuration", function()
			expect(function()
				Conversation.rules({ maxPages = 0 })
			end):toThrow()
			expect(function()
				Conversation.rules({ services = { "" } })
			end):toThrow()
		end)
	end)

	describe("choice requests", function()
		it("decodes bounded speaker IDs and whole indices and keeps raw refused fields", function()
			local invalidNpcs: { unknown } = { false, 1, {}, "", string.rep("a", 65), nil }
			for _, npc in invalidNpcs do
				local request = rules.request(npc, 1)
				expect(request.kind):toBe("refused")
				expect(request.npcId):toBe(npc)
			end
			local invalidIndices: { unknown } = { false, "1", {}, 0, -1, 21, 1.5, math.nan, math.huge, -math.huge, nil }
			for _, index in invalidIndices do
				expect(rules.request("keeper", index).kind):toBe("refused")
			end
			for _, npc in { "keeper", string.rep("a", 64), "has spaces" } do
				for _, index in { 1, 20 } do
					expect(rules.request(npc, index)):toEqual({ kind = "choice", npcId = npc, index = index })
				end
			end
			local wide = Conversation.rules({ maxChoiceIndex = 30, maxNpcIdLength = 8 })
			expect(wide.request("keeper", 30).kind):toBe("choice")
			expect(wide.request("innkeeper", 1).kind):toBe("refused")
		end)
	end)

	it("returns a frozen conversation rule set", function()
		expect(table.isfrozen(rules)):toBe(true)
	end)
end
