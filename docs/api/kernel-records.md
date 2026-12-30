# Kernel records

[API reference](../api.md) · [Signatures](../api-signatures.md)

## kernel-value

`src/kernel/value` is the single boundary primitive for field copies, plain records, dense sequences and bounded scalar
values. It imports no domains or hosts. Exact operations and exported types are in the
[signature appendix](../api-signatures.md#kernelvalue).

There is no persistent state and no required host operation. Callers supply field sets, numeric bounds and string
limits; domain codecs decide which combinations form valid game state.

`raw` makes a shallow field copy of a table, including a table with a metatable. It does not admit a record or validate
nested values. `hasMetatable` detects that boundary. `record` and `dense` reject metatables by default; their explicit
`plain = false` option is for callers that already own that decision. Record admission rejects unknown fields and can
require every declared field. Dense admission rejects gaps, non-sequence keys and lengths above the supplied maximum.

`finite`, `whole`, `opaque` and `identifier` validate scalar constraints without coercion. `nonempty` accepts any
nonempty string, including whitespace. `freezeDeep` freezes an acyclic table tree; it is not a decoder or a cycle
detector. The module's operation table is frozen.

Run the executable boundary examples from the repository root:
```sh
lute run tools/gate.luau --only specs --file src/kernel/value.verify.luau
```

The [specification](../../src/kernel/value.verify.luau) checks that copying fields does not retain a metatable or virtual
fields, while plain-record admission still rejects the original table. It also checks finite numbers, nonempty strings
and whole-number bounds. Inventory cargo and identity records consume these same operations; their system specifications
own domain invariants.

Admit an untrusted row with an exact field set and bounded scalars, then freeze the detached result, as in [kernel-value.luau](../../examples/snippets/kernel-value.luau):
```luau
local Value = require("@play/src/kernel/value")

local fields = { id = true, count = true, tags = true }

local function decode(raw: unknown): { id: string, count: number, tags: { unknown } }?
	local row = Value.record(raw, fields, true)
	if row == nil then
		return nil
	end
	local id, count, tags = Value.identifier(row.id, 16), Value.whole(row.count, 0, 99), Value.dense(row.tags, 4)
	if id == nil or count == nil or tags == nil then
		return nil
	end
	return Value.freezeDeep({ id = id, count = count, tags = tags })
end
local item = assert(decode({ id = "copper_ore", count = 3, tags = { "ore" } }))
assert(item.count == 3 and table.isfrozen(item.tags))
assert(decode({ id = "copper_ore", count = 3, tags = { "ore" }, extra = true }) == nil)
assert(decode({ id = "copper ore", count = 3, tags = {} }) == nil)
```

## kernel-codec

`src/kernel/codec` owns the shared record-codec contract, versioned record admission and stored-data copying/equality.
Exact declarations are in the [signature appendix](../api-signatures.md#kernelcodec). The codec has no persistent state
or host operations.

`Record<T>` supplies one `copy` decoder and one domain equality operation. The decoder returns a value or a refusal
reason; it owns the complete domain schema and the returned value's ownership. Atomic stores use this contract for
complete-record comparison and committed readback. A record-store configuration supplies it as `codec`.

`project(value, invalidRecord, build)` reads a plain table into a typed projection. The builder receives a shallow copy
of the table and a field reader. Pass each decoded value and its refusal reason to the reader. It accepts zero and
false, and a missing value ends the projection with that reason. The builder owns the projected shape, optional fields
and nested copies. Unknown source fields can coexist with a projection. A non-table or metatable returns the supplied
record refusal. Builder errors propagate.

`versioned` captures an owned field set and version. On each call it runs the supplied pure migration, admits a plain
record with no unknown fields, checks `schemaVersion`, then calls the domain decoder. `required = true` requires every
declared field; otherwise the domain decoder decides which fields are optional. Migrations and domain decoders remain
policy supplied by the consumer. Missing migration means current-format data only. Migration/decoder exceptions
propagate; these are trusted configuration callbacks.

`copyData` returns the shared Result envelope. It copies nil, booleans, strings, finite numbers and acyclic plain tables
with string or finite numeric keys. Shared references remain shared within the detached result. Cycles, metatables and
executable or unsupported leaves refuse with `value_invalid`. These are the existing fake storage host's value rules;
native storage limits remain the host's responsibility.

`storable(limits)` returns a copier for data bound for a key-value store that serializes records as JSON-like trees.
Besides the `copyData` rules it refuses the shapes such stores drop or reject: keys that are not nonempty strings or
whole numbers from one, tables that mix string and numeric keys, and arrays with holes (`key_invalid`, `table_invalid`).
It also enforces the supplied limits on table entries in the whole tree, table nesting depth, string value length, key
length and total string bytes in keys and values (`entries_exceeded`, `depth_exceeded`, `string_exceeded`,
`key_invalid`, `bytes_exceeded`). Run it before an update transform so an oversized or unserializable checkpoint is
refused locally instead of failing or being silently truncated by the backend. Shared references are copied separately,
as a store would write them.

`equalData` compares all admitted data fields. Invalid data compares false even against itself. It is for complete
stored-data snapshots; domain-specific equality belongs in `Record<T>.equal`.

Run the executable migration and snapshot examples:
```sh
lute run tools/gate.luau --only specs --file src/kernel/codec.verify.luau
```

The [specification](../../src/kernel/codec.verify.luau) proves migration before version admission, detached field policy,
decoder refusals, shared-reference copying, rejection of invalid graphs, storable shapes and limits, and complete
equality. Account and character records use versioned admission; storage hosts use the same data primitives.

Build a versioned record decoder from your field set and domain decoder, then admit the current format and refuse an older schema, as in [kernel-codec.luau](../../examples/snippets/kernel-codec.luau):
```luau
local Codec = require("@play/src/kernel/codec")
local Value = require("@play/src/kernel/value")

type Row = { schemaVersion: number, amount: number }

local copy = Codec.versioned({
	version = 2,
	fields = { schemaVersion = true, amount = true },
	required = true,
	decode = function(raw: Value.Raw): (Row?, string?)
		local amount = Value.whole(raw.amount, 0, 100)
		if amount == nil then
			return nil, "amount_invalid"
		end
		return { schemaVersion = 2, amount = amount }, nil
	end,
})
local row = assert(copy({ schemaVersion = 2, amount = 7 }))
assert(row.amount == 7)
assert(select(2, copy({ schemaVersion = 1, amount = 7 })) == "schema_unsupported")
```

## kernel-result

`src/kernel/result` owns the shared success or refusal envelope. Exact exported types and helpers are in the
[signature appendix](../api-signatures.md#kernelresult). It has no mutable state or host requirements. A refusal has a
required reason and optional detail; a success carries the operation's value, which may itself be nil. Envelope fields
are read-only; payload ownership stays with its domain.

Check `ok` before accessing the payload. The `reason` helper returns nil for success and the refusal reason otherwise,
without changing the envelope. Constructors do not freeze payloads or decode untrusted data; domain codecs still own
admission. `unwrap` returns a successful value, including nil, or raises the refusal reason. Use it when failure should
abort the caller, such as fixture setup. Runtime bindings that must return a refusal should branch on `ok` instead.

Atomic storage and lease operations use this contract. Other domain responses remain described by their respective area
pages.

Run the [atomic store specification](../../src/kernel/store.verify.luau):
```sh
lute run tools/gate.luau --only specs --file src/kernel/store.verify.luau
```

It exercises successful absent reads, required refusal reasons, malformed backend envelopes and divergent committed
readbacks against fake storage ports.

Return the shared envelope from an operation, branch on `ok` at a runtime boundary and unwrap where failure should abort, as in [kernel-result.luau](../../examples/snippets/kernel-result.luau):
```luau
local Result = require("@play/src/kernel/result")

local function halve(amount: number): Result.Result<number>
	if amount % 2 ~= 0 then
		return Result.fail("amount_odd", tostring(amount))
	end
	return Result.ok(amount / 2)
end

local even = halve(8)
assert(even.ok and even.value == 4 and Result.reason(even) == nil)
local odd = halve(7)
assert(not odd.ok and odd.reason == "amount_odd" and odd.detail == "7")
assert(Result.reason(odd) == "amount_odd")
assert(Result.unwrap(even) == 4)
local raised, message = pcall(Result.unwrap, odd)
assert(not raised and string.find(tostring(message), "amount_odd", 1, true) ~= nil)
```
