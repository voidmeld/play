# Quests and events

[API reference](../api.md) · [Signatures](../api-signatures.md)

## quest

Index declarative objectives and coordinate saved journals, quest progress projections, runs and claims.

[quest.luau](../../examples/snippets/quest.luau) begins with its require:
```luau
local Quest = require("@play/src/core/quest")
```

Declare objective kinds, index your quests and route a gameplay event to the objectives it credits, as in [quest.luau](../../examples/snippets/quest.luau):
```luau
local catalog = Quest.objectives.catalog({
	order = { "kill", "collect" },
	kinds = {
		kill = { event = "mob_killed", required = { "mobId" } },
		collect = { event = "item_collected", required = { "itemId" }, targetIdField = "itemId" },
	},
})
local index = Quest.index.index({ catalog = catalog, quests = quests })
local credited = index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-a" } })
assert(#credited == 1 and credited[1].questId == "quest-a" and credited[1].objectiveId == "slay")
assert(#index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-b" } }) == 0)
local sources = index.byTarget("item_collected", "itemId")
assert(sources.copper_ore[1].objectiveId == "gather")
```

**State shape.** `Objective`, `Binding` and `Event` describe matching; counters hold completions; run `RunState` holds
members/phases/history; claims retain invitation and replacement identity. Journal `Record` holds an exact version,
zone/character identity, quest status/step/count maps and semantic event receipt identities. Its parser copies admitted
maps and applies configured bounds and vocabulary.

**Operations.** Signatures: [claims](../api-signatures.md#corequestclaims), [counter](../api-signatures.md#corequestcounter),
[index](../api-signatures.md#corequestindex), [lifecycle](../api-signatures.md#corequestlifecycle),
[markers](../api-signatures.md#corequestmarkers), [objectives](../api-signatures.md#corequestobjectives),
[run](../api-signatures.md#corequestrun).
- [journal](../api-signatures.md#corequestjournal): `journal` configures creation, decoding, bounded copying, saved-quest conversion and identity keys.
- [progress](../api-signatures.md#corequestprogress): `progress` configures admission, prerequisites, exclusive paths, objective lookup, ordered counts and replay status.

**Required host operations.** Supply objective kinds/targets, quest definitions, level/marker policy, package/run
admission and claim transforms. The game installs actor progress and persists rewards. Journals additionally need the
current saved version, bounds, status vocabulary, receipt status and literal namespace plus semantic-event identity
policy. The game owns the known quest catalog, leases, schema migration, authoritative installation, storage keys and
ordered persistence. Journal parsing does not write storage.

`storageQuests(record)` and `fromStorageQuests(zoneId, characterId, stored, knownQuestIds?, repair?)` apply one shared
rule set. `storageQuests` refuses every journal that `fromStorageQuests` would refuse without `knownQuestIds`, so a
journal it returns loads back. Both refuse `quest_progress_counts_missing:<questId>` for a claimable status at a step
above 0 with no counts or with empty counts. `storageQuests` refuses `reserved_quest_id:<questId>` for a quest ID that
starts with the event prefix. `fromStorageQuests` refuses `unknown_quest_id:<questId>` when `knownQuestIds` is given and
does not hold `true` for the ID. When several quests are refused, the reason names the first in ID order.

`repair` is `(questId, progress) -> counts?`. `fromStorageQuests` calls it once for each stored quest that lacks its
counts, in ID order, with a frozen `{ status, step }`. The returned counts pass the same bounds as stored counts and
fill the returned record. `nil` or an empty table keeps `quest_progress_counts_missing:<questId>`. Invalid counts refuse
`counts_not_a_table:<questId>`, `too_many_counts:<questId>` or `invalid_objective_count:<questId>`. Without `repair` the
refusal stays. The journal never guesses counts.

Progress uses four typed content/quest/objective/actor projections, a realm-admission policy and six status names.
Definitions and objectives remain generic: lookups return their original game types. Metadata projections must be pure
and stable during a reducer call. Keep content layout, realm/class catalogs, rewards, objective/spatial policy and
authoritative state installation in the game. Align the six progress statuses with the journal's admitted vocabulary.

`reconcileOrdered` updates the progress map supplied by the actor projection. Call it with a draft owned by the
authoritative reducer. Other progress operations query that state and do not reserve or install it.

Use `run.encounters` to drive an encounter from authoritative mob readings. Supply the room projection, spawn
constructors, identity functions, call limits and checkpoint radius. `enterRoom` starts the attempt. A missing reading
keeps an enemy pending. A new successful cast sequence can add reinforcements. `advance` emits calls first, installs the
observed tracker, then installs and emits any next wave or boss adds. A true return signals room completion. At a
checkpoint, `advance` samples member positions and uses horizontal distance. In combat, it reads each tracked mob by
instance ID. `run.sharedCycle` supplies timed repopulation, presence and reinforcement rules for shared rooms. Occupied
rooms get a fresh warning when they clear or reach the configured delay cap. The
[run specification](../../src/core/quest/run.verify.luau) exercises both encounter models.

Use `objectives.nextRoom` with the host's room order and name projection. It returns the first room with unfinished
packs, the boss step after all required packs clear, or the return step after a boss defeat. `resumeRooms` copies
recorded defeats for the same character and cycle. `absorbDefeats` merges newly observed defeat keys into that copy.
`projectedRoom` selects the active phase or the completed run's entrance. The host supplies waypoint positions and text.
See the [objective specification](../../src/core/quest/objectives.verify.luau).

**Runnable example.** `lute run tools/gate.luau --file src/core/quest/counter.verify.luau --name "counts level-eligible quests and turned-in completions"`

Run the [journal fixture](../../src/core/quest/journal.verify.luau) with:
```sh
lute run tools/gate.luau --file src/core/quest/journal.verify.luau
```

It also proves that every journal it stores loads back, that an unloadable journal is refused before it is stored and
that repair uses only the counts the caller supplies.

Run the [progress fixture](../../src/core/quest/progress.verify.luau) with:
```sh
lute run tools/gate.luau --file src/core/quest/progress.verify.luau
```

**Invariants.** Objective metadata cannot become unintended event targets. Bindings retain authored order. Accepted
phases replay safely; conflicting phase identities refuse. Saved journals refuse unsupported versions, malformed counts,
unknown quests and over-budget records. Semantic receipts have a separate validated shape. A step above 0 in a claimable
status requires objective counts, when a journal is stored and when it is loaded. A journal that `storageQuests` returns
loads back through `fromStorageQuests` when every ID is known. A quest ID never starts with the event prefix in storage.
The `counter`, `index` and `lifecycle` module tables and their factory results are frozen. `lifecycle(config).catalog`
is the caller's own catalog table, returned as supplied and never frozen by Play. Quest admission requires known
matching realms, current eligibility, satisfied prerequisites, a compatible exclusive path and no existing progress.
Ordered reconciliation advances only the completed prefix and preserves replay identity. Conflicting or incomplete
branch metadata fails closed.

## events

Resolve configured event schedules and track participation through reward-ticket recovery.

[events.luau](../../examples/snippets/events.luau) begins with its require:
```luau
local Events = require("@play/src/core/events")
```

Configure the schedule over your catalog and reward keys, then resolve the active events and their merged effect for a moment in time, as in [events.luau](../../examples/snippets/events.luau):
```luau
local schedule = Events.schedule.schedule({
	catalog = catalog,
	schemaVersion = 1,
	maxRewardMultiplier = 3,
	multiplierKeys = { "xpMultiplier" },
	bonusKeys = { "tokens" },
	contentKeys = { "questIds" },
	killSwitch = "events",
	enabledFlag = "enabled",
})
assert((schedule.validateCatalog(nil)))
local active = schedule.resolve(nil, { nowUnix = 160 })
assert(#active.events == 2 and active.events[1].id == "muster")
assert(active.effect.rewards.xpMultiplier == 3 and active.effect.rewards.tokens == 3)
assert(table.concat(active.effect.contentScale.questIds, ",") == "quest-b,quest-c,quest-a")
```

**State shape.** `Catalog` contains configured events; schedule `Context` projects active effects; watch `State` tracks
phase, work, participants and tickets.

**Operations.** Signatures: [catalog](../api-signatures.md#coreeventscatalog),
[schedule](../api-signatures.md#coreeventsschedule), [watch](../api-signatures.md#coreeventswatch).

**Required host operations.** Supply calendars, rollout/admission rules, realm/work/protection definitions, clocks and
rewards. Persist grants and acknowledgments in the game. Schedule windows compare `nowUnix`, and a stored watch `State`
keeps its deadlines. Both need wall time comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/events/catalog.verify.luau --name "validates supplied schema and content hooks"`

**Invariants.** Resolution preserves priority and unique hooks. Returned content lists are detached. Reward tickets
retain identity across recovery. The `catalog`, `schedule` and `watch` module tables and every `catalog(config)`,
`schedule(config)` and `watch(config)` result are frozen; the configuration and its catalog are not.
