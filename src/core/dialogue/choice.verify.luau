--!strict
local Bdd = require("@verify/src/bdd")
local Choice = require("./choice")
local Verify = require("@verify/src/core")

type Open = { npcId: string }

local function harness(): (Choice.Sender<Open>, { string })
	local fired: { string } = {}
	local sender = Choice.once(function(conversation: Open, index: number)
		table.insert(fired, conversation.npcId .. ":" .. tostring(index))
	end)
	return sender, fired
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("one choice per open conversation", function()
		it("sends a repeated activation of the same choice once", function()
			local sender, fired = harness()
			local open: Open = { npcId = "keeper" }
			expect(sender.send(open, 1)):toBe(true)
			expect(sender.send(open, 1)):toBe(false)
			expect(fired):toEqual({ "keeper:1" })
		end)

		it("sends a different choice of the same conversation", function()
			local sender, fired = harness()
			local open: Open = { npcId = "keeper" }
			sender.send(open, 1)
			sender.send(open, 2)
			expect(fired):toEqual({ "keeper:1", "keeper:2" })
		end)

		it("treats a newly published conversation as a new interaction", function()
			local sender, fired = harness()
			sender.send({ npcId = "keeper" }, 1)
			sender.send({ npcId = "keeper" }, 1)
			expect(fired):toEqual({ "keeper:1", "keeper:1" })
		end)

		it("allows a retry after the server refuses the choice", function()
			local sender, fired = harness()
			local open: Open = { npcId = "keeper" }
			sender.send(open, 1)
			sender.refused()
			sender.send(open, 1)
			expect(fired):toEqual({ "keeper:1", "keeper:1" })
		end)
	end)
end
