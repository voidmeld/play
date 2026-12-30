# Kernel logs and schemas

[API reference](../api.md) · [Signatures](../api-signatures.md)

## kernel-event-log

`src/kernel/event-log` exposes `create` with `Config<E, P>`, `State<E>`, `Projection<E, P>` and `Change<E, P>`. Supply
the required `maxId`, an optional `maxEvents` ceiling, an owned event decoder, identity and complete equality functions,
a fresh projection seed and an ordered `apply` callback. `maxId` is the longest event ID in bytes, a whole number from 1
to 1000000. `create` raises without it. An event whose ID is empty or longer than `maxId` refuses with
`event_id_invalid`. `apply` receives the projection, decoded event and prior admitted events; it can refuse time
regression, session ordering, negative balances or other domain invariants. Callbacks are pure and must treat borrowed
inputs as read-only. Decoder copies must own all mutable event fields.

`append` validates existing state, copies through the decoder, admits one event and returns a kernel result with state,
projection value and `replayed`. Equal IDs replay without reapplying; changed IDs refuse with `event_id_conflict`. Full
logs refuse new IDs, while identical replays work. `project` validates the exact `{ events = ... }` stored shape.
`replay` accepts a bounded dense event array, deduplicates identical events and rebuilds the projection in order.
`snapshot` returns an owned, validated state for persistence. All four return explicit kernel refusal results; rejected
inputs leave caller state unchanged. Keep the previous state for corrected retries. Ledger balances use a material/actor
projection and signed deltas; reputation uses a standing projection and credit events. Neither requires encoding domain
fields as a different event type.

`duplicateIds = "refuse"` rejects every duplicate stored ID with `state_invalid`, including equal events. The default
`"deduplicate"` retains equal-event deduplication and conflicting-ID refusals. Append retries still replay an identical
event under either policy. Optional `projectRecord(raw)` runs before validation of state records, event arrays and
individual events, including appended events. It can strip metadata and metatables from existing stored shapes; its
output must pass the normal exact-record, dense-array and event-decoder checks. Projector exceptions normalize to nil
and follow those checks' usual refusals. Keep it pure and return owned data. The decoder can freeze its detached events.
Without a projector, plain-table validation is unchanged. Omit `maxEvents` for no event ceiling, or supply a positive
finite integer; a configured ceiling continues to apply before replay deduplication and to new appends.

Run `lute run tools/gate.luau --only specs --file src/kernel/event-log.verify.luau`.

[kernel-event-log.luau](../../examples/snippets/kernel-event-log.luau) begins with its requires:
```luau
local Log = require("@play/src/kernel/event-log")
local Value = require("@play/src/kernel/value")
```

Create a log from your decoder, identity, equality, seed and ordered apply callbacks, then append events and rebuild the projection from the stored shape, as in [kernel-event-log.luau](../../examples/snippets/kernel-event-log.luau):
```luau
local log = Log.create({ maxId = 16, decode = decode, identity = identity, equal = equal, seed = seed, apply = apply })
local credit = log.append(empty, { id = "event-1", actor = "actor-a", delta = 5 })
assert(credit.ok and credit.value.value["actor-a"] == 5 and not credit.value.replayed)
local retry = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 5 })
assert(retry.ok and retry.value.replayed and #retry.value.state.events == 1)
local conflict = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 6 })
assert(not conflict.ok and conflict.reason == "event_id_conflict")
local overdraw = log.append(credit.value.state, { id = "event-2", actor = "actor-a", delta = -6 })
assert(not overdraw.ok and overdraw.reason == "balance_negative")
local rebuilt = log.project({ events = credit.value.state.events })
assert(rebuilt.ok and rebuilt.value.value["actor-a"] == 5)
```

## kernel-schema-validator

`src/kernel/schema-validator` checks authored content, such as item, recipe and spawn catalogs, against a shape you
declare. It reports every problem with its path instead of stopping at the first one. It has no persistent state or host
operations. Exact declarations are in the [signature appendix](../api-signatures.md#kernelschema-validator).

Declare the shape of each catalog, then check all rows and the references between them, as in [kernel-schema-validator.luau](../../examples/snippets/kernel-schema-validator.luau):
```luau
local item = Schema.record({
	id = Schema.text({ max = 32 }),
	rarity = Schema.choice({ "common", "rare" }),
	price = Schema.optional(Schema.number({ min = 0, whole = true })),
})
local recipe = Schema.record({
	id = Schema.text(),
	makes = Schema.reference("items"),
	needs = Schema.list(
		Schema.record({ item = Schema.reference("items"), count = Schema.number({ min = 1, whole = true }) }),
		{ min = 1, uniqueBy = { "item" } }
	),
})
local catalogs: { [string]: Schema.Catalog } = { items = { row = item }, recipes = { row = recipe } }
local report = Schema.validateCatalogs(catalogs, {
	items = { { id = "ore", rarity = "common" }, { id = "bar", rarity = "common", price = 5 } },
	recipes = { { id = "smelt", makes = "bar", needs = { { item = "coal", count = 1 } } } },
})
assert(not report.ok)
assert(Schema.describe(report) == 'recipes[1].needs[1].item: reference: "coal" is not in items')
```

| Schema | Accepts |
| --- | --- |
| `text(options?)` | A nonempty string. Options: `max` bytes, a Luau `pattern`, `allowEmpty`. |
| `number(options?)` | A finite number. Options: `min`, `above` (exclusive), `max`, `whole`. |
| `flag()` | A boolean. |
| `choice(values)` | One of the listed strings. |
| `reference(catalog)` | A string that is an id of the named catalog. |
| `list(schema, options?)` | A list without gaps. Options: `min` and `max` entries, `unique` for scalar entries, `uniqueBy` for the fields that identify a row. |
| `map(schema, options?)` | A table with string keys. Options: a `key` schema, `min` and `max` entries. |
| `record(fields, options?)` | A table with the declared fields and no others. `open = true` allows others. `rule(row, report)` checks fields against each other. |
| `optional(schema)` | The same value, or nil. |

`validate(schema, value, known?)` returns a frozen `Report` with `ok` and `problems`. `known` maps a catalog name to its
set of ids. `validateCatalogs(catalogs, content, external?)` collects the ids of every catalog first, so catalogs may
refer to each other in any order. Each `Catalog` has a `row` schema and an optional `key`, the id field, which is `id`
by default. Ids must be unique. `external` supplies ids that live outside this content. Naming a catalog in both raises
an error. `describe(report)` returns one line for each problem.

A `Problem` has a `kind`, a `path` such as `recipes[2].needs[1].item` and a `detail` for people. Branch on `kind` and
`path`, not on `detail`. The kinds are `missing`, `unknown`, `type`, `empty`, `bounds`, `choice`, `pattern`,
`duplicate`, `reference` and `rule`. Problems keep one order for the same input: declared fields by name, then unknown
fields, then the rule. A rule runs only when its record has no other problem, so it can read the declared fields.

The validator never changes, copies or freezes the value, and it does not give an untrusted value a type. Use a
[codec](kernel-records.md#kernel-codec) to decode saved records and remote payloads. Tables with a metatable are refused.
A schema is trusted configuration: an empty choice or a bound that is not finite raises when you declare it.
```sh
lute run tools/gate.luau --file src/kernel/schema-validator.lute.verify.luau
```
