--!strict
local Bdd = require("@verify/src/bdd")
local Pairing = require("./pairing")
local Search = require("./search")
local Verify = require("@verify/src/core")

type Entry = Search.Ticket
type Pair = Pairing.Pair<Entry>
type Ticket = Pairing.Ticket<Entry>
local function entry(id: string, user: number): Entry
	return { id = id, userId = user, rating = 900, createdAt = 10, expiresAt = 20 }
end
local function memory<T>(rows: { [string]: T }, write: (string) -> (boolean, boolean)): Pairing.Store<T>
	return {
		get = function(id: string): (boolean, T?)
			return true, rows[id]
		end,
		update = function(id: string, transform: (T?) -> T?): (boolean, T?)
			local apply, respond = write(id)
			if not apply then
				return false, nil
			end
			transform(rows[id])
			local value = transform(rows[id])
			if value then
				rows[id] = value
			end
			return respond, if respond then value else nil
		end,
	}
end

local function fixture()
	local state = {
		at = 10,
		fail = 0,
		after = false,
		writes = 0,
		allowed = true,
		creates = 0,
		pending = false,
		deny = false,
		released = 0,
	}
	local tickets: { [string]: Ticket } = {}
	local pairs: { [string]: Pair } = {}
	local function write(_id: string): (boolean, boolean)
		state.writes += 1
		local failed = state.writes == state.fail
		return not failed or state.after, not failed
	end
	local function success(_pair: Pair): Pairing.Effect
		return { ok = true, code = "OK" }
	end
	local config: Pairing.Config<Entry> = {
		tickets = memory(tickets, write),
		pairs = memory(pairs, write),
		now = function()
			return state.at
		end,
		project = function(a)
			return a
		end,
		equal = function(a, b)
			return a.id == b.id
				and a.userId == b.userId
				and a.rating == b.rating
				and a.createdAt == b.createdAt
				and a.expiresAt == b.expiresAt
		end,
		compatible = function(a, b, at)
			return at >= math.max(a.createdAt, b.createdAt) and at < math.min(a.expiresAt, b.expiresAt)
		end,
		eligible = function(_a, _b)
			return state.allowed
		end,
		create = function(pair)
			assert(pair.phase == "committed" and pair.searches[1].userId < pair.searches[2].userId)
			state.creates += 1
			return { ok = not state.pending, code = if state.pending then "PENDING" else "CREATED" }
		end,
		guard = {
			reserve = function(_pair)
				return { ok = not state.deny, code = "DENIED" }
			end,
			complete = success,
			release = function(pair)
				state.released += 1
				return success(pair)
			end,
			denied = function(code)
				return code == "DENIED"
			end,
		},
	}
	local api = Pairing.new(config)
	assert(api.enqueue(entry("a", 2)).ok and api.enqueue(entry("b", 1)).ok)
	state.writes = 0
	return api, state, config, tickets, pairs
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local it, expect = test.it, test.expect
	test.describe("pair recovery", function()
		it("replays missing replies at each of seven writes in either player order", function()
			for _, after in { false, true } do
				for i = 1, 7 do
					local api, state, config, tickets, pairs = fixture()
					state.fail, state.after = i, after
					expect(api.claim("m", { "a", "b" }, 5).code):toBe("PERSISTENCE")
					local other = Pairing.new(config)
					expect(other.claim("m", { "b", "a" }, 5).matchId):toBe("m")
					expect(other.repair("m").ok):toBe(true)
					expect(tickets.a.state):toBe("matched")
					expect(tickets.b.pairId):toBe("m")
					expect(pairs.m.phase):toBe("complete")
					expect(other.claim("m", { "a", "b" }, 6).code):toBe("CONFLICT")
				end
			end
		end)
		it("keeps cancellation final and releases only the losing claim", function()
			local api, state = fixture()
			expect(api.cancel(1, "a").code):toBe("FORBIDDEN")
			expect(api.cancel(2, "a").code):toBe("CANCELLED")
			expect(api.claim("m", { "a", "b" }, 1).code):toBe("ABORTED")
			expect(api.enqueue(entry("a", 2)).code):toBe("CANCELLED")
			expect(api.get(1, "b").code):toBe("OPEN")
			expect(state.creates):toBe(0)
		end)
		it("rejects mismatched keys and ambiguous final readbacks", function()
			local api, _, config, tickets = fixture()
			tickets.wrong = tickets.a
			expect(function()
				api.get(2, "wrong")
			end):toThrow()
			local save = config.pairs.update
			config.pairs.update = function(id: string, transform: (Pair?) -> Pair?): (boolean, Pair?)
				local ok, row = save(id, transform)
				if row and row.phase == "complete" then
					return true, nil
				end
				return ok, row
			end
			expect(api.claim("m", { "a", "b" }, 7).ok):toBe(false)
			expect(api.repair("m").matchId):toBe("m")
		end)
		it("finishes committed consent after expiry while rejecting a competing claim", function()
			local api, state = fixture()
			state.pending = true
			expect(api.claim("m", { "a", "b" }, 7).code):toBe("PENDING")
			expect(api.cancel(2, "a").blockedBy):toBe("m")
			expect(api.claim("other", { "a", "b" }, 8).code):toBe("ABORTED")
			state.allowed, state.pending, state.at = false, false, 30
			expect(api.repair("m").ok):toBe(true)
			expect(api.get(2, "a").matchId):toBe("m")
			expect(api.repair("other").ok):toBe(false)
		end)
		it("aborts denied reservations before creating a match", function()
			local api, state = fixture()
			state.deny = true
			expect(api.claim("m", { "a", "b" }, 7).code):toBe("ABORTED")
			expect(state.released):toBe(1)
			expect(state.creates):toBe(0)
			expect(api.get(2, "a").code):toBe("OPEN")
		end)
	end)

	it("returns a frozen pairing API", function()
		local api = fixture()
		expect(table.isfrozen(api)):toBe(true)
	end)
end
