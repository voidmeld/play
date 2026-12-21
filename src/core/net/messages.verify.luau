--!strict

local Bdd = require("@verify/src/bdd")
local Messages = require("./messages")
local Payload = require("./payload")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local function bounds(): Payload.Bounds
	return { maxArguments = 1, maxEntries = 4, maxDepth = 2, maxString = 8, maxKey = 8 }
end

local function step(value: unknown): (unknown?, string?)
	local raw = Value.raw(value)
	if raw == nil or Value.whole(raw.x, -100, 100) == nil or Value.whole(raw.z, -100, 100) == nil then
		return nil, "step_invalid"
	end
	return { x = raw.x, z = raw.z }, nil
end

local function text(value: unknown): (unknown?, string?)
	return if type(value) == "string" then value else nil, "text_invalid"
end

local function shout(value: unknown): (unknown?, string?)
	if type(value) ~= "string" or value == "" then
		return nil, "shout_empty"
	end
	return string.upper(value), nil
end

local function definitions(): { Messages.Definition }
	return {
		{ name = "step", direction = "client_to_server", decode = step, cost = 2 },
		{ name = "notice", direction = "server_to_client", decode = text },
		{ name = "echo", direction = "both", decode = text, encode = shout, cost = 0 },
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("net message registry", function()
		it("round trips a declared message through the shared codec, bounds and cost", function()
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			local packet = Result.unwrap(registry.encode("client", "step", { x = 3, z = -4 }))
			expect(packet.name):toBe("step")
			expect(packet.wire):toBe("step")
			local message = Result.unwrap(registry.decode("server", packet.wire, packet.payload))
			expect(message):toEqual({ name = "step", value = { x = 3, z = -4 }, cost = 2 })
			local echoed = Result.unwrap(registry.encode("server", "echo", "hall"))
			expect(echoed.payload):toBe("HALL")
			expect(Result.unwrap(registry.decode("client", "echo", echoed.payload))):toEqual({
				name = "echo",
				value = "HALL",
				cost = 0,
			})
			expect(Result.unwrap(registry.decode("server", "echo", "hall")).value):toBe("hall")
		end)

		it("refuses unknown names and wire forms on both paths", function()
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			expect(Result.reason(registry.encode("client", "missing", 1))):toBe("message_unknown")
			for _, wire in { "missing", 0, 4, 1.5, true, {} } do
				expect(Result.reason(registry.decode("server", wire, 1))):toBe("message_unknown")
			end
			expect(Result.reason(registry.decode("server", nil, 1))):toBe("message_unknown")
		end)

		it("refuses the wrong direction for the sending and the receiving side", function()
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			expect(Result.reason(registry.encode("server", "step", { x = 1, z = 1 }))):toBe("direction_refused")
			expect(Result.reason(registry.encode("client", "notice", "hall"))):toBe("direction_refused")
			expect(Result.reason(registry.decode("client", "step", { x = 1, z = 1 }))):toBe("direction_refused")
			expect(Result.reason(registry.decode("server", "notice", "hall"))):toBe("direction_refused")
			expect(registry.encode("server", "notice", "hall").ok):toBe(true)
			expect(registry.decode("client", "notice", "hall").ok):toBe(true)
		end)

		it("admits raw arguments through the payload bounds before the decoder runs", function()
			local decoded = 0
			local registry = Messages.registry({
				{
					name = "note",
					direction = "both",
					bounds = { maxArguments = 2, maxEntries = 1, maxDepth = 1, maxString = 4, maxKey = 4 },
					decode = function(value: unknown): (unknown?, string?)
						decoded += 1
						return value, nil
					end,
				},
			})
			local long = registry.decode("server", "note", "abcde")
			expect(long):toEqual({ ok = false, reason = "payload_refused", detail = "string_exceeded" })
			expect(registry.decode("server", "note", { a = 1, b = 2 })):toEqual({
				ok = false,
				reason = "payload_refused",
				detail = "entries_exceeded",
			})
			expect(registry.decode("server", "note", "a", "b")):toEqual({
				ok = false,
				reason = "payload_refused",
				detail = "arguments_exceeded",
			})
			expect(registry.decode("server", "note", "a", "b", "c")):toEqual({
				ok = false,
				reason = "payload_refused",
				detail = "arguments_exceeded",
			})
			expect(registry.encode("client", "note", "abcde")):toEqual({
				ok = false,
				reason = "payload_refused",
				detail = "string_exceeded",
			})
			expect(decoded):toBe(0)
			expect(registry.decode("server", "note", "abcd").ok):toBe(true)
			expect(decoded):toBe(1)
		end)

		it("reports decoder and encoder refusals with their own reasons", function()
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			expect(registry.decode("server", "step", { x = 1 })):toEqual({
				ok = false,
				reason = "decode_refused",
				detail = "step_invalid",
			})
			expect(registry.decode("server", "step")):toEqual({
				ok = false,
				reason = "decode_refused",
				detail = "step_invalid",
			})
			expect(registry.encode("client", "echo", "")):toEqual({
				ok = false,
				reason = "encode_refused",
				detail = "shout_empty",
			})
		end)

		it("asserts unique names, valid directions, costs and bounds at declaration", function()
			expect(function()
				local rows = definitions()
				local repeated: Messages.Definition = { name = "step", direction = "both", decode = text }
				table.insert(rows, repeated)
				Messages.registry(rows, { bounds = bounds() })
			end):toThrow("message_duplicate")
			expect(function()
				Messages.registry({ { name = "", direction = "both", decode = text } }, { bounds = bounds() })
			end):toThrow("message_name_invalid")
			expect(function()
				Messages.registry(definitions())
			end):toThrow("message_bounds_required")
			expect(function()
				local invalid = bounds()
				invalid.maxDepth = 500
				Messages.registry(definitions(), { bounds = invalid })
			end):toThrow("invalid depth bound")
			expect(function()
				Messages.registry(
					{ { name = "step", direction = "both", decode = text, cost = -1 } },
					{ bounds = bounds() }
				)
			end):toThrow("message_cost_invalid")
		end)

		it("assigns stable ids from declaration order and speaks the compact wire form", function()
			local registry = Messages.registry(definitions(), { bounds = bounds(), compact = true })
			expect(registry.names()):toEqual({ "step", "notice", "echo" })
			expect(assert(registry.describe("step"))):toEqual({
				id = 1,
				name = "step",
				direction = "client_to_server",
				cost = 2,
				bounds = bounds(),
			})
			expect(assert(registry.describe("echo")).id):toBe(3)
			expect(assert(registry.describe("notice")).cost):toBe(1)
			expect(registry.describe("missing")):toBeNil()
			local packet = Result.unwrap(registry.encode("server", "notice", "hall"))
			expect(packet.wire):toBe(2)
			expect(Result.unwrap(registry.decode("client", packet.wire, packet.payload)).name):toBe("notice")
			expect(Result.unwrap(registry.decode("client", "notice", "hall")).name):toBe("notice")
		end)

		it("derives one fingerprint per declaration and changes it when a definition changes", function()
			local base = Messages.registry(definitions(), { bounds = bounds() }).fingerprint()
			expect(Messages.registry(definitions(), { bounds = bounds() }).fingerprint()):toBe(base)
			expect(string.match(base, "^3:%x%x%x%x%x%x%x%x$") ~= nil):toBe(true)
			local seen: { [string]: boolean } = { [base] = true }
			local function distinct(rows: { Messages.Definition }, shared: Payload.Bounds)
				local mark = Messages.registry(rows, { bounds = shared }).fingerprint()
				expect(seen[mark]):toBeNil()
				seen[mark] = true
			end
			local renamed = definitions()
			renamed[2] = { name = "notices", direction = "server_to_client", decode = text }
			distinct(renamed, bounds())
			local redirected = definitions()
			redirected[2] = { name = "notice", direction = "both", decode = text }
			distinct(redirected, bounds())
			local reordered = definitions()
			reordered[1], reordered[2] = reordered[2], reordered[1]
			distinct(reordered, bounds())
			local shorter = definitions()
			table.remove(shorter)
			distinct(shorter, bounds())
			local tighter = bounds()
			tighter.maxString = 7
			distinct(definitions(), tighter)
		end)

		it("keeps its declaration and never mutates or aliases borrowed input", function()
			local rows = definitions()
			local shared = bounds()
			local registry = Messages.registry(rows, { bounds = shared })
			local mark = registry.fingerprint()
			table.remove(rows, 1)
			shared.maxString = 0
			expect(registry.fingerprint()):toBe(mark)
			expect(registry.names()):toEqual({ "step", "notice", "echo" })
			expect(table.isfrozen(registry.names())):toBe(true)
			expect(table.isfrozen(assert(registry.describe("step")).bounds)):toBe(true)
			local raw = { x = 1, z = 2 }
			local first = Result.unwrap(registry.decode("server", "step", raw))
			local second = Result.unwrap(registry.decode("server", "step", raw))
			expect(raw):toEqual({ x = 1, z = 2 })
			expect(first):toEqual(second)
			expect(first.value == raw):toBe(false)
			expect(table.isfrozen(first)):toBe(true)
			expect(Result.reason(registry.decode("server", "notice", "abcdefgh"))):toBe("direction_refused")
			expect(registry.decode("client", "notice", "abcdefgh").ok):toBe(true)
		end)
	end)
end
