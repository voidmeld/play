--!strict
local Bdd = require("@verify/src/bdd")
local Milestones = require("./milestones")
local Verify = require("@verify/src/core")

local function definitions(): Milestones.Config
	return {
		gather = { transactionId = "first:gather", eventKind = "gathered" },
		craft = { transactionId = "first:craft", eventKind = "crafted" },
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local milestones = Milestones.create(definitions())

	describe("profession milestones", function()
		it("refuses a configuration with an invalid name, transaction or event", function()
			expect(function()
				Milestones.create({ ["two words"] = { transactionId = "t", eventKind = "e" } })
			end):toThrow()
			expect(function()
				Milestones.create({ [""] = { transactionId = "t", eventKind = "e" } })
			end):toThrow()
			expect(function()
				Milestones.create({ gather = { transactionId = "", eventKind = "e" } })
			end):toThrow()
			expect(function()
				Milestones.create({ gather = { transactionId = "t", eventKind = "an event" } })
			end):toThrow()
			expect(function()
				Milestones.create({ gather = { transactionId = string.rep("t", 129), eventKind = "e" } })
			end):toThrow()
		end)

		it("refuses two milestones that share a transaction", function()
			expect(function()
				Milestones.create({
					gather = { transactionId = "first", eventKind = "gathered" },
					craft = { transactionId = "first", eventKind = "crafted" },
				})
			end):toThrow()
		end)

		it("issues a fresh receipt naming the character and the configured transaction and event", function()
			local receipt = milestones.receipt("actor-a", "craft")
			expect(receipt):toEqual({ characterId = "actor-a", transactionId = "first:craft", eventKind = "crafted" })
			expect(milestones.receipt("actor-a", "craft") == receipt):toBe(false)
			expect(milestones.receipt("actor-a", "craft")):toEqual(receipt)
			expect(table.isfrozen(milestones)):toBe(true)
		end)

		it("throws for a receipt without a character or for an unconfigured milestone", function()
			expect(function()
				milestones.receipt("", "craft")
			end):toThrow()
			expect(function()
				milestones.receipt("actor-a", "fish")
			end):toThrow()
		end)

		it("keeps its definitions when the caller later edits the configuration", function()
			local config = definitions()
			local configured = Milestones.create(config)
			config.gather.eventKind = "edited"
			config.fish = { transactionId = "first:fish", eventKind = "fished" }
			expect(configured.receipt("actor-a", "gather").eventKind):toBe("gathered")
			expect(configured.normalize({ fish = configured.receipt("actor-a", "gather") }, "actor-a")):toBeNil()
		end)

		it("normalizes an empty and a partial record of earned milestones", function()
			expect(milestones.normalize({}, "actor-a")):toEqual({})
			local saved = { craft = milestones.receipt("actor-a", "craft") }
			expect(milestones.normalize(saved, "actor-a")):toEqual({
				craft = { characterId = "actor-a", transactionId = "first:craft", eventKind = "crafted" },
			})
			local empty = Milestones.create({})
			expect(empty.normalize({}, "actor-a")):toEqual({})
			expect(empty.normalize(saved, "actor-a")):toBeNil()
		end)

		it("refuses a record that is not a plain table or a character that is not a non-empty string", function()
			local saved = { craft = milestones.receipt("actor-a", "craft") }
			expect(milestones.normalize(nil, "actor-a")):toBeNil()
			expect(milestones.normalize("saved", "actor-a")):toBeNil()
			expect(milestones.normalize(setmetatable({}, {}), "actor-a")):toBeNil()
			expect(milestones.normalize({ saved.craft }, "actor-a")):toBeNil()
			expect(milestones.normalize(saved, "")):toBeNil()
			expect(milestones.normalize(saved, nil)):toBeNil()
			expect(milestones.normalize(saved, 7)):toBeNil()
		end)

		it("refuses a receipt that is incomplete, extended, of the wrong type or for another milestone", function()
			expect(milestones.normalize({ craft = true }, "actor-a")):toBeNil()
			expect(milestones.normalize({ craft = {} }, "actor-a")):toBeNil()
			expect(
				milestones.normalize({ craft = { characterId = "actor-a", transactionId = "first:craft" } }, "actor-a")
			):toBeNil()
			expect(milestones.normalize({
				craft = {
					characterId = "actor-a",
					transactionId = "first:craft",
					eventKind = "crafted",
					grantedAt = 1,
				},
			}, "actor-a")):toBeNil()
			expect(milestones.normalize({ craft = milestones.receipt("actor-a", "gather") }, "actor-a")):toBeNil()
			expect(
				milestones.normalize(
					{ craft = { characterId = "actor-a", transactionId = "first:gather", eventKind = "crafted" } },
					"actor-a"
				)
			):toBeNil()
			expect(
				milestones.normalize({ craft = setmetatable(milestones.receipt("actor-a", "craft"), {}) }, "actor-a")
			):toBeNil()
		end)

		it("returns rebuilt receipts and leaves the saved record unchanged", function()
			local saved = {
				gather = milestones.receipt("actor-a", "gather"),
				craft = milestones.receipt("actor-a", "craft"),
			}
			local first = assert(milestones.normalize(saved, "actor-a"))
			local second = assert(milestones.normalize(saved, "actor-a"))
			expect(first):toEqual(second)
			expect(first == saved):toBe(false)
			expect(first.gather == saved.gather):toBe(false)
			expect(saved):toEqual({
				gather = { characterId = "actor-a", transactionId = "first:gather", eventKind = "gathered" },
				craft = { characterId = "actor-a", transactionId = "first:craft", eventKind = "crafted" },
			})
			expect(milestones.normalize(table.freeze(saved), "actor-a")):toEqual(first)
		end)
	end)
end
