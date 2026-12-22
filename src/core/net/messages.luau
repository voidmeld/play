--!strict

local Payload = require("./payload")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

export type Direction = "client_to_server" | "server_to_client" | "both"
export type Side = "client" | "server"
export type Wire = string | number
export type Definition = {
	read name: string,
	read direction: Direction,
	read decode: (unknown) -> (unknown?, string?),
	read encode: ((unknown) -> (unknown?, string?))?,
	read bounds: Payload.Bounds?,
	read atom: ((unknown) -> boolean)?,
	read cost: number?,
}
export type Options = { read bounds: Payload.Bounds?, read atom: ((unknown) -> boolean)?, read compact: boolean? }
export type Description = {
	read id: number,
	read name: string,
	read direction: Direction,
	read cost: number,
	read bounds: Payload.Bounds,
}
export type Packet = { read name: string, read wire: Wire, read payload: unknown }
export type Message = { read name: string, read value: unknown, read cost: number }
type Row = {
	description: Description,
	decode: (unknown) -> (unknown?, string?),
	encode: ((unknown) -> (unknown?, string?))?,
	admit: (...unknown) -> Result.Result<Payload.Arguments>,
}

local MAX_NAME = 128
local MAX_MESSAGES = 65535
local SENDS: { [Side]: Direction } = { client = "client_to_server", server = "server_to_client" }
local RECEIVES: { [Side]: Direction } = { client = "server_to_client", server = "client_to_server" }

local function hash(text: string): number
	local value = 2166136261
	for index = 1, #text do
		value = bit32.bxor(value, string.byte(text, index))
		local high, low = bit32.rshift(value, 16), bit32.band(value, 65535)
		value = (low * 16777619 + ((high * 16777619) % 65536) * 65536) % 4294967296
	end
	return value
end

local function registry(definitions: { Definition }, options: Options?)
	local compact = options ~= nil and options.compact == true
	local shared = if options ~= nil then options.bounds else nil
	local sharedAtom = if options ~= nil then options.atom else nil
	assert(#definitions <= MAX_MESSAGES, "messages_full")
	assert(Value.dense(definitions, math.huge) ~= nil, "messages_invalid")
	local rows: { Row } = {}
	local byName: { [string]: Row } = {}
	local ordered: { string } = {}
	local parts: { string } = {}
	for id, definition in definitions do
		local name = definition.name
		assert(Value.opaque(name, MAX_NAME) ~= nil, "message_name_invalid")
		assert(byName[name] == nil, "message_duplicate")
		local direction = definition.direction
		assert(
			direction == "client_to_server" or direction == "server_to_client" or direction == "both",
			"message_direction_invalid"
		)
		assert(type(definition.decode) == "function", "message_decode_invalid")
		assert(definition.encode == nil or type(definition.encode) == "function", "message_encode_invalid")
		local cost = if definition.cost ~= nil then definition.cost else 1
		assert(Value.finite(cost) and cost >= 0, "message_cost_invalid")
		local supplied = definition.bounds or shared
		assert(supplied ~= nil, "message_bounds_required")
		local atom = definition.atom or sharedAtom
		assert(atom == nil or type(atom) == "function", "message_atom_invalid")
		local bounds = Value.freezeDeep(table.clone(supplied))
		local row: Row = {
			description = table.freeze({ id = id, name = name, direction = direction, cost = cost, bounds = bounds }),
			decode = definition.decode,
			encode = definition.encode,
			admit = Payload.create({ bounds = table.clone(supplied), atom = atom }).decode,
		}
		rows[id], byName[name], ordered[id] = row, row, name
		parts[id] = string.format(
			"%d:%d:%s:%s:%s:%d,%d,%d,%d,%d",
			id,
			#name,
			name,
			direction,
			tostring(cost),
			bounds.maxArguments,
			bounds.maxEntries,
			bounds.maxDepth,
			bounds.maxString,
			bounds.maxKey
		)
	end
	table.freeze(ordered)
	local mark = string.format("%d:%08x", #rows, hash(table.concat(parts, ";")))

	local function names(): { string }
		return ordered
	end

	local function find(wire: unknown): Row?
		if type(wire) == "string" then
			return byName[wire]
		elseif type(wire) == "number" then
			return rows[wire]
		end
		return nil
	end

	local function describe(wire: unknown): Description?
		local row = find(wire)
		return if row ~= nil then row.description else nil
	end

	local function fingerprint(): string
		return mark
	end

	local function single(row: Row, ...: unknown): Result.Result<unknown>
		local admitted = row.admit(...)
		if not admitted.ok then
			return Result.fail("payload_refused", admitted.reason)
		end
		if admitted.value.n > 1 then
			return Result.fail("payload_refused", "arguments_exceeded")
		end
		return Result.ok(admitted.value[1])
	end

	local function encode(side: Side, name: string, value: unknown): Result.Result<Packet>
		local sends = SENDS[side]
		if sends == nil then
			return Result.fail("side_invalid")
		end
		local row = byName[name]
		if row == nil then
			return Result.fail("message_unknown")
		end
		local description = row.description
		if description.direction ~= "both" and description.direction ~= sends then
			return Result.fail("direction_refused")
		end
		local raw = value
		if row.encode ~= nil then
			local encoded, reason = row.encode(value)
			if encoded == nil then
				return Result.fail("encode_refused", reason)
			end
			raw = encoded
		end
		local admitted = single(row, raw)
		if not admitted.ok then
			return admitted
		end
		return Result.ok(table.freeze({
			name = description.name,
			wire = if compact then description.id else description.name,
			payload = admitted.value,
		}))
	end

	local function decode(side: Side, wire: unknown, ...: unknown): Result.Result<Message>
		local receives = RECEIVES[side]
		if receives == nil then
			return Result.fail("side_invalid")
		end
		local row = find(wire)
		if row == nil then
			return Result.fail("message_unknown")
		end
		local description = row.description
		if description.direction ~= "both" and description.direction ~= receives then
			return Result.fail("direction_refused")
		end
		local admitted = single(row, ...)
		if not admitted.ok then
			return admitted
		end
		local value, reason = row.decode(admitted.value)
		if value == nil then
			return Result.fail("decode_refused", reason)
		end
		return Result.ok(table.freeze({ name = description.name, value = value, cost = description.cost }))
	end

	return table.freeze({
		names = names,
		describe = describe,
		fingerprint = fingerprint,
		encode = encode,
		decode = decode,
	})
end

export type Registry = typeof(registry({}, nil))

return table.freeze({ registry = registry })
