--!strict

local Bdd = require("@verify/src/bdd")
local Chat = require("./channels")
local Verify = require("@verify/src/core")

local function forged<T>(make: () -> T): T
	local _, value = pcall(make)
	return value
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("channels", function()
		local function member(id: number, realm: string, group: unknown): Chat.Member
			return { id = id, realm = realm, party = group, guild = group, warband = group }
		end
		it("membership preserves proximity, realm, group and private pair boundaries", function()
			local speaker = member(1, "realm", "group")
			local listener = member(2, "realm", "group")
			local stranger = member(3, "other", "other")
			for _, audience in { "say", "realm", "party", "guild", "warband", "whisper" } do
				local rule: Chat.Rule = { audience = audience, sameRealm = true, selfDelivery = false }
				expect(Chat.allows(rule, speaker, listener, true, { 1, 2 })):toBe(true)
				expect(Chat.allows(rule, speaker, stranger, true, { 1, 2 })):toBe(false)
				listener.realm = ""
				expect(Chat.allows(rule, speaker, listener, true, { 1, 2 })):toBe(false)
				listener.realm = "realm"
			end
			expect(
				Chat.allows({ audience = "say", sameRealm = true, selfDelivery = false }, speaker, listener, false, nil)
			):toBe(false)
			for _, audience in { "party", "guild", "warband" } do
				local rule: Chat.Rule = { audience = audience, sameRealm = true, selfDelivery = false }
				expect(Chat.allows(rule, member(1, "r", nil), member(2, "r", nil), true, nil)):toBe(false)
				expect(Chat.allows(rule, member(1, "r", ""), member(2, "r", ""), true, nil)):toBe(false)
			end
			expect(
				Chat.allows(
					{ audience = "whisper", sameRealm = false, selfDelivery = false },
					speaker,
					stranger,
					false,
					{ 1, 3 }
				)
			):toBe(true)
			expect(
				Chat.allows(
					{ audience = "whisper", sameRealm = false, selfDelivery = false },
					speaker,
					listener,
					true,
					nil
				)
			):toBe(false)
		end)
		it("declares a game's own audience names over the same membership checks", function()
			local function declared(): { [string]: Chat.Rule }
				return {
					team = { audience = "party", sameRealm = false, selfDelivery = true },
					nearby = { audience = "say", sameRealm = true, selfDelivery = false },
					lobby = { audience = "realm", sameRealm = true, selfDelivery = true },
					direct = { audience = "whisper", sameRealm = false, selfDelivery = false },
				}
			end
			local rules = declared()
			local audiences = Chat.audiences(rules)
			expect(audiences.names()):toEqual({ "direct", "lobby", "nearby", "team" })
			expect(table.isfrozen(audiences.names())):toBe(true)
			local team = assert(audiences.rule("team"))
			expect(team):toEqual({ audience = "party", sameRealm = false, selfDelivery = true })
			expect(table.isfrozen(team) and team ~= rules.team):toBe(true)
			local speaker, ally, stranger =
				member(1, "realm", "group"), member(2, "realm", "group"), member(3, "other", "other")
			for name, rule in declared() do
				for _, listener in { speaker, ally, stranger } do
					for _, reachable in { true, false } do
						for _, pair in { { 1, 2 }, { 1, 3 } } do
							expect(audiences.allows(name, speaker, listener, reachable, pair)):toBe(
								Chat.allows(rule, speaker, listener, reachable, pair)
							)
						end
					end
				end
			end
			expect(audiences.allows("team", speaker, ally, false)):toBe(true)
			expect(audiences.allows("team", speaker, stranger, true)):toBe(false)
			expect(audiences.allows("nearby", speaker, ally, true)):toBe(true)
			expect(audiences.allows("nearby", speaker, ally, false)):toBe(false)
			expect(audiences.allows("direct", speaker, stranger, false, { 1, 3 })):toBe(true)
			for _, name in { "party", "Team", "squad", "", 1, true, {} } do
				expect(audiences.rule(name)):toBeNil()
				expect(audiences.allows(name, speaker, ally, true, { 1, 2 })):toBe(false)
			end
			expect(audiences.rule(nil)):toBeNil()
			expect(audiences.allows(nil, speaker, speaker, true, { 1, 1 })):toBe(false)
			rules.team.audience = "realm"
			rules.squad = { audience = "realm", sameRealm = false, selfDelivery = true }
			rules.lobby = nil
			expect(assert(audiences.rule("team")).audience):toBe("party")
			expect(audiences.rule("squad")):toBeNil()
			expect(audiences.rule("lobby") ~= nil):toBe(true)
			expect(audiences.names()):toEqual({ "direct", "lobby", "nearby", "team" })
			expect(Chat.audiences({}).names()):toEqual({})
		end)
		it("refuses an audience declaration with an empty name or a malformed rule", function()
			local kinds: { [string]: Chat.Audience } = { party = "party" }
			local flags: { [string]: boolean } = { on = true }
			expect(function()
				Chat.audiences({ [""] = { audience = "party", sameRealm = true, selfDelivery = true } })
			end):toThrowMatching("invalid channel name")
			expect(function()
				Chat.audiences({ team = { audience = kinds.squad, sameRealm = true, selfDelivery = true } })
			end):toThrowMatching("invalid channel rule: team")
			expect(function()
				Chat.audiences({ team = { audience = kinds.party, sameRealm = flags.missing, selfDelivery = true } })
			end):toThrowMatching("invalid channel rule: team")
			expect(function()
				Chat.audiences({ team = { audience = kinds.party, sameRealm = true, selfDelivery = flags.missing } })
			end):toThrowMatching("invalid channel rule: team")
			expect(
				Chat.audiences({ team = { audience = kinds.party, sameRealm = flags.on, selfDelivery = flags.on } })
					.names()
			):toEqual({
				"team",
			})
		end)
		it("trims in place to the newest lines for every limit and returns the older lines in order", function()
			local cases: { { limit: number, kept: { number }, dropped: { number } } } = {
				{ limit = -math.huge, kept = {}, dropped = { 1, 2, 3, 4 } },
				{ limit = -1, kept = {}, dropped = { 1, 2, 3, 4 } },
				{ limit = -0.5, kept = {}, dropped = { 1, 2, 3, 4 } },
				{ limit = 0, kept = {}, dropped = { 1, 2, 3, 4 } },
				{ limit = 1, kept = { 4 }, dropped = { 1, 2, 3 } },
				{ limit = 2, kept = { 3, 4 }, dropped = { 1, 2 } },
				{ limit = 2.5, kept = { 3, 4 }, dropped = { 1, 2 } },
				{ limit = 3, kept = { 2, 3, 4 }, dropped = { 1 } },
				{ limit = 4, kept = { 1, 2, 3, 4 }, dropped = {} },
				{ limit = 5, kept = { 1, 2, 3, 4 }, dropped = {} },
				{ limit = math.huge, kept = { 1, 2, 3, 4 }, dropped = {} },
				{ limit = math.nan, kept = { 1, 2, 3, 4 }, dropped = {} },
			}
			for _, case in cases do
				local lines = { 1, 2, 3, 4 }
				local dropped = Chat.trim(lines, case.limit)
				expect(lines):toEqual(case.kept)
				expect(dropped):toEqual(case.dropped)
				expect(dropped ~= lines):toBe(true)
				expect(Chat.trim({}, case.limit)):toEqual({})
			end
			local module = forged(function(): { [string]: unknown }
				error(Chat, 0)
			end)
			expect(module.keep):toBeNil()
			expect(module.trim):toBe(Chat.trim)
		end)
		it("allows nobody on an audience it does not know, even the speaker", function()
			local speaker = member(1, "realm", "group")
			local listener = member(2, "realm", "group")
			local known: Chat.Rule = { audience = "whisper", sameRealm = false, selfDelivery = true }
			expect(Chat.allows(known, speaker, listener, true, { 1, 2 })):toBe(true)
			expect(Chat.allows(known, speaker, speaker, true, nil)):toBe(true)
			local kinds: { [string]: Chat.Audience } = {}
			for _, name in { "trade", "Whisper", "" } do
				kinds[name] = forged(function(): Chat.Audience
					error(name, 0)
				end)
				expect(kinds[name]):toBe(name)
			end
			for _, name in { "trade", "Whisper", "", "absent" } do
				local unknown: Chat.Rule = { audience = kinds[name], sameRealm = false, selfDelivery = true }
				expect(Chat.allows(unknown, speaker, listener, true, { 1, 2 })):toBe(false)
				expect(Chat.allows(unknown, speaker, speaker, true, { 1, 1 })):toBe(false)
			end
		end)
		it("empties the list and returns for a negative limit", function()
			for _, limit in { -1, -0.5, -math.huge } do
				local lines = { 1, 2, 3 }
				expect(Chat.trim(lines, limit)):toEqual({ 1, 2, 3 })
				expect(lines):toEqual({})
				expect(Chat.trim(lines, limit)):toEqual({})
			end
		end)
		it("history windows and count bounds preserve ordering", function()
			local lines = { 1, 2, 3, 4 }
			expect(Chat.trim(lines, 2)):toEqual({ 1, 2 })
			expect(lines):toEqual({ 3, 4 })
			expect(Chat.window({ 1, 2, 3, 4, 5 }, 4, 2, function(line: number): number
				return line
			end)):toEqual({ 2, 3, 4 })
		end)
		it("sender budget rejects bursts and refills against the supplied clock", function()
			local budget = { capacity = 2, refillPerSec = 1 }
			local allowed, bucket = Chat.consume(nil, budget, 1)
			expect(allowed):toBe(true)
			allowed, bucket = Chat.consume(bucket, budget, 1)
			expect(allowed):toBe(true)
			allowed, bucket = Chat.consume(bucket, budget, 1)
			expect(allowed):toBe(false)
			local before = bucket.tokens
			allowed, bucket = Chat.consume(bucket, budget, 0)
			expect(allowed):toBe(false)
			expect(bucket.tokens):toBe(before)
			allowed, bucket = Chat.consume(bucket, budget, 3)
			expect(allowed):toBe(true)
			for _, cost in { -1, math.nan } do
				local refused, same = Chat.consume(bucket, budget, 3, cost)
				expect(refused):toBe(false)
				expect(same):toEqual(bucket)
				local fresh, full = Chat.consume(nil, budget, 3, cost)
				expect(fresh):toBe(false)
				expect(full):toEqual({ tokens = 2, lastRefill = 3 })
			end
		end)
		it("commands and private channel names use supplied vocabulary", function()
			local scope, text = Chat.parse(" /P hello ", { p = "party" })
			expect(scope):toBe("party")
			expect(text):toBe("hello")
			scope, text = Chat.parse("/unknown hello", { p = "party" })
			expect(scope):toBeNil()
			expect(text):toBe("/unknown hello")
			expect(Chat.pairName("private_", 9, 2)):toBe("private_2_9")
		end)
	end)
end
