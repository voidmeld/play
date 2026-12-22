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

local function pass(value: unknown): (unknown?, string?)
	return value, "value_missing"
end

local function vectors(value: unknown): boolean
	return typeof(value) == "vector"
end

local function buffers(value: unknown): boolean
	return typeof(value) == "buffer"
end

local function forged<T>(make: () -> T): T
	local _, value = pcall(make)
	return value
end

local function definitions(): { Messages.Definition }
	return {
		{ name = "step", direction = "client_to_server", decode = step, cost = 2 },
		{ name = "notice", direction = "server_to_client", decode = text },
		{ name = "echo", direction = "both", decode = text, encode = shout, cost = 1.5 },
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
				cost = 1.5,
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

		it("refuses a call without a valid side before it looks at the message", function()
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			local sides: { [string]: Messages.Side } = { client = "client", server = "server" }
			expect(sides.observer):toBeNil()
			expect(registry.decode(sides.observer, "echo", "hall")):toEqual({ ok = false, reason = "side_invalid" })
			expect(registry.encode(sides.observer, "echo", "hall")):toEqual({ ok = false, reason = "side_invalid" })
			expect(Result.reason(registry.decode(sides.observer, "missing", "hall"))):toBe("side_invalid")
			expect(Result.reason(registry.encode(sides.observer, "missing", "hall"))):toBe("side_invalid")
			expect(registry.decode(sides.server, "echo", "hall").ok):toBe(true)
			expect(registry.encode(sides.client, "echo", "hall").ok):toBe(true)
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

		it("lets a definition's own bounds replace the shared bounds", function()
			local wide, narrow = bounds(), bounds()
			wide.maxString = 16
			narrow.maxString = 2
			local registry = Messages.registry({
				{ name = "wide", direction = "both", decode = text, bounds = wide },
				{ name = "narrow", direction = "both", decode = text, bounds = narrow },
				{ name = "plain", direction = "both", decode = text },
			}, { bounds = bounds() })
			expect(assert(registry.describe("wide")).bounds):toEqual(wide)
			expect(assert(registry.describe("narrow")).bounds):toEqual(narrow)
			expect(assert(registry.describe("plain")).bounds):toEqual(bounds())
			local refused = { ok = false, reason = "payload_refused", detail = "string_exceeded" }
			expect(registry.decode("server", "wide", string.rep("a", 16)).ok):toBe(true)
			expect(registry.decode("server", "wide", string.rep("a", 17))):toEqual(refused)
			expect(registry.encode("client", "wide", string.rep("a", 16)).ok):toBe(true)
			expect(registry.decode("server", "narrow", "ab").ok):toBe(true)
			expect(registry.decode("server", "narrow", "abc")):toEqual(refused)
			expect(registry.encode("client", "narrow", "abc")):toEqual(refused)
			expect(registry.decode("server", "plain", string.rep("a", 8)).ok):toBe(true)
			expect(registry.decode("server", "plain", string.rep("a", 9))):toEqual(refused)
			wide.maxString = 0
			expect(registry.decode("server", "wide", string.rep("a", 16)).ok):toBe(true)
			expect(assert(registry.describe("wide")).bounds.maxString):toBe(16)
		end)

		it("admits vectors and buffers only through the shared or the definition's own atom", function()
			local point, blob = vector.create(1, 2, 3), buffer.create(4)
			local refused = { ok = false, reason = "payload_refused", detail = "value_invalid" }
			local plain = Messages.registry(
				{ { name = "aim", direction = "both", decode = pass } },
				{ bounds = bounds() }
			)
			expect(plain.decode("server", "aim", point)):toEqual(refused)
			expect(plain.decode("server", "aim", blob)):toEqual(refused)
			expect(plain.encode("client", "aim", point)):toEqual(refused)
			local registry = Messages.registry({
				{ name = "aim", direction = "both", decode = pass },
				{ name = "blob", direction = "both", decode = pass, atom = buffers },
			}, { bounds = bounds(), atom = vectors })
			expect(Result.unwrap(registry.decode("server", "aim", point)).value):toBe(point)
			expect(Result.unwrap(registry.encode("client", "aim", point)).payload):toBe(point)
			local nested = Result.unwrap(registry.decode("server", "aim", { at = point }))
			expect(nested.value):toEqual({ at = point })
			expect(registry.decode("server", "aim", blob)):toEqual(refused)
			expect(Result.unwrap(registry.decode("server", "blob", blob)).value):toBe(blob)
			expect(Result.unwrap(registry.encode("client", "blob", blob)).payload):toBe(blob)
			expect(registry.decode("server", "blob", point)):toEqual(refused)
			expect(registry.encode("client", "blob", point)):toEqual(refused)
			local own = Messages.registry({
				{ name = "blob", direction = "both", decode = pass, bounds = bounds(), atom = buffers },
				{ name = "aim", direction = "both", decode = pass, bounds = bounds() },
			})
			expect(Result.unwrap(own.decode("server", "blob", blob)).value):toBe(blob)
			expect(own.decode("server", "aim", blob)):toEqual(refused)
			local open = Messages.registry({ { name = "aim", direction = "both", decode = pass } }, {
				bounds = bounds(),
				atom = function(_value: unknown): boolean
					return true
				end,
			})
			expect(open.decode("server", "aim", function() end)):toEqual(refused)
			expect(open.fingerprint()):toBe(plain.fingerprint())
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
			for _, invalid in { -1, 0, 0.5, 0.999, math.huge, -math.huge, math.nan } do
				expect(function()
					Messages.registry(
						{ { name = "step", direction = "both", decode = text, cost = invalid } },
						{ bounds = bounds() }
					)
				end):toThrow("message_cost_invalid")
			end
			for _, valid in { 1, 1.5, 9 } do
				local priced = Messages.registry(
					{ { name = "step", direction = "both", decode = text, cost = valid } },
					{ bounds = bounds() }
				)
				expect(assert(priced.describe("step")).cost):toBe(valid)
			end
		end)

		it("asserts a dense definition list at declaration", function()
			local sparse = definitions()
			sparse[5] = { name = "late", direction = "both", decode = text }
			local holed = definitions()
			holed[1] = nil
			local keyed: { [unknown]: Messages.Definition } = {}
			for index, definition in definitions() do
				keyed[index] = definition
			end
			keyed.extra = { name = "extra", direction = "both", decode = text }
			local fractional: { [number]: Messages.Definition } = definitions()
			fractional[1.5] = { name = "half", direction = "both", decode = text }
			local dressed = setmetatable(definitions(), {})
			for _, rows in { sparse, holed, fractional, dressed } do
				expect(function()
					Messages.registry(rows, { bounds = bounds() })
				end):toThrow("messages_invalid")
			end
			expect(function()
				Messages.registry(
					forged(function(): { Messages.Definition }
						error(keyed, 0)
					end),
					{ bounds = bounds() }
				)
			end):toThrow("messages_invalid")
			expect(Messages.registry({}, { bounds = bounds() }).names()):toEqual({})
		end)

		it("asserts callable codecs and a known direction at declaration and refuses an unknown side", function()
			local sideways = forged(function(): Messages.Direction
				error("sideways", 0)
			end)
			local codec = forged(function(): (unknown) -> (unknown?, string?)
				error("codec", 0)
			end)
			local atom = forged(function(): (unknown) -> boolean
				error(true, 0)
			end)
			local observer = forged(function(): Messages.Side
				error("observer", 0)
			end)
			expect(function()
				Messages.registry({ { name = "step", direction = sideways, decode = text } }, { bounds = bounds() })
			end):toThrow("message_direction_invalid")
			expect(function()
				Messages.registry({ { name = "step", direction = "both", decode = codec } }, { bounds = bounds() })
			end):toThrow("message_decode_invalid")
			expect(function()
				Messages.registry(
					{ { name = "step", direction = "both", decode = text, encode = codec } },
					{ bounds = bounds() }
				)
			end):toThrow("message_encode_invalid")
			expect(function()
				Messages.registry(
					{ { name = "step", direction = "both", decode = text, atom = atom } },
					{ bounds = bounds() }
				)
			end):toThrow("message_atom_invalid")
			expect(function()
				Messages.registry(
					{ { name = "step", direction = "both", decode = text } },
					{ bounds = bounds(), atom = atom }
				)
			end):toThrow("message_atom_invalid")
			local registry = Messages.registry(definitions(), { bounds = bounds() })
			expect(registry.decode(observer, "echo", "hall")):toEqual({ ok = false, reason = "side_invalid" })
			expect(registry.encode(observer, "echo", "hall")):toEqual({ ok = false, reason = "side_invalid" })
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

		it("describes a message by name or id, so a malformed message is priced before it is decoded", function()
			for _, compact in { true, false } do
				local registry = Messages.registry(definitions(), { bounds = bounds(), compact = compact })
				local step = assert(registry.describe("step"))
				expect(registry.describe(1)):toBe(step)
				expect(assert(registry.describe(2)).name):toBe("notice")
				expect(assert(registry.describe(3)).cost):toBe(1.5)
				expect(table.isfrozen(step)):toBe(true)
				for _, wire in { "missing", "", 0, 4, 1.5, -1, math.huge, math.nan, true, {} } do
					expect(registry.describe(wire)):toBeNil()
				end
				expect(registry.describe(nil)):toBeNil()
				local packet = Result.unwrap(registry.encode("client", "step", { x = 3, z = -4 }))
				expect(assert(registry.describe(packet.wire)).cost):toBe(2)
				for _, wire in { "step", 1 } do
					local malformed = registry.decode("server", wire, { x = 1 })
					local oversized = registry.decode("server", wire, { x = 1, z = 2, note = "far too long" })
					expect(Result.reason(malformed)):toBe("decode_refused")
					expect(Result.reason(oversized)):toBe("payload_refused")
					expect(assert(registry.describe(wire)).cost):toBe(2)
				end
			end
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
			for _, change in
				{
					function(changed: Payload.Bounds)
						changed.maxArguments = 2
					end,
					function(changed: Payload.Bounds)
						changed.maxEntries = 3
					end,
					function(changed: Payload.Bounds)
						changed.maxDepth = 1
					end,
					function(changed: Payload.Bounds)
						changed.maxString = 7
					end,
					function(changed: Payload.Bounds)
						changed.maxKey = 7
					end,
				}
			do
				local tighter = bounds()
				change(tighter)
				distinct(definitions(), tighter)
				local own = definitions()
				own[3] =
					{ name = "echo", direction = "both", decode = text, encode = shout, cost = 1.5, bounds = tighter }
				distinct(own, bounds())
			end
			for _, cost in { 1.5, 2, 9 } do
				local priced = definitions()
				priced[2] = { name = "notice", direction = "server_to_client", decode = text, cost = cost }
				distinct(priced, bounds())
			end
			local repriced = definitions()
			repriced[1] = { name = "step", direction = "client_to_server", decode = step, cost = 1 }
			distinct(repriced, bounds())
			local defaulted = definitions()
			defaulted[2] = { name = "notice", direction = "server_to_client", decode = text, cost = 1, atom = vectors }
			expect(Messages.registry(defaulted, { bounds = bounds(), compact = true }).fingerprint()):toBe(base)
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

	it("returns a frozen message registry", function()
		expect(table.isfrozen(Messages.registry(definitions(), { bounds = bounds() }))):toBe(true)
	end)
end
