--!strict

local Bdd = require("@verify/src/bdd")
local Inbox = require("./inbox")
local Verify = require("@verify/src/core")

type Row = { id: string, open: boolean, at: number, peer: number?, revision: number }
type Entry = { token: string, peer: number? }

local config: Inbox.Config<Row, Entry> = {
	activeLimit = 3,
	peerLimit = 2,
	retainedLimit = 4,
	open = function(row: Row): boolean
		return row.open
	end,
	updatedAt = function(row: Row): number
		return row.at
	end,
	rowPeer = function(row: Row): number?
		return row.peer
	end,
	entryPeer = function(entry: Entry): number?
		return entry.peer
	end,
	token = function(entry: Entry): string
		return entry.token
	end,
	newer = function(current: Row, incoming: Row): boolean
		return current.revision <= incoming.revision
	end,
}

local function row(id: string, open: boolean, at: number, peer: number?, revision: number?): Row
	return { id = id, open = open, at = at, peer = peer, revision = revision or 1 }
end

local function inbox(rows: { Row }): Inbox.Inbox<Row, Entry>
	local result: Inbox.Inbox<Row, Entry> = { ids = {}, rows = {}, pending = {} }
	for _, value in rows do
		table.insert(result.ids, value.id)
		result.rows[value.id] = value
	end
	return result
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("inbox", function()
		it("reserves a new match and records its pending entry", function()
			local law = Inbox.rules(config)
			local value = inbox {}
			local refusal, evicted = law.reserve(value, "m1", { token = "create", peer = 7 })
			expect(refusal):toBeNil()
			expect(evicted):toBeNil()
			expect(value.ids):toEqual { "m1" }
			expect(value.pending.m1.token):toBe "create"
		end)

		it("counts open rows and unprojected pending entries toward the limits", function()
			local law = Inbox.rules(config)
			local value = inbox { row("a", true, 1, 7), row("b", false, 2, 7) }
			expect((law.reserve(value, "m1", { token = "create", peer = 7 }))):toBeNil()
			expect((law.reserve(value, "m2", { token = "create", peer = 7 }))):toBe "PEER_LIMIT"
			expect((law.reserve(value, "m2", { token = "create", peer = 8 }))):toBeNil()
			expect((law.reserve(value, "m3", { token = "create", peer = 9 }))):toBe "ACTIVE_LIMIT"
			expect(table.find(value.ids, "m3")):toBeNil()
		end)

		it("evicts the oldest finished row that is neither pending nor pinned, oldest id first on a tie", function()
			local law = Inbox.rules(config)
			local value = inbox { row("d", false, 5), row("c", false, 5), row("p", false, 1), row("q", false, 2) }
			value.pending.q = { token = "t" }
			local refusal, evicted = law.reserve(value, "m1", { token = "create" }, function(id: string): boolean
				return id == "p"
			end)
			expect(refusal):toBeNil()
			expect(evicted):toBe "c"
			expect(value.rows.c):toBeNil()
			expect(table.find(value.ids, "c")):toBeNil()
			expect(#value.ids):toBe(4)
		end)

		it("refuses when the inbox is full and nothing may be evicted", function()
			local law = Inbox.rules(config)
			local value = inbox { row("a", false, 1), row("b", false, 2), row("c", false, 3), row("d", false, 4) }
			for _, id in value.ids do
				value.pending[id] = { token = "t" }
			end
			expect((law.reserve(value, "m1", { token = "create" }))):toBe "FULL"
		end)

		it("re-reserves a known match without limits and replaces its pending entry", function()
			local law = Inbox.rules(config)
			local value = inbox { row("a", true, 1, 7), row("b", true, 2, 7), row("c", true, 3, 8) }
			expect((law.reserve(value, "a", { token = "move-2", peer = 7 }))):toBeNil()
			expect(value.pending.a.token):toBe "move-2"
			expect(#value.ids):toBe(3)
		end)

		it("projects only newer rows and clears pending only for its own token", function()
			local law = Inbox.rules(config)
			local value = inbox { row("a", true, 1, nil, 3) }
			value.pending.a = { token = "move-4" }
			expect(law.project(value, "a", row("a", true, 2, nil, 2), "other")):toBe(false)
			expect(value.rows.a.revision):toBe(3)
			expect(value.pending.a.token):toBe "move-4"
			expect(law.project(value, "a", row("a", true, 4, nil, 4), "move-4")):toBe(true)
			expect(value.rows.a.revision):toBe(4)
			expect(value.pending.a):toBeNil()
		end)

		it("orders rows newest first and by id on a tie", function()
			local law = Inbox.rules(config)
			local value = inbox { row("b", true, 5), row("a", true, 5), row("c", false, 9) }
			local ids: { string } = {}
			for _, value in law.ordered(value) do
				table.insert(ids, value.id)
			end
			expect(ids):toEqual { "c", "a", "b" }
		end)

		it("refuses limits that are not positive whole numbers", function()
			local bad = table.clone(config)
			bad.retainedLimit = 0
			expect(pcall(Inbox.rules, bad)):toBe(false)
		end)
	end)
end
