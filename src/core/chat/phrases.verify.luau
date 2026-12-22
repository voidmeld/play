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
			assert(admitted ~= nil and open ~= nil)
			expect(table.isfrozen(admitted) and table.isfrozen(open)):toBe(true)
		end)

		it("refuses a channel that is not a bounded name, without spending budget", function()
			local law = Phrases.rules(preset())
			local held: Channels.Bucket = { tokens = 2, lastRefill = 4 }
			local names: { [string]: string } = { longest = string.rep("c", 24), overlong = string.rep("c", 25) }
			local function refused(phraseId: string, channel: string)
				local admitted, reason, bucket = law.admit(held, budget, 5, phraseId, channel)
				expect(admitted):toBeNil()
				expect(reason):toBe("channel_invalid")
				expect(bucket):toBe(held)
			end
			for _, phraseId in { "hello", "ready" } do
				refused(phraseId, names.overlong)
				refused(phraseId, "")
				refused(phraseId, names.missing)
			end
			expect(names.missing):toBeNil()
			expect(held):toEqual({ tokens = 2, lastRefill = 4 })
			local longest, _, spent = law.admit(held, budget, 5, "hello", names.longest)
			assert(longest ~= nil)
			expect(longest.channel):toBe(names.longest)
			expect(spent):toEqual({ tokens = 1, lastRefill = 5 })
			local unknown, unknownReason = law.admit(held, budget, 5, "missing", names.overlong)
			expect(unknown):toBeNil()
			expect(unknownReason):toBe("phrase_unknown")
			expect(law.catalog(names.overlong)):toEqual({})
			expect(law.catalog("")):toEqual({})
			expect(#law.catalog(names.longest)):toBe(1)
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
			local early, earlyReason, partly = law.admit(afterRefusal, budget, 10.5, "ready", "team")
			expect(early):toBeNil()
			expect(earlyReason):toBe("rate_limited")
			expect(partly):toEqual({ tokens = 0.5, lastRefill = 10.5 })
			expect(afterRefusal):toEqual({ tokens = 0, lastRefill = 10 })
			local third, _, afterRefill = law.admit(partly, budget, 11, "ready", "team")
			expect(third ~= nil):toBe(true)
			expect(afterRefill):toEqual({ tokens = 0, lastRefill = 11 })
			local costly, costReason, untouched = law.admit(nil, budget, 20, "ready", "team", 3)
			expect(costly):toBeNil()
			expect(costReason):toBe("rate_limited")
			expect(untouched):toEqual({ tokens = 2, lastRefill = 20 })
			local double, _, drained = law.admit(nil, budget, 20, "ready", "team", 2)
			expect(double ~= nil):toBe(true)
			expect(drained):toEqual({ tokens = 0, lastRefill = 20 })
			local free, _, same = law.admit(drained, budget, 20, "ready", "team", 0)
			expect(free ~= nil):toBe(true)
			expect(same):toEqual({ tokens = 0, lastRefill = 20 })
		end)

		it("raises on a cost that is negative or not finite, so no call mints budget", function()
			local law = Phrases.rules(preset())
			for _, cost in { -1, math.nan, math.huge } do
				expect(function()
					law.admit(nil, budget, 10, "ready", "team", cost)
				end):toThrowMatching("invalid phrase cost")
				expect(function()
					law.admit(nil, budget, 10, "missing", "team", cost)
				end):toThrowMatching("invalid phrase cost")
			end
		end)

		it("lists the catalog in the supplied order, whole or for one channel", function()
			local config = preset()
			local law = Phrases.rules(config)
			expect(law.catalog()):toEqual(config.phrases)
			expect(law.catalog()):toEqual(law.catalog())
			local ids: { string } = {}
			for _, phrase in law.catalog("lobby") do
				table.insert(ids, phrase.id)
			end
			expect(ids):toEqual({ "hello", "thanks" })
			local _, raised = pcall(function(): { [string]: unknown }
				error(Phrases, 0)
			end)
			local module: { [string]: unknown } = raised
			expect(module.catalog):toBeNil()
			expect(module.rules):toBe(Phrases.rules)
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

	it("returns a frozen phrase rule set", function()
		expect(table.isfrozen(Phrases.rules(preset()))):toBe(true)
	end)
end
