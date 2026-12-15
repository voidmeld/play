--!strict
local Bdd = require("@verify/src/bdd")
local Fixture = require("../../../tools/fixtures/invitations")
local Invitations = require("./invitations")
local Verify = require("@verify/src/core")
type Box = Invitations.Mailbox<string, string>
local function setup()
	local state = { at = 10, serial = 0, pending = false, closed = false }
	local games: { [string]: boolean } = {}
	local config: Invitations.Config<string, string, string> = {
		mail = Fixture.mail(),
		sent = Fixture.sent(),
		capacity = 4,
		blockLimit = 2,
		pageSize = 2,
		lifetime = 5,
		retention = 10,
		now = function()
			return state.at
		end,
		identity = function()
			state.serial += 1
			return tostring(state.serial), 77
		end,
		source = function(actor, id): (Invitations.Source<string, string>?, string)
			if actor ~= 1 or id ~= "source" then
				return nil, "FORBIDDEN"
			end
			return { opponent = 2, mode = "duel", language = "fr" }, "READY"
		end,
		create = function(item): ("saved" | "pending" | "closed", string)
			assert(item.status == "accepted")
			if state.closed then
				return "closed", "LIMIT"
			end
			if state.pending then
				return "pending", "RETRY"
			end
			games[item.matchId] = true
			return "saved", "OK"
		end,
		open = function(actor, id): (string?, string)
			return if games[id] then tostring(actor) .. ":" .. id else nil, "VIEW"
		end,
	}
	return Invitations.new(config), config, state, games
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local it, expect = test.it, test.expect
	test.describe("invitations", function()
		it("records delivery only after sender confirmation and leaves an unknown reference on collision", function()
			local api, config = setup()
			local save = config.sent.change
			config.sent.change = function(owner, transform)
				save(owner, transform)
				return nil, "PERSISTENCE"
			end
			expect(api.send(1, 2, "r", "a", "duel", "fr", false).code):toBe("PERSISTENCE")
			expect(#assert(api.list(2).invitations)):toBe(0)
			config.sent.change = save
			expect(api.send(1, 2, "r", "a", "duel", "fr", false).ok):toBe(true)
			expect(api.send(3, 2, "r", "b", "duel", "fr", false).code):toBe("REQUEST_REUSED")
			expect(assert(api.sent(3).outgoing)[1].invitation):toBe(nil)
			expect(assert(assert(api.sent(1).outgoing)[1].invitation).from):toBe(1)
		end)
		it("pins response consent to the exact observation across atomic retries", function()
			local api, config, _, games = setup()
			assert(api.send(1, 2, "r", "a", "duel", "fr", false).ok)
			local change = config.mail.change
			config.mail.change = function(owner: number, transform: (Box) -> string?)
				change(owner, function(box: Box): string?
					box.entries.r.from = 7
					return nil
				end)
				return change(owner, transform)
			end
			expect(api.respond(2, "r", true).code):toBe("CONFLICT")
			expect(next(games)):toBe(nil)
		end)
		it("repairs committed consent after expiry and a block with the same match", function()
			local api, config, state = setup()
			local first = assert(api.rematch(1, "source", "a", "name").invitation)
			expect(assert(api.rematch(1, "source", "b", "name").invitation).id):toBe("a")
			expect(#assert(api.sent(1).outgoing)):toBe(1)
			expect(api.rematch(3, "source", "c", "other").code):toBe("FORBIDDEN")
			state.pending = true
			expect(api.respond(2, "a", true).code):toBe("RETRY")
			assert(api.block(1, 2).ok)
			state.at, state.pending = 50, false
			local recovered = Invitations.new(config).respond(2, "a", true)
			expect(recovered.view):toBe("2:" .. first.matchId)
			expect(api.cancel(1, 2, "a").code):toBe("CLOSED")
			expect(api.send(2, 1, "c", "other", "duel", "fr", true).code):toBe("UNAVAILABLE")
		end)
		it("retains terminal refusals and rejects opt-outs, cancellations and late responses", function()
			local api, _, state = setup()
			assert(api.allow(2, false).ok)
			expect(api.send(1, 2, "a", "name", "duel", "fr", true).code):toBe("UNAVAILABLE")
			assert(api.allow(2, true).ok)
			state.closed = true
			expect(api.send(1, 2, "a", "name", "duel", "fr", true).code):toBe("LIMIT")
			state.closed = false
			expect(api.send(1, 2, "a", "name", "duel", "fr", true).code):toBe("CLOSED")
			assert(api.send(1, 2, "b", "name", "duel", "fr", false).ok)
			expect(api.cancel(3, 2, "b").code):toBe("FORBIDDEN")
			assert(api.cancel(1, 2, "b").ok)
			expect(api.respond(2, "b", true).code):toBe("CLOSED")
			assert(api.send(1, 2, "c", "name", "duel", "fr", false).ok)
			state.at = 15
			expect(api.respond(2, "c", true).code):toBe("EXPIRED")
		end)
		it("pages stable equal-time rows and reclaims capacity at the retention boundary", function()
			local api, _, state = setup()
			for index = 1, 4 do
				assert(api.send(1, index + 1, tostring(index), "a", "duel", "fr", false).ok)
			end
			local page = api.sent(1)
			expect(#assert(page.outgoing)):toBe(2)
			expect(assert(api.sent(1, assert(page.nextSentCursor)).outgoing)[1].id):toBe("3")
			expect(api.send(1, 6, "5", "a", "duel", "fr", false).code):toBe("OUTBOX_FULL")
			state.at = 25
			expect(api.send(1, 6, "5", "a", "duel", "fr", false).ok):toBe(true)
			expect(#assert(api.sent(1).outgoing)):toBe(1)
		end)
	end)
end
