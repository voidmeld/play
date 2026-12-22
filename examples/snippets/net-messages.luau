--!strict

local Admission = require("@play/src/roblox/remote-admission")
local Net = require("@play/src/core/net")
local Result = require("@play/src/kernel/result")
local Value = require("@play/src/kernel/value")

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

local function facing(value: unknown): (unknown?, string?)
	return if typeof(value) == "vector" then value else nil, "aim_invalid"
end

local bounds: Net.PayloadBounds = { maxArguments = 1, maxEntries = 4, maxDepth = 2, maxString = 32, maxKey = 8 }
local notices: { string } = {}
local spent: { [string]: number } = {}
local steps: { [string]: unknown } = {}
local admission = Admission.new({
	clock = function(): number
		return 0
	end,
	keyFor = function(player: string): string
		return player
	end,
	budget = function(_name: string): Net.RateLimitConfig
		return { capacity = 4, refillPerSec = 1 }
	end,
	payload = { bounds = bounds },
	connect = function(_event: string, _callback: (string, ...unknown) -> ()): () -> ()
		return function() end
	end,
	own = function(_release: () -> ()) end,
	notify = function(_name: string, _player: string, reason: string)
		table.insert(notices, reason)
	end,
})

local messages = Net.messages.registry({
	{ name = "step", direction = "client_to_server", decode = step, cost = 2 },
	{ name = "notice", direction = "server_to_client", decode = text },
}, { bounds = bounds })
local packet = Result.unwrap(messages.encode("client", "step", { x = 3, z = -4 }))
admission.register("step", function(player: string, args: Net.PayloadArguments)
	local message = messages.decode("server", "step", table.unpack(args, 1, args.n))
	if message.ok then
		steps[player] = message.value.value
		spent[player] = (spent[player] or 0) + message.value.cost
	end
end, { lane = { capacity = 2, refillPerSec = 1 }, cost = assert(messages.describe("step")).cost })
admission.receive("step", "player-1", packet.payload)

assert(packet.wire == "step" and messages.fingerprint() == Net.messages
	.registry({
		{ name = "step", direction = "client_to_server", decode = step, cost = 2 },
		{ name = "notice", direction = "server_to_client", decode = text },
	}, { bounds = bounds })
	.fingerprint())
local moved = assert(Value.raw(steps["player-1"]))
assert(moved.x == 3 and moved.z == -4 and spent["player-1"] == 2)
admission.receive("step", "player-1", { x = 500, z = 0 })
assert(
	spent["player-1"] == 2 and Result.reason(messages.decode("server", "step", { x = 500, z = 0 })) == "decode_refused"
)
assert(Result.reason(messages.encode("server", "step", { x = 1, z = 1 })) == "direction_refused")
assert(Result.reason(messages.decode("server", "notice", "hall")) == "direction_refused")
assert(Result.reason(messages.decode("server", "missing", 1)) == "message_unknown")
admission.receive("step", "player-1", packet.payload)
assert(spent["player-1"] == 2 and notices[1] == "lane_limited")

local priced = assert(messages.describe(packet.wire))
assert(priced.cost == 2 and messages.describe(priced.id) == priced and messages.describe("missing") == nil)
local aims = Net.messages.registry({
	{ name = "aim", direction = "client_to_server", decode = facing },
}, {
	bounds = bounds,
	atom = function(value: unknown): boolean
		return typeof(value) == "vector"
	end,
})
local aimed = Result.unwrap(aims.decode("server", "aim", vector.create(0, 0, 1)))
assert(aimed.value == vector.create(0, 0, 1))
assert(Result.reason(messages.decode("server", "step", vector.create(0, 0, 1))) == "payload_refused")
