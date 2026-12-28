--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../../kernel/codec")
local Regional = require("./regional-admission")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Record = {
	matchId: string,
	sessionId: string?,
	fence: number,
	expiresAt: number,
	checkpoint: string?,
	admission: unknown,
}

local PLACE = 77
local RULES = Regional.rules({
	placeId = PLACE,
	capacity = 3,
	partyLimit = 2,
	idLimit = 64,
	reservationSeconds = 180,
	partySeconds = 60,
	reconnectSeconds = 120,
	allocationSeconds = 60,
	bootSeconds = 300,
})
local NOBODY: Regional.Authority = { fence = 0, expiresAt = 0 }
local OWNER: Regional.Authority = { sessionId = "job-1", fence = 4, expiresAt = 500 }
local SERVER: Regional.Server =
	{ privateServerId = "server-1", jobId = "job-1", matchmakingType = "default", fence = 4 }

local function request(userId: number, members: { number }?, partyId: string?, fence: number?): Regional.Request
	return {
		userId = userId,
		characterId = "body-" .. userId,
		routeId = "route-" .. userId,
		fence = fence or 1,
		matchmakingType = "default",
		partyId = partyId or "party-" .. userId,
		members = members or { userId },
	}
end

local function opened(): Regional.State
	local allocated = Result.unwrap(RULES.allocate(RULES.empty(), NOBODY, "default", "allocation-1", 0))
	return Result.unwrap(RULES.open(allocated, "allocation-1", "code-1", "server-1", 1))
end

local function joined(state: Regional.State, userId: number, now: number): Regional.State
	local reserved = Result.unwrap(RULES.reserve(state, OWNER, request(userId), now))
	return Result.unwrap(RULES.claim(reserved, OWNER, SERVER, request(userId), now))
end

local function copyRecord(raw: unknown): (Record?, string?)
	local row = Value.raw(raw)
	if row == nil then
		return nil, "record_invalid"
	end
	local matchId, fence, expiresAt = Value.opaque(row.matchId, 64), Value.whole(row.fence, 0, 100), row.expiresAt
	if matchId == nil or fence == nil or type(expiresAt) ~= "number" then
		return nil, "record_invalid"
	end
	return {
		matchId = matchId,
		sessionId = Value.opaque(row.sessionId, 64),
		fence = fence,
		expiresAt = expiresAt,
		checkpoint = Value.opaque(row.checkpoint, 64),
		admission = row.admission,
	},
		nil
end

local function scene()
	local data: { row: unknown } = { row = nil }
	local time = { now = 10 }
	local replies: { string } = {}
	local calls = { reserved = 0, sleeps = 0, ids = 0 }
	local host = Regional.host<<Record>>(RULES, {
		key = "region-a",
		store = {
			update = function(_key: string, transform: (unknown) -> unknown): Result.Result<unknown>
				local reply = table.remove(replies, 1)
				if reply == "write_pending" then
					return Result.fail(reply)
				end
				local nextValue = transform(Result.unwrap(Codec.copyData(data.row)))
				if nextValue == nil then
					return Result.fail("callback_cancelled")
				end
				data.row = Result.unwrap(Codec.copyData(nextValue))
				return if reply ~= nil then Result.fail(reply) else Codec.copyData(nextValue)
			end,
		},
		records = {
			copy = copyRecord,
			create = function(allocationId: string): Record
				return { matchId = "match:" .. allocationId, fence = 0, expiresAt = 0 }
			end,
			view = function(record: Record): (Regional.State?, Regional.Authority)
				return RULES.copy(record.admission) or nil,
					{ sessionId = record.sessionId, fence = record.fence, expiresAt = record.expiresAt }
			end,
			install = function(record: Record, state: Regional.State): Record
				local nextRecord = table.clone(record)
				nextRecord.admission = state
				return nextRecord
			end,
		},
		clock = function(): number
			return time.now
		end,
		id = function(): string
			calls.ids += 1
			return "allocation-" .. calls.ids
		end,
		reserveServer = function(): (string, string)
			calls.reserved += 1
			return "code-" .. calls.reserved, "server-" .. calls.reserved
		end,
		sleep = function(seconds: number)
			calls.sleeps += 1
			time.now += seconds
		end,
		retrySeconds = 1,
		maxAttempts = 4,
	})
	local function own(sessionId: string, fence: number, expiresAt: number)
		local record = assert(copyRecord(data.row))
		record.sessionId, record.fence, record.expiresAt = sessionId, fence, expiresAt
		record.checkpoint = "checkpoint"
		data.row = record
	end
	return { host = host, data = data, time = time, replies = replies, calls = calls, own = own }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("regional admission rules", function()
		it("holds a whole party's slots together and refuses the party that does not fit", function()
			local state = opened()
			local held = Result.unwrap(RULES.reserve(state, NOBODY, request(1, { 2, 1 }, "duo"), 10))
			expect(held.slots["1"].characterId):toBe("body-1")
			expect(held.slots["2"].characterId):toBeNil()
			expect(held.slots["1"].expiresAt):toBe(190)
			expect(held.slots["2"].expiresAt):toBe(70)
			expect(next(state.slots)):toBeNil()
			expect(Result.reason(RULES.reserve(held, NOBODY, request(3, { 3, 4 }, "pair"), 10))):toBe(
				"capacity_unavailable"
			)
			expect(Result.reason(RULES.reserve(held, NOBODY, request(2), 10))):toBe("slot_reserved")
			expect(Result.reason(RULES.reserve(held, NOBODY, request(2, { 2, 3 }, "duo"), 10))):toBe(
				"party_roster_changed"
			)
			local both = Result.unwrap(RULES.reserve(held, NOBODY, request(2, { 1, 2 }, "duo"), 20))
			expect(both.slots["2"].characterId):toBe("body-2")
			local later = Result.unwrap(RULES.reserve(held, NOBODY, request(3, { 3, 4 }, "pair"), 71))
			expect(later.slots["2"]):toBeNil()
		end)

		it("refuses malformed requests and rosters", function()
			local state = opened()
			expect(Result.reason(RULES.reserve(state, NOBODY, request(0), 10))):toBe("request_invalid")
			expect(Result.reason(RULES.reserve(state, NOBODY, request(1, { 2 }), 10))):toBe("roster_invalid")
			expect(Result.reason(RULES.reserve(state, NOBODY, request(1, { 1, 1 }), 10))):toBe("roster_invalid")
			expect(Result.reason(RULES.reserve(state, NOBODY, request(1, { 1, 2, 3 }), 10))):toBe("roster_invalid")
			expect(Result.reason(RULES.reserve(RULES.empty(), NOBODY, request(1), 10))):toBe("route_unavailable")
		end)

		it("claims a reservation once and only for its own ticket", function()
			local reserved = Result.unwrap(RULES.reserve(opened(), OWNER, request(1), 10))
			expect(Result.reason(RULES.claim(reserved, OWNER, SERVER, request(2), 11))):toBe("reservation_absent")
			expect(Result.reason(RULES.claim(reserved, OWNER, SERVER, request(1, nil, nil, 2), 11))):toBe(
				"reservation_mismatch"
			)
			expect(Result.reason(RULES.claim(reserved, OWNER, SERVER, request(1), 190))):toBe("reservation_expired")
			local claimed = Result.unwrap(RULES.claim(reserved, OWNER, SERVER, request(1), 11))
			expect(claimed.slots["1"].state):toBe("active")
			expect(Result.unwrap(RULES.claim(claimed, OWNER, SERVER, request(1), 12)).revision):toBe(claimed.revision)
			expect(Result.reason(RULES.reserve(claimed, OWNER, request(1), 12))):toBe("already_present")
		end)

		it("refuses every server that does not hold the region", function()
			local reserved = Result.unwrap(RULES.reserve(opened(), OWNER, request(1), 10))
			local function reason(server: Regional.Server, now: number): string?
				return Result.reason(RULES.claim(reserved, OWNER, server, request(1), now))
			end
			local function server(privateServerId: string, jobId: string, pool: string, fence: number): Regional.Server
				return { privateServerId = privateServerId, jobId = jobId, matchmakingType = pool, fence = fence }
			end
			expect(reason(server("server-2", "job-1", "default", 4), 11)):toBe("private_server_mismatch")
			expect(reason(server("server-1", "job-2", "default", 4), 11)):toBe("server_job_mismatch")
			expect(reason(server("server-1", "job-1", "other", 4), 11)):toBe("matchmaking_mismatch")
			expect(reason(server("server-1", "job-1", "default", 3), 11)):toBe("authority_fence_mismatch")
			expect(reason(SERVER, 500)):toBe("authority_lease_expired")
			expect(RULES.assign(reserved, server("server-1", "job-2", "default", 0)).ok):toBe(true)
			expect(Result.reason(RULES.assign(RULES.empty(), SERVER))):toBe("route_unavailable")
		end)

		it("keeps a dropped player's slot for the reconnect window", function()
			local active = joined(opened(), 1, 10)
			local dropped = Result.unwrap(RULES.depart(active, OWNER, SERVER, request(1), false, 20))
			expect(dropped.slots["1"].expiresAt):toBe(140)
			local back = Result.unwrap(RULES.reconnect(dropped, OWNER, SERVER, 1, 139))
			expect(assert(RULES.ticketOf(back, 1)).routeId):toBe("route-1")
			expect(Result.reason(RULES.reconnect(dropped, OWNER, SERVER, 1, 140))):toBe("reconnect_missing")
			local left = Result.unwrap(RULES.depart(active, OWNER, SERVER, request(1), true, 20))
			expect(left.slots["1"]):toBeNil()
			expect(Result.reason(RULES.depart(active, OWNER, SERVER, request(1, nil, nil, 9), true, 20))):toBe(
				"binding_mismatch"
			)
		end)

		it("carries players over to a new owner from the last renewed lease", function()
			local active = joined(opened(), 1, 10)
			local extended: Regional.Authority = { sessionId = "job-1", fence = 4, expiresAt = 2000 }
			local renewed = Result.unwrap(RULES.renew(active, extended, SERVER, 400))
			expect(renewed.slots["1"].ownerExpiresAt):toBe(2000)
			local heir: Regional.Authority = { sessionId = "job-2", fence = 5, expiresAt = 4000 }
			local server: Regional.Server =
				{ privateServerId = "server-1", jobId = "job-2", matchmakingType = "default", fence = 5 }
			expect(RULES.reconnect(renewed, heir, server, 1, 2119).ok):toBe(true)
			expect(Result.reason(RULES.reconnect(renewed, heir, server, 1, 2120))):toBe("reconnect_missing")
			expect(Result.reason(RULES.reconnect(active, heir, server, 1, 2119))):toBe("reconnect_missing")
		end)

		it("cancels an unused reservation, lets it rebind and never cancels a player inside", function()
			local reserved = Result.unwrap(RULES.reserve(opened(), OWNER, request(1), 10))
			local cancelled = Result.unwrap(RULES.cancel(reserved, request(1)))
			expect(Result.reason(RULES.claim(cancelled, OWNER, SERVER, request(1), 11))):toBe("reservation_cancelled")
			expect(Result.unwrap(RULES.cancel(cancelled, request(1))).revision):toBe(cancelled.revision)
			local rebound = Result.unwrap(RULES.reserve(cancelled, OWNER, request(1), 12))
			expect(RULES.claim(rebound, OWNER, SERVER, request(1), 13).ok):toBe(true)
			expect(Result.reason(RULES.cancel(joined(opened(), 1, 10), request(1)))):toBe("arrival_ambiguous")
		end)

		it("restores a departure within capacity and refuses a conflicting slot", function()
			local state = opened()
			local restored = Result.unwrap(RULES.restore(state, OWNER, SERVER, request(1), 10))
			expect(restored.slots["1"].state):toBe("active")
			expect(Result.unwrap(RULES.restore(restored, OWNER, SERVER, request(1), 11)).revision):toBe(
				restored.revision
			)
			expect(Result.reason(RULES.restore(restored, OWNER, SERVER, request(1, nil, nil, 2), 11))):toBe(
				"reservation_conflict"
			)
			local full = joined(joined(joined(state, 1, 10), 2, 10), 3, 10)
			expect(Result.reason(RULES.restore(full, OWNER, SERVER, request(4), 11))):toBe("capacity_unavailable")
		end)

		it("reads back its own state and refuses damaged state", function()
			local state = joined(opened(), 1, 10)
			local copied = assert(RULES.copy(Result.unwrap(Codec.copyData(state))))
			expect(copied):toEqual(state)
			local function damaged(change: (Value.Raw) -> ()): string?
				local raw = assert(Value.raw(Result.unwrap(Codec.copyData(state))))
				change(raw)
				return (select(2, RULES.copy(raw)))
			end
			expect(damaged(function(raw)
				raw.capacity = 9
			end)):toBe("capacity_mismatch")
			expect(damaged(function(raw)
				raw.route = {}
			end)):toBe("route_place_mismatch")
			expect(damaged(function(raw)
				raw.slots = { ["1"] = { state = "active" } }
			end)):toBe("slot_invalid")
			expect(damaged(function(raw)
				raw.revision = -1
			end)):toBe("admission_invalid")
		end)
	end)

	describe("regional admission host", function()
		it("allocates one server for the first request and reuses it for the next", function()
			local s = scene()
			local first = Result.unwrap(s.host.reserve(request(1)))
			local second = Result.unwrap(s.host.reserve(request(2)))
			expect(first.accessCode):toBe("code-1")
			expect(second.privateServerId):toBe("server-1")
			expect(second.record.matchId):toBe("match:allocation-1")
			expect(s.calls.reserved):toBe(1)
			s.own("job-1", 4, 500)
			local claimed = Result.unwrap(s.host.claim(request(1), SERVER))
			expect(claimed.checkpoint):toBe("checkpoint")
			expect(s.host.depart(request(1), SERVER, false).ok):toBe(true)
			expect(Result.unwrap(s.host.reconnect(1, SERVER)).characterId):toBe("body-1")
		end)

		it("waits out a pending write and repeats a reservation whose reply was lost", function()
			local s = scene()
			table.insert(s.replies, "write_pending")
			expect(s.host.reserve(request(1)).ok):toBe(true)
			expect(s.calls.sleeps):toBe(1)
			table.insert(s.replies, "reply_lost")
			expect(Result.reason(s.host.reserve(request(2)))):toBe("reply_lost")
			expect(s.host.reserve(request(2)).ok):toBe(true)
			expect(s.calls.reserved):toBe(1)
		end)

		it("waits for another server's allocation and gives up after its attempts", function()
			local s = scene()
			local pending = Result.unwrap(RULES.allocate(RULES.empty(), NOBODY, "default", "elsewhere", 10))
			s.data.row = { matchId = "match", fence = 0, expiresAt = 0, admission = pending }
			expect(Result.reason(s.host.reserve(request(1)))):toBe("allocation_pending")
			expect(s.calls.sleeps):toBe(3)
			expect(s.calls.reserved):toBe(0)
			s.time.now = 70
			expect(s.host.reserve(request(1)).ok):toBe(true)
		end)

		it("replaces the server once its owner is gone and its boot time has passed", function()
			local s = scene()
			assert(s.host.reserve(request(1)).ok)
			s.own("job-1", 4, 400)
			s.time.now = 401
			expect(Result.unwrap(s.host.reserve(request(2))).privateServerId):toBe("server-2")
			expect(s.calls.reserved):toBe(2)
		end)

		it("reports a region that was never opened", function()
			local s = scene()
			expect(Result.reason(s.host.claim(request(1), SERVER))):toBe("region_missing")
			expect(Result.reason(s.host.assign(SERVER))):toBe("region_missing")
		end)
	end)
end
