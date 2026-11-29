--!strict
local Bdd = require("@verify/src/bdd")
local Conversation = require("./conversation")
local Session = require("./session")
local Verify = require("@verify/src/core")

type Offer = { kind: "service", name: string }
type Speaker = { reach: boolean }

local rules = Conversation.rules({ services = { "bank" } })

local function harness(
	prepare: ((string, Conversation.Conversation) -> (Conversation.Conversation, { [number]: Offer }?))?
)
	local changes: { string } = {}
	local sessions = Session.new({
		admit = rules.admit,
		reach = function(_actor: string, speaker: Speaker): boolean
			return speaker.reach
		end,
		prepare = prepare,
		changed = function(actor: string, conversation: Conversation.Conversation?)
			table.insert(changes, actor .. "=" .. (if conversation ~= nil then conversation.title else "nil"))
		end,
	})
	return sessions, changes
end

local function offer(title: string, npcId: string?, choices: { string }?): { [string]: unknown }
	return { title = title, body = "", npcId = npcId or "keeper", choices = choices or { "Accept", "Leave" } }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("conversation sessions", function()
		it("publishes admitted conversations and refuses malformed ones without opening a session", function()
			local sessions, changes = harness()
			expect(sessions.open("a", { title = 1 })):toBeNil()
			expect(sessions.current("a")):toBeNil()
			local opened = assert(sessions.open("a", offer("Greeting")))
			expect(opened.title):toBe("Greeting")
			expect(assert(sessions.current("a")).title):toBe("Greeting")
			expect(changes):toEqual({ "a=Greeting" })
			sessions.close("a")
			sessions.close("a")
			expect(changes):toEqual({ "a=Greeting", "a=nil" })
		end)

		it("lets the host extend choices and attach offers to appended indices", function()
			local sessions = harness(function(_actor: string, conversation: Conversation.Conversation)
				local choices = table.clone(conversation.choices)
				table.insert(choices, "Bank")
				local extended = table.clone(conversation)
				extended.choices = choices
				return extended, { [#choices] = { kind = "service", name = "bank" } }
			end)
			sessions.open("a", offer("Greeting"))
			expect(assert(sessions.current("a")).choices):toEqual({ "Accept", "Leave", "Bank" })
			expect(sessions.offer("a", 3)):toEqual({ kind = "service", name = "bank" })
			local selection = sessions.select("a", 3)
			assert(selection.ok)
			expect(selection.choice.offer):toEqual({ kind = "service", name = "bank" })
			expect(selection.choice.index):toBe(3)
			local plain = sessions.select("a", 1)
			assert(plain.ok)
			expect(plain.choice.offer):toBeNil()
		end)

		it("refreshes only the same speaker while in reach", function()
			local speaker: Speaker = { reach = true }
			local sessions, changes = harness()
			expect(sessions.refresh("a", offer("Early"))):toBe(false)
			sessions.open("a", offer("Greeting"), speaker)
			expect(sessions.refresh("a", offer("Other", "stranger"))):toBe(false)
			expect(sessions.refresh("a", offer("Updated"))):toBe(true)
			speaker.reach = false
			local refreshed, reason = sessions.refresh("a", offer("Late"))
			expect(refreshed):toBe(false)
			expect(reason):toBe("out_of_range")
			expect(sessions.current("a")):toBeNil()
			expect(changes):toEqual({ "a=Greeting", "a=Updated", "a=nil" })
		end)

		it("refuses selections in order of reach, open conversation and choice bounds", function()
			local speaker: Speaker = { reach = true }
			local sessions = harness()
			local idle = sessions.select("a", 1)
			expect(if idle.ok then nil else idle.reason):toBe("no_active_dialogue")
			sessions.open("a", offer("Greeting"), speaker)
			local indices: { unknown } = { 0, 3, 1.5, "1" }
			for _, index in indices do
				local refused = sessions.select("a", index)
				expect(if refused.ok then nil else refused.reason):toBe("invalid_choice_index")
			end
			speaker.reach = false
			local far = sessions.select("a", 1)
			expect(if far.ok then nil else far.reason):toBe("out_of_range")
			expect(sessions.current("a")):toBeNil()
		end)

		it("treats a conversation without a bound speaker as always in reach", function()
			local sessions = harness()
			sessions.open("a", offer("Letter"))
			expect(sessions.speaker("a")):toBeNil()
			expect(sessions.reachable("a")):toBe(true)
			expect(sessions.select("a", 1).ok):toBe(true)
			expect(sessions.sweep()):toEqual({})
		end)

		it("matches incoming requests against the open speaker", function()
			local sessions = harness()
			local ok, reason = sessions.matches("a", "keeper")
			expect(ok):toBe(false)
			expect(reason):toBe("no_active_dialogue")
			sessions.open("a", offer("Greeting"))
			ok, reason = sessions.matches("a", "stranger")
			expect(ok):toBe(false)
			expect(reason):toBe("npc_mismatch")
			ok, reason = sessions.matches("a", "keeper")
			expect(ok):toBe(true)
			expect(reason):toBeNil()
		end)

		it("issues a new token for each opening so hosts can detect replacement", function()
			local sessions = harness()
			sessions.open("a", offer("First"))
			local first = assert(sessions.token("a"))
			sessions.refresh("a", offer("Refreshed"))
			expect(sessions.token("a")):toBe(first)
			sessions.open("a", offer("Second"))
			expect(sessions.token("a") == first):toBe(false)
			sessions.close("a")
			expect(sessions.token("a")):toBeNil()
		end)

		it("sweeps out-of-reach speakers and reports active conversations", function()
			local near: Speaker = { reach = true }
			local far: Speaker = { reach = true }
			local sessions = harness()
			sessions.open("a", offer("Near"), near)
			sessions.open("b", offer("Far"), far)
			far.reach = false
			expect(sessions.sweep()):toEqual({ "b" })
			local active = sessions.active()
			expect(active.a.title):toBe("Near")
			expect(active.b):toBeNil()
		end)
	end)
end
