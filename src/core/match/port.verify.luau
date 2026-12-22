--!strict

local Bdd = require("@verify/src/bdd")
local Fixture = require("../../../tools/fixtures/persistence/port")
local Hosted = require("../../../tools/fixtures/persistence/store")
local Invitations = require("./invitations")
local Kernel = require("../../kernel/store")
local Leaderboard = require("./leaderboard")
local Pairing = require("./pairing")
local Port = require("./port")
local Result = require("../../kernel/result")
local Search = require("./search")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Entry = Search.Ticket
type Ticket = Pairing.Ticket<Entry>
type Pair = Pairing.Pair<Entry>
type Offer = Invitations.Entry<string, string>
type Reference = Invitations.Reference<string, string>
type Mail = Invitations.Mailbox<string, string>
type Outbox = Invitations.Outbox<string, string>

local function prefixed(prefix: string): (id: string) -> string
	return function(id: string): string
		return prefix .. id
	end
end

local function memory(rows: { [string]: unknown }, healthy: () -> boolean, runs: number?): Port.Store
	return {
		get = function(id: string): (boolean, unknown)
			if not healthy() then
				return false, nil
			end
			return true, rows[id]
		end,
		update = function(id: string, transform: (unknown) -> unknown?): (boolean, unknown)
			if not healthy() then
				return false, nil
			end
			local value: unknown = nil
			for _ = 1, runs or 1 do
				value = transform(rows[id])
			end
			if value ~= nil then
				rows[id] = value
			end
			return true, rows[id]
		end,
	}
end

local function scripted(
	update: (key: string, transform: Kernel.Transform) -> Result.Result<Kernel.Readback>
): Kernel.Port
	return {
		read = function(_key: string): Result.Result<Kernel.Readback>
			return Result.fail("read_failed")
		end,
		update = update,
	}
end

local function add(amount: number): (unknown) -> unknown
	return function(current: unknown): unknown
		return (if type(current) == "number" then current else 0) + amount
	end
end

local function cancel(_current: unknown): unknown
	return nil
end

local function entry(id: string, user: number, createdAt: number): Entry
	return { id = id, userId = user, rating = 900, createdAt = createdAt, expiresAt = createdAt + 10 }
end

local function entryOf(stored: unknown): Entry?
	local fields =
		Value.record(stored, { id = true, userId = true, rating = true, createdAt = true, expiresAt = true }, true)
	if fields == nil then
		return nil
	end
	local id, userId, rating = fields.id, fields.userId, fields.rating
	local createdAt, expiresAt = fields.createdAt, fields.expiresAt
	if
		type(id) ~= "string"
		or type(userId) ~= "number"
		or type(rating) ~= "number"
		or type(createdAt) ~= "number"
		or type(expiresAt) ~= "number"
	then
		return nil
	end
	return { id = id, userId = userId, rating = rating, createdAt = createdAt, expiresAt = expiresAt }
end

local function ticketOf(stored: unknown): Ticket?
	local fields = Value.record(stored, { schemaVersion = true, search = true, state = true, pairId = true })
	if fields == nil or fields.schemaVersion ~= 1 then
		return nil
	end
	local search, pairId = entryOf(fields.search), fields.pairId
	if search == nil or (pairId ~= nil and type(pairId) ~= "string") then
		return nil
	end
	local ticket: Ticket = { schemaVersion = 1, search = search, state = "open", pairId = pairId }
	if fields.state == "reserved" then
		ticket.state = "reserved"
	elseif fields.state == "matched" then
		ticket.state = "matched"
	elseif fields.state == "cancelled" then
		ticket.state = "cancelled"
	elseif fields.state == "expired" then
		ticket.state = "expired"
	elseif fields.state ~= "open" then
		return nil
	end
	return ticket
end

local function pairOf(stored: unknown): Pair?
	local fields = Value.record(
		stored,
		{ schemaVersion = true, id = true, createdAt = true, searches = true, seed = true, phase = true },
		true
	)
	if fields == nil or fields.schemaVersion ~= 1 then
		return nil
	end
	local id, createdAt, seed = fields.id, fields.createdAt, fields.seed
	local searches = Value.dense(fields.searches, 2)
	if type(id) ~= "string" or type(createdAt) ~= "number" or type(seed) ~= "number" or searches == nil then
		return nil
	end
	local first, second = entryOf(searches[1]), entryOf(searches[2])
	if first == nil or second == nil then
		return nil
	end
	local pair: Pair = {
		schemaVersion = 1,
		id = id,
		createdAt = createdAt,
		searches = { first, second },
		seed = seed,
		phase = "preparing",
	}
	if fields.phase == "aborted" then
		pair.phase = "aborted"
	elseif fields.phase == "committed" then
		pair.phase = "committed"
	elseif fields.phase == "complete" then
		pair.phase = "complete"
	elseif fields.phase ~= "preparing" then
		return nil
	end
	return pair
end

local function ledgerOf(stored: unknown): Leaderboard.Ledger
	local known = Leaderboard.empty()
	if stored == nil then
		return known
	end
	local fields = assert(Value.raw(stored))
	assert(type(fields.points) == "number" and type(fields.achievedAt) == "number")
	known.points, known.achievedAt = fields.points, fields.achievedAt
	for key, value in assert(Value.raw(fields.receipts)) do
		assert(type(key) == "string" and value == true)
		known.receipts[key] = true
	end
	for key, value in assert(Value.raw(fields.opponents)) do
		assert(type(key) == "string" and type(value) == "string")
		known.opponents[key] = value
	end
	return known
end

local function offerOf(stored: unknown): Offer?
	local fields = Value.record(stored, {
		mode = true,
		language = true,
		sourceMatchId = true,
		id = true,
		createdAt = true,
		from = true,
		to = true,
		senderName = true,
		matchId = true,
		expiresAt = true,
		status = true,
		seed = true,
		ready = true,
	})
	if fields == nil then
		return nil
	end
	local mode, language, sourceMatchId, id = fields.mode, fields.language, fields.sourceMatchId, fields.id
	local createdAt, from, to, expiresAt, seed = fields.createdAt, fields.from, fields.to, fields.expiresAt, fields.seed
	local senderName, matchId, ready = fields.senderName, fields.matchId, fields.ready
	if
		type(mode) ~= "string"
		or type(language) ~= "string"
		or (sourceMatchId ~= nil and type(sourceMatchId) ~= "string")
		or type(id) ~= "string"
		or type(createdAt) ~= "number"
		or type(from) ~= "number"
		or type(to) ~= "number"
		or type(expiresAt) ~= "number"
		or type(seed) ~= "number"
		or type(senderName) ~= "string"
		or type(matchId) ~= "string"
		or type(ready) ~= "boolean"
	then
		return nil
	end
	local offer: Offer = {
		mode = mode,
		language = language,
		sourceMatchId = sourceMatchId,
		id = id,
		createdAt = createdAt,
		from = from,
		to = to,
		senderName = senderName,
		matchId = matchId,
		expiresAt = expiresAt,
		status = "pending",
		seed = seed,
		ready = ready,
	}
	if fields.status == "accepted" then
		offer.status = "accepted"
	elseif fields.status == "declined" then
		offer.status = "declined"
	elseif fields.status == "cancelled" then
		offer.status = "cancelled"
	elseif fields.status ~= "pending" then
		return nil
	end
	return offer
end

local function mailOf(owner: number, stored: unknown): Mail?
	local box: Mail = { schemaVersion = 1, allowed = true, blocked = {}, entries = {} }
	if stored == nil then
		return box
	end
	local fields = Value.record(stored, { schemaVersion = true, allowed = true, blocked = true, entries = true }, true)
	if fields == nil or fields.schemaVersion ~= 1 or type(fields.allowed) ~= "boolean" then
		return nil
	end
	box.allowed = fields.allowed
	local blocked, entries = Value.raw(fields.blocked), Value.raw(fields.entries)
	if blocked == nil or entries == nil then
		return nil
	end
	for peer, value in blocked do
		if type(peer) ~= "string" or value ~= true then
			return nil
		end
		box.blocked[peer] = true
	end
	for id, value in entries do
		local offer = offerOf(value)
		if type(id) ~= "string" or offer == nil or offer.id ~= id or offer.to ~= owner then
			return nil
		end
		box.entries[id] = offer
	end
	return box
end

local function sentOf(_owner: number, stored: unknown): Outbox?
	local box: Outbox = { schemaVersion = 1, entries = {} }
	if stored == nil then
		return box
	end
	local fields = Value.record(stored, { schemaVersion = true, entries = true }, true)
	local entries = if fields ~= nil and fields.schemaVersion == 1 then Value.raw(fields.entries) else nil
	if entries == nil then
		return nil
	end
	for id, value in entries do
		local row = Value.record(
			value,
			{ mode = true, language = true, sourceMatchId = true, id = true, createdAt = true, userId = true }
		)
		if row == nil then
			return nil
		end
		local mode, language, sourceMatchId = row.mode, row.language, row.sourceMatchId
		local createdAt, userId = row.createdAt, row.userId
		if
			type(id) ~= "string"
			or row.id ~= id
			or type(mode) ~= "string"
			or type(language) ~= "string"
			or (sourceMatchId ~= nil and type(sourceMatchId) ~= "string")
			or type(createdAt) ~= "number"
			or type(userId) ~= "number"
		then
			return nil
		end
		local reference: Reference = {
			mode = mode,
			language = language,
			sourceMatchId = sourceMatchId,
			id = id,
			createdAt = createdAt,
			userId = userId,
		}
		box.entries[id] = reference
	end
	return box
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("match store port", function()
		it("reads a row, absence and a failed read through the kernel port under the mapped key", function()
			local scene = Fixture.new()
			scene.seed("row:a", { points = 3 })
			scene.seed("b", 7)
			local store = Port.fromKernel(scene.port, prefixed("row:"))
			local found, row = store.get("a")
			expect(found):toBe(true)
			expect(row):toEqual({ points = 3 })
			expect({ store.get("b") }):toEqual({ true })
			expect({ Port.fromKernel(scene.port).get("b") }):toEqual({ true, 7 })
			scene.failReads(function(key: string): boolean
				return key == "row:a"
			end)
			expect({ store.get("a") }):toEqual({ false })
			expect(table.isfrozen(store)):toBe(false)
		end)
		it("returns the committed readback of an update and false for a dropped or lost write", function()
			local scene = Fixture.new()
			local store = Port.fromKernel(scene.port, prefixed("row:"))
			expect({ store.update("a", add(2)) }):toEqual({ true, 2 })
			expect({ store.update("a", add(3)) }):toEqual({ true, 5 })
			expect(scene.values):toEqual({ ["row:a"] = 5 })
			scene.failUpdate(1, "dropped")
			expect({ store.update("a", add(1)) }):toEqual({ false })
			expect(scene.values["row:a"]):toBe(5)
			scene.failUpdate(1, "lost")
			expect({ store.update("a", add(1)) }):toEqual({ false })
			expect(scene.values["row:a"]):toBe(6)
			scene.misreport(function(): boolean
				return true
			end)
			expect({ store.update("a", add(1)) }):toEqual({ true, 6 })
			expect(scene.values["row:a"]):toBe(7)
		end)
		it("reports a cancelled transform as unchanged with the row it saw", function()
			local scene = Fixture.new()
			scene.seed("row:a", { points = 3 })
			local store = Port.fromKernel(scene.port, prefixed("row:"))
			local kept, row = store.update("a", cancel)
			expect(kept):toBe(true)
			expect(row):toEqual({ points = 3 })
			expect({ store.update("missing", cancel) }):toEqual({ true })
			expect(scene.writes()):toBe(0)
			expect(scene.updates()):toBe(2)
			expect(scene.values):toEqual({ ["row:a"] = { points = 3 } })
		end)
		it("takes unchanged only from the final attempt and only when the port reports the cancel", function()
			local calls = 0
			local function second(current: unknown): unknown
				calls += 1
				return if calls % 2 == 0 then nil else current
			end
			local function first(current: unknown): unknown
				calls += 1
				return if calls % 2 == 1 then nil else current
			end
			local function rerun(reason: string?): Kernel.Port
				return scripted(function(_key: string, transform: Kernel.Transform): Result.Result<Kernel.Readback>
					transform(1)
					local final = transform(2)
					if reason ~= nil then
						return Result.fail(reason)
					end
					return if final == nil then Result.fail("callback_cancelled") else Result.ok(final)
				end)
			end
			expect({ Port.fromKernel(rerun(nil)).update("a", second) }):toEqual({ true, 2 })
			expect({ Port.fromKernel(rerun(nil)).update("a", first) }):toEqual({ true, 2 })
			expect({ Port.fromKernel(rerun("callback_cancelled")).update("a", first) }):toEqual({ false })
			expect({ Port.fromKernel(rerun("store_failure")).update("a", second) }):toEqual({ false })
			expect({ Port.fromKernel(rerun("update_cancelled")).update("a", second) }):toEqual({ false })
			expect(calls):toBe(10)
		end)
		it("reads the store host's cancel through its kernel binding as unchanged", function()
			local function clock(): number
				return 0
			end
			local hosted = Hosted.new(clock, nil, { ["row:a"] = 3 })
			local store = Port.fromKernel(hosted.store, prefixed("row:"))
			expect({ store.update("a", cancel) }):toEqual({ true, 3 })
			expect({ store.update("missing", cancel) }):toEqual({ true })
			expect({ store.update("a", add(1)) }):toEqual({ true, 4 })
			expect({ store.get("a") }):toEqual({ true, 4 })
			expect(hosted.writes()):toBe(1)
			local failing = Hosted.new(clock, {
				fault = function(): string?
					return "store_failure"
				end,
			}, { ["row:a"] = 3 })
			local uncertain = Port.fromKernel(failing.store, prefixed("row:"))
			expect({ uncertain.update("a", cancel) }):toEqual({ false })
			expect({ uncertain.update("a", add(1)) }):toEqual({ false })
			expect({ uncertain.get("a") }):toEqual({ false })
			expect(failing.values["row:a"]):toBe(4)
		end)
		it("turns a match store into a frozen kernel port with reasons for each refusal", function()
			local rows: { [string]: unknown } = { a = 1 }
			local healthy = true
			local port = Port.toKernel(memory(rows, function(): boolean
				return healthy
			end))
			expect(table.isfrozen(port)):toBe(true)
			expect(port.read("a")):toEqual({ ok = true, value = 1 })
			expect(port.read("missing")):toEqual({ ok = true })
			expect(port.update("a", add(4))):toEqual({ ok = true, value = 5 })
			expect(port.update("a", cancel)):toEqual({ ok = false, reason = "callback_cancelled" })
			expect(port.update("missing", cancel)):toEqual({ ok = false, reason = "callback_cancelled" })
			healthy = false
			expect(port.read("a")):toEqual({ ok = false, reason = "read_failed" })
			expect(port.update("a", add(1))):toEqual({ ok = false, reason = "store_failure" })
			expect(port.update("a", cancel)):toEqual({ ok = false, reason = "store_failure" })
			expect(rows):toEqual({ a = 5 })
			local uncertain = Port.toKernel({
				get = function(_id: string): (boolean, unknown)
					return true, nil
				end,
				update = function(_id: string, transform: (unknown) -> unknown?): (boolean, unknown)
					transform(nil)
					return false, nil
				end,
			})
			expect(uncertain.update("a", cancel)):toEqual({ ok = false, reason = "store_failure" })
		end)
		it("reports a cancel to the kernel only when the match store's final attempt returned nil", function()
			local rows: { [string]: unknown } = { a = 1 }
			local port = Port.toKernel(memory(rows, function(): boolean
				return true
			end, 2))
			local calls = 0
			expect(port.update("a", function(current: unknown): unknown
				calls += 1
				return if calls == 1 then nil else current
			end)):toEqual({ ok = true, value = 1 })
			expect(port.update("a", function(current: unknown): unknown
				calls += 1
				return if calls == 3 then current else nil
			end)):toEqual({ ok = false, reason = "callback_cancelled" })
			local transact = Kernel.transactor(port)
			expect(transact("slot", function(current: unknown): (unknown, string?)
				return if current == nil then "held" else nil, if current == nil then nil else "slot_taken"
			end)):toEqual({ ok = true, value = "held" })
			expect(Result.reason(transact("slot", function(current: unknown): (unknown, string?)
				return if current == nil then "held" else nil, if current == nil then nil else "slot_taken"
			end))):toBe("slot_taken")
			expect(rows):toEqual({ a = 1, slot = "held" })
		end)
		it("round trips a kernel port and a match store through both directions", function()
			local scene = Fixture.new()
			scene.seed("a", 1)
			local port = Port.toKernel(Port.fromKernel(scene.port))
			expect(port.read("a")):toEqual({ ok = true, value = 1 })
			expect(port.read("missing")):toEqual({ ok = true })
			expect(port.update("a", add(1))):toEqual({ ok = true, value = 2 })
			expect(port.update("a", cancel)):toEqual({ ok = false, reason = "callback_cancelled" })
			scene.failUpdate(1, "lost")
			expect(port.update("a", add(1))):toEqual({ ok = false, reason = "store_failure" })
			scene.failReads(nil)
			scene.failReads(function(): boolean
				return true
			end)
			expect(port.read("a")):toEqual({ ok = false, reason = "read_failed" })
			expect(scene.values):toEqual({ a = 3 })
			local rows: { [string]: unknown } = { a = 1 }
			local healthy = true
			local store = Port.fromKernel(
				Port.toKernel(memory(rows, function(): boolean
					return healthy
				end)),
				prefixed("")
			)
			expect({ store.get("a") }):toEqual({ true, 1 })
			expect({ store.get("missing") }):toEqual({ true })
			expect({ store.update("a", add(1)) }):toEqual({ true, 2 })
			expect({ store.update("a", cancel) }):toEqual({ true, 2 })
			expect({ store.update("missing", cancel) }):toEqual({ true })
			healthy = false
			expect({ store.get("a") }):toEqual({ false })
			expect({ store.update("a", add(1)) }):toEqual({ false })
			expect(rows):toEqual({ a = 2 })
		end)
	end)

	describe("match components over a kernel port", function()
		it("posts, repairs and batches a leaderboard through the adapter", function()
			local scene = Fixture.new()
			local rules = Leaderboard.rules({ period = 1000, anchor = 10, maximumPoints = 100 })
			local worker = rules.writer({
				ledger = Port.fromKernel(scene.port, prefixed("ledger:")),
				decode = ledgerOf,
				key = function(user: number, first: number, scope: string): string
					return scope .. ":" .. tostring(first) .. ":" .. tostring(user)
				end,
				ordered = function(first: number, scope: string): Leaderboard.Store
					return Port.fromKernel(scene.port, prefixed("rank:" .. scope .. ":" .. tostring(first) .. ":"))
				end,
			})
			local move: Leaderboard.Contribution = {
				ranked = true,
				human = true,
				eligible = true,
				matchId = "m",
				move = 1,
				at = 50,
				userId = 2,
				opponentId = 3,
				points = 30,
			}
			scene.failUpdate(2, "lost")
			expect(worker.post(move, "a")):toBe(false)
			expect(ledgerOf(scene.values["ledger:a:10:2"]).points):toBe(30)
			expect(scene.values["rank:a:10:2"]):toBe(rules.packed(30, 50))
			scene.drop(function(key: string): boolean
				return string.sub(key, 1, 5) == "rank:"
			end)
			expect(worker.repair(2, 50, "a")):toBe(false)
			scene.heal()
			expect(worker.repair(2, 50, "a")):toBe(true)
			expect(worker.post(move, "a")):toBe(true)
			expect(ledgerOf(scene.values["ledger:a:10:2"]).points):toBe(30)
			local sent = 0
			local batch: Leaderboard.Batch = {
				progress = Port.fromKernel(scene.port, prefixed("progress:")),
				key = "m",
				revision = 2,
				maximumRevision = 100,
				minimumPerPlayer = 1,
				limit = 5,
				scoringKind = "score",
				history = {
					{ player = 1, revision = 1, kind = "score", points = 5, at = 10 },
					{ player = 2, revision = 2, kind = "score", points = 4, at = 12 },
				},
				emit = function(_revision: number, _seat: number, _points: number, _at: number): boolean
					sent += 1
					return true
				end,
			}
			scene.failReads(function(key: string): boolean
				return key == "progress:m"
			end)
			expect({ Leaderboard.batch(batch) }):toEqual({ false, "PERSISTENCE" })
			scene.heal()
			scene.failUpdate(1, "lost")
			expect({ Leaderboard.batch(batch) }):toEqual({ false, "PERSISTENCE" })
			expect({ Leaderboard.batch(batch) }):toEqual({ true, "POSTED" })
			expect(scene.values["progress:m"]):toBe(2)
			expect(sent):toBe(2)
		end)
		it("pairs two tickets through typed rows and keeps an unreadable row untouched", function()
			local scene = Fixture.new()
			local now = 10
			local created = 0
			local tickets = Port.pairing(Port.fromKernel(scene.port, prefixed("ticket:")), ticketOf)
			local api = Pairing.new({
				tickets = tickets,
				pairs = Port.pairing(Port.fromKernel(scene.port, prefixed("pair:")), pairOf),
				now = function(): number
					return now
				end,
				project = function(search: Entry): Search.Ticket
					return search
				end,
				equal = function(a: Entry, b: Entry): boolean
					return a.id == b.id
						and a.userId == b.userId
						and a.rating == b.rating
						and a.createdAt == b.createdAt
						and a.expiresAt == b.expiresAt
				end,
				compatible = function(a: Entry, b: Entry, at: number): boolean
					return at >= math.max(a.createdAt, b.createdAt) and at < math.min(a.expiresAt, b.expiresAt)
				end,
				eligible = function(_a: Entry, _b: Entry): boolean
					return true
				end,
				create = function(_pair: Pair): Pairing.Effect
					created += 1
					return { ok = true, code = "CREATED" }
				end,
			})
			expect(api.enqueue(entry("early", 4, 50)).code):toBe("EXPIRED")
			expect(scene.values["ticket:early"]):toBeNil()
			expect(api.enqueue(entry("a", 2, 10)).code):toBe("OPEN")
			expect(api.enqueue(entry("b", 1, 10)).code):toBe("OPEN")
			expect(api.get(2, "a").code):toBe("OPEN")
			expect(api.get(2, "missing").code):toBe("MISSING")
			scene.failUpdate(3, "lost")
			expect(api.claim("m", { "a", "b" }, 5).code):toBe("PERSISTENCE")
			expect(api.claim("m", { "b", "a" }, 5).matchId):toBe("m")
			expect(created):toBe(1)
			expect(assert(ticketOf(scene.values["ticket:a"])).state):toBe("matched")
			expect(assert(pairOf(scene.values["pair:m"])).phase):toBe("complete")
			scene.failReads(function(key: string): boolean
				return key == "ticket:a"
			end)
			expect(api.get(2, "a").code):toBe("PERSISTENCE")
			scene.heal()
			scene.seed("ticket:c", { schemaVersion = 2, search = entry("c", 3, 10), state = "open" })
			expect(api.get(3, "c").code):toBe("PERSISTENCE")
			expect(api.enqueue(entry("c", 3, 10)).code):toBe("PERSISTENCE")
			expect({ tickets.update("c", function(_old: Ticket?): Ticket?
				return nil
			end) }):toEqual({ false })
			expect(scene.values["ticket:c"]):toEqual({ schemaVersion = 2, search = entry("c", 3, 10), state = "open" })
			local snapshots: { unknown } = { "unreadable", nil, "unreadable" }
			local attempts = 0
			local rerun = Port.pairing({
				get = function(_id: string): (boolean, unknown)
					return true, nil
				end,
				update = function(_id: string, transform: (unknown) -> unknown?): (boolean, unknown)
					attempts += 1
					transform(snapshots[attempts])
					return true, transform(snapshots[attempts + 1])
				end,
			}, ticketOf)
			local function open(old: Ticket?): Ticket?
				return old or { schemaVersion = 1, search = entry("f", 7, 10), state = "open" }
			end
			expect((rerun.update("f", open))):toBe(true)
			expect({ rerun.update("f", open) }):toEqual({ false })
			scene.drop(function(key: string): boolean
				return key == "ticket:g"
			end)
			expect(api.enqueue(entry("g", 8, 10)).code):toBe("PERSISTENCE")
			scene.heal()
			scene.misreport(function(key: string): boolean
				return key == "ticket:d"
			end)
			expect(api.enqueue(entry("d", 5, 10)).code):toBe("EXPIRED")
			scene.heal()
			scene.discard(function(key: string): boolean
				return key == "ticket:e"
			end)
			expect({
				tickets.update("e", function(_old: Ticket?): Ticket?
					return { schemaVersion = 2, search = entry("e", 6, 10), state = "open" }
				end),
			}):toEqual({ false })
		end)
		it("sends, lists and refuses invitations through boxes and keeps an unreadable box untouched", function()
			local scene = Fixture.new()
			local serial = 0
			local mail = Port.invitations(Port.fromKernel(scene.port, prefixed("mail:")), mailOf)
			local api = Invitations.new({
				mail = mail,
				sent = Port.invitations(Port.fromKernel(scene.port, prefixed("sent:")), sentOf),
				capacity = 4,
				blockLimit = 2,
				pageSize = 2,
				lifetime = 5,
				retention = 10,
				now = function(): number
					return 10
				end,
				identity = function(): (string, number)
					serial += 1
					return "match-" .. tostring(serial), 77
				end,
				source = function(_actor: number, _id: string): (Invitations.Source<string, string>?, string)
					return nil, "FORBIDDEN"
				end,
				create = function(_item: Offer): ("saved" | "pending" | "closed", string)
					return "saved", "OK"
				end,
				open = function(actor: number, id: string): (string?, string)
					return tostring(actor) .. ":" .. id, "VIEW"
				end,
			})
			scene.failUpdate(1, "lost")
			expect(api.send(1, 2, "r", "ash", "duel", "fr", false).code):toBe("PERSISTENCE")
			expect(#assert(api.list(2).invitations)):toBe(0)
			local sent = api.send(1, 2, "r", "ash", "duel", "fr", false)
			expect(sent.code):toBe("SENT")
			expect(assert(sent.invitation).matchId):toBe("match-1")
			expect(api.send(3, 2, "r", "birch", "duel", "fr", false).code):toBe("REQUEST_REUSED")
			expect(assert(api.list(2).invitations)[1].from):toBe(1)
			expect(assert(mailOf(2, scene.values["mail:2"])).entries.r.senderName):toBe("ash")
			expect(assert(sentOf(1, scene.values["sent:1"])).entries.r.userId):toBe(2)
			expect(api.respond(2, "r", true).view):toBe("2:match-1")
			scene.failReads(function(key: string): boolean
				return key == "mail:2"
			end)
			expect(api.list(2).code):toBe("PERSISTENCE")
			scene.heal()
			scene.seed("mail:5", { schemaVersion = 2, allowed = true, blocked = {}, entries = {} })
			expect(api.list(5).code):toBe("PERSISTENCE")
			expect(api.allow(5, false).code):toBe("PERSISTENCE")
			expect(scene.values["mail:5"]):toEqual({ schemaVersion = 2, allowed = true, blocked = {}, entries = {} })
			local box, code = mail.change(6, function(data: Mail): string?
				data.allowed = false
				return "REFUSED"
			end)
			expect(box):toBeNil()
			expect(code):toBe("REFUSED")
			expect(scene.values["mail:6"]):toBeNil()
			scene.drop(function(key: string): boolean
				return key == "mail:7"
			end)
			expect({ mail.change(7, function(_data: Mail): string?
				return nil
			end) }):toEqual({ nil, "PERSISTENCE" })
			scene.heal()
			scene.misreport(function(key: string): boolean
				return key == "mail:7"
			end)
			expect(api.allow(7, false).code):toBe("PERSISTENCE")
			scene.heal()
			local garbled = Port.invitations({
				get = function(_id: string): (boolean, unknown)
					return true, nil
				end,
				update = function(_id: string, transform: (unknown) -> unknown?): (boolean, unknown)
					transform(nil)
					return true, "garbled"
				end,
			}, mailOf)
			expect({ garbled.change(8, function(_data: Mail): string?
				return nil
			end) }):toEqual({ nil, "PERSISTENCE" })
			local unnamed = Port.invitations(
				Port.fromKernel(
					scripted(function(_key: string, transform: Kernel.Transform): Result.Result<Kernel.Readback>
						transform(nil)
						return Result.fail("update_cancelled")
					end)
				),
				mailOf
			)
			expect({ unnamed.change(9, function(_data: Mail): string?
				return "REFUSED"
			end) }):toEqual({ nil, "REFUSED" })
			expect({ unnamed.change(9, function(_data: Mail): string?
				return nil
			end) }):toEqual({ nil, "PERSISTENCE" })
			local saved, status = mail.change(7, function(data: Mail): string?
				data.allowed = false
				return nil
			end)
			expect(assert(saved).allowed):toBe(false)
			expect(status):toBe("SAVED")
			local read, ready = mail.read(7)
			expect(assert(read).allowed):toBe(false)
			expect(ready):toBe("READY")
			expect(table.isfrozen(mail)):toBe(false)
		end)
	end)
end
