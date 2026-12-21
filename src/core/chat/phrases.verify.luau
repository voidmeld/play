--!strict

local Bdd = require("@verify/src/bdd")
local Channels = require("./channels")
local Phrases = require("./phrases")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local function preset(): Phrases.Config
	return {
		maximumPhrases = 8,
		maximumLength = 24,
		phrases = {
			{ id = "hello", text = "phrase.hello", category = "greeting" },
			{ id = "ready", text = "Ready!", channels = { "team" } },
			{ id = "thanks", text = "phrase.thanks", category = "greeting", channels = { "team", "lobby" } },
		},
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("chat phrases", function()
		local budget: Channels.Budget = { capacity = 2, refillPerSec = 1 }

		it("admits a listed phrase with its text and category for the requested channel", function()
			local law = Phrases.rules(preset())
			local admitted, reason, bucket = law.admit(nil, budget, 10, "thanks", "lobby")
			expect(admitted):toEqual({ id = "thanks", channel = "lobby", text = "phrase.thanks", category = "greeting" })
			expect(reason):toBeNil()
			expect(bucket):toEqual({ tokens = 1, lastRefill = 10 })
			local open = law.admit(nil, budget, 10, "hello", "anywhere")
			expect(open):toEqual({ id = "hello", channel = "anywhere", text = "phrase.hello", category = "greeting" })
		end)

		it("refuses an unknown phrase id without spending budget", function()
			local law = Phrases.rules(preset())
			local held: Channels.Bucket = { tokens = 1, lastRefill = 4 }
			local admitted, reason, bucket = law.admit(held, budget, 5, "missing", "team")
			expect(admitted):toBeNil()
			expect(reason):toBe("phrase_unknown")
			expect(bucket):toBe(held)
			local fresh, freshReason, none = law.admit(nil, budget, 5, "", "team")
			expect(fresh):toBeNil()
			expect(freshReason):toBe("phrase_unknown")
			expect(none):toBeNil()
		end)

		it("refuses a phrase outside its allowed channels without spending budget", function()
			local law = Phrases.rules(preset())
			local held: Channels.Bucket = { tokens = 2, lastRefill = 4 }
			local admitted, reason, bucket = law.admit(held, budget, 5, "ready", "lobby")
			expect(admitted):toBeNil()
			expect(reason):toBe("channel_not_allowed")
			expect(bucket):toBe(held)
			expect(held):toEqual({ tokens = 2, lastRefill = 4 })
		end)

		it("draws phrases and free text from one sender budget", function()
			local law = Phrases.rules(preset())
			local spoke, bucket = Channels.consume(nil, budget, 10)
			expect(spoke):toBe(true)
			local first, _, afterPhrase = law.admit(bucket, budget, 10, "ready", "team")
			expect(first ~= nil):toBe(true)
			assert(afterPhrase ~= nil)
			expect(afterPhrase.tokens):toBe(0)
			local text = Channels.consume(afterPhrase, budget, 10)
			expect(text):toBe(false)
			local second, reason, afterRefusal = law.admit(afterPhrase, budget, 10, "ready", "team")
			expect(second):toBeNil()
			expect(reason):toBe("rate_limited")
			expect(afterRefusal):toEqual({ tokens = 0, lastRefill = 10 })
			local third, _, afterRefill = law.admit(afterRefusal, budget, 11, "ready", "team")
			expect(third ~= nil):toBe(true)
			expect(afterRefill):toEqual({ tokens = 0, lastRefill = 11 })
			local costly, costReason = law.admit(nil, budget, 20, "ready", "team", 3)
			expect(costly):toBeNil()
			expect(costReason):toBe("rate_limited")
		end)

		it("lists the catalog in the supplied order, whole or for one channel", function()
			local config = preset()
			local law = Phrases.rules(config)
			expect(law.catalog()):toEqual(config.phrases)
			expect(law.catalog()):toEqual(law.catalog())
			expect(Phrases.catalog(config)):toEqual(config.phrases)
			local ids: { string } = {}
			for _, phrase in Phrases.catalog(config, "lobby") do
				table.insert(ids, phrase.id)
			end
			expect(ids):toEqual({ "hello", "thanks" })
			expect(#law.catalog("team")):toBe(3)
			expect(#law.catalog() <= config.maximumPhrases):toBe(true)
		end)

		it("rejects invalid configuration", function()
			local function with(change: (Phrases.Config) -> ()): () -> ()
				return function()
					local changed = preset()
					change(changed)
					Phrases.rules(changed)
				end
			end
			expect(with(function(changed)
				changed.maximumPhrases = 0
			end)):toThrowMatching("invalid phrase limit")
			expect(with(function(changed)
				changed.maximumLength = 1.5
			end)):toThrowMatching("invalid phrase length limit")
			expect(with(function(changed)
				changed.maximumPhrases = 2
			end)):toThrowMatching("invalid phrase list")
			expect(with(function(changed)
				changed.phrases[1].id = ""
			end)):toThrowMatching("invalid phrase id")
			expect(with(function(changed)
				changed.phrases[2].id = "hello"
			end)):toThrowMatching("duplicate phrase id: hello")
			expect(with(function(changed)
				changed.phrases[1].text = string.rep("a", 25)
			end)):toThrowMatching("invalid phrase text: hello")
			expect(with(function(changed)
				changed.phrases[1].category = ""
			end)):toThrowMatching("invalid phrase category: hello")
			expect(with(function(changed)
				changed.phrases[2].channels = { "team", "team" }
			end)):toThrowMatching("invalid phrase channels: ready")
			expect(with(function(changed)
				changed.phrases[2].channels = { "" }
			end)):toThrowMatching("invalid phrase channels: ready")
		end)

		it("keeps its own copy of the list and never changes borrowed values", function()
			local config = preset()
			local law = Phrases.rules(config)
			local listed = law.catalog()
			listed[1].text = "changed"
			table.remove(listed, 2)
			config.phrases[2].text = "changed"
			table.insert(config.phrases[3].channels or {}, "world")
			expect(law.catalog()):toEqual(preset().phrases)
			local held: Channels.Bucket = Value.freezeDeep({ tokens = 2, lastRefill = 0 })
			local admitted, _, bucket = law.admit(held, budget, 0, "ready", "team")
			assert(admitted ~= nil)
			expect(admitted.text):toBe("Ready!")
			expect(bucket ~= held):toBe(true)
			expect(held.tokens):toBe(2)
			local refused = law.admit(nil, budget, 0, "thanks", "world")
			expect(refused):toBeNil()
		end)
	end)
end
