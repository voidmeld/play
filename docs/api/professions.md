# Professions and orders

[API reference](../api.md) · [Signatures](../api-signatures.md)

## professions

[professions.luau](../../examples/snippets/professions.luau) begins with its require:
```luau
local Professions = require("@play/src/core/professions")
```

Configure the progression model, restore a saved state for its character, admit the issued tokens and accept the active order, as in [professions.luau](../../examples/snippets/professions.luau):
```luau
local progression = Professions.progression.create({
	nodeIds = { copper_ore = true },
	milestones = { gather = { transactionId = "first:gather", eventKind = "gathered" } },
	orders = { supply = order },
	maxTokenLength = 12,
})
local saved = progression.default()
saved.gatherSlots.copper_ore = 2
saved.milestones.gather = progression.milestone("actor-a", "gather")
local restored = assert(progression.normalize(saved, "actor-a"))
local tokens = assert(progression.tokens(issued))
local accepted = assert(Professions.workOrders.step(restored.workOrder.state, order, { kind = "accept" }, 1))
assert(tokens.order == "order:1" and accepted.state.phase == "accepted")
local forged, reason = progression.normalize(saved, "actor-b")
assert(forged == nil and reason == "milestone_invalid")
```

### Tokens, work orders and milestones

`professions.tokens.create({ names, maxLength })` returns `normalize` and `matches`. Issue unpredictable action tokens
on the server. Bind them to the authoritative character and interaction revision. Rotate tokens in the same transaction
as the action. Play validates tokens; it does not generate randomness or commit state. `normalize(raw, allowEmpty)`
rejects missing or unknown names, duplicate nonempty values, metatables and malformed tokens. Allow empty tokens only
for saved states without issued actions. `matches(raw, name, supplied)` never accepts an empty token.

`professions.milestones.create(definitions)` returns `receipt(characterId, name)` and `normalize(raw, characterId)`.
Each definition supplies a stable transaction ID and event kind. Each receipt also contains the character ID.
Normalization rejects unknown milestones and receipts whose complete identity differs from the configured milestone and
character. Record receipts only after validated gameplay. A receipt alone does not authorize inventory or reward
changes.

`professions.workOrders` exposes the same reducer as `orders.work`; both paths share one implementation. Supply unique
step IDs, unique tags, positive targets and a reward ID. Accept the order and apply validated progress. Complete every
step before claiming with a stable event ID. The saved state keeps its last clock value and refuses an earlier one. So
supply wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). A replay reports the original
reward with `replayed = true`. Grant rewards only for fresh claims. Commit consumed items, progress, the claim receipt
and the reward together through the authoritative host.

`professions.progression.create(config)` composes gather slots, milestone receipts, action tokens and one active order.
Supply allowed node IDs, milestone definitions, an order catalogue and the token length. Its action tokens are `craft`,
`equip` and `order`. Revisions and gather slots are safe nonnegative integers. Capability rank is zero before a claim
and one after a claim. The consumer owns what that rank unlocks. `default()` creates an empty state.
`normalize(raw, characterId)` returns a detached state or `nil, reason` for corrupt data. `tokens(raw)` admits a
complete issued token set. `milestone(characterId, name)` constructs a configured receipt. Keep item IDs, order text,
reward values, stations and UI in the consumer.

The [progression specification](../../src/core/professions/progression.verify.luau) exercises tokens, identity, restoration and reward replay:
```sh
lute run tools/gate.luau --file src/core/professions/progression.verify.luau
```

Run skills, recipe transactions, harvesting, fishing and gathering sessions.

### Skills

`skills.create(config)` copies `config.catalogue`, each of its rows and `config.skillUpChance`. Your tables stay
unfrozen, and editing them later does not change the rules. `core.catalogue`, `core.byId` and `core.SKILL_UP_CHANCE` are
frozen copies. `normalize(raw)` keeps a skill only when it is a finite whole number from `startSkill` to `skillCap`.
`sameState(left, right)` is true when `skills`, `recipes` and `questInputs` hold the same keys with equal values. An
absent `questInputs` equals only another absent one; it differs from an empty table. `freezeState(state)` returns a
frozen deep copy of `skills`, `recipes` and `questInputs` and leaves `state` unchanged.

### Sessions

Check a session against each sample, as in [professions.luau](../../examples/snippets/professions.luau):
```luau
local started = assert(session.begin("gather", "copper_ore", 2, sampleAt(10, 0)))
local verdict, interruption = session.check(started, sampleAt(11, 40))
assert(verdict == "interrupt" and interruption == "moved")
assert(session.check(started, sampleAt(12, 0)) == "complete")
assert(select(2, session.check(started, sampleAt(math.nan, 0))) == "invalid_sample")
assert(select(2, session.begin("gather", "copper_ore", math.huge, sampleAt(10, 0))) == "invalid_sample")
```

`session.create({ moveTolerance, blocked })` raises `invalid move tolerance` unless `moveTolerance` is zero or greater.
Pass `math.huge` to allow any movement. `begin(kind, key, durationSec, sample)` returns a session or `nil, reason`. It
refuses with `invalid_sample` when the duration is not positive and finite, or when `now`, `x`, `z` or `health` is not
finite. It gives the same reason when the end time would not be finite. It then refuses with `dead`, the reason your
`blocked` policy returns, or `in_combat`, in that order. `check(session, sample)` returns `continue`, `complete` or
`interrupt` with a reason. It interrupts with `invalid_session` when the session's `endsAt`, `startX`, `startZ` or
`startHealth` is not finite. It interrupts with `invalid_sample` when the sample's `now`, `x`, `z` or `health` is not
finite. Both come before `dead`, the `blocked` reason, `in_combat`, `damaged` and `moved`, and neither asks the
`blocked` policy. `check` reads only the session and the sample you pass and keeps nothing. A host must drop the session
on the first verdict other than `continue`. Checked again with a later sample, a session that was interrupted can still
answer `complete`.

### Fishing

`fishing.create(config)` raises unless `waitMin` and `waitMax` are finite and zero or greater and `biteWindow` is finite
and greater than zero. The wait runs from `waitMin` at a roll of 0 to `waitMax` at a roll of 1. It reads those three
values once, so editing the configuration table later does not change them. `cast(line, state, now, waitRoll)` returns a
waiting line or `nil, reason`. It refuses with `invalid_sample` when `now` or `waitRoll` is not finite, then with
`line_in_water`, then with `profession_not_known`. It also refuses with `invalid_sample` when the clock is too large to
hold the bite window. A finite `waitRoll` outside 0 to 1 is clamped to the nearer bound. `hook(line, now)` returns
`true, "bite"` from the bite time up to the miss time. Otherwise it returns `false` with a reason. The reasons are
`invalid_sample` for a clock that is not finite, `not_cast` for an idle line, `too_early` before the bite, and
`too_slow` at or after the miss time. `pick(zoneId, skill, roll)` returns nil when nothing can bite or when `roll` is
not finite; a finite roll outside 0 to 1 is clamped. `reel(state, zoneId, rng)` refuses with `invalid_sample` when the
catch roll is not finite, and grants nothing. A skill roll that is not finite lands the catch without a skill point.

### Harvesting

`canAttempt`, `harvestNode` and `skinCorpse` give the same reason for the same refusal. They refuse with
`unknown_profession` when the profession is not in the catalogue, then `profession_not_known` when the character has not
learned it, then `skill_too_low`. None of them checks a row or raises for one, because rows arrive with each call while
a player gathers. A `maxYield` at or below `minYield` yields `minYield` without a yield roll, and fractional yields give
fractional quantities. A negative yield or one that is not finite can give a quantity that is negative or not finite, so
check the rows before you pass them. `harvestNode` and `skinCorpse` refuse with `invalid_sample` when a yield or extra
roll is not finite, and grant nothing. A finite yield or extra roll below 0 counts as 0, so a yield is never below
`minYield`. A skill roll that is not finite yields without a skill point.

### Gathering nodes

`gathering.create(config)` copies `config.realms`; your table stays unfrozen and `REALMS` is a frozen copy. `step` and
`computeYield` accept the amount `resolveYield` returns only when it is a whole number of at least 1. For any other
amount `step` returns nil and records no claim, and `computeYield` returns nil.

**State shape.** Skill `State` holds learned professions/recipes. Crafting `Plan` captures reagents/output. Fishing
`Line`, session `Session` and gathering `State` carry timing and claim identity.

**Operations.** Signatures: [fishing](../api-signatures.md#coreprofessionsfishing),
[harvest](../api-signatures.md#coreprofessionsharvest), [progression](../api-signatures.md#coreprofessionsprogression),
[tokens](../api-signatures.md#coreprofessionstokens), [types](../api-signatures.md#coreprofessionstypes).
- [crafting](../api-signatures.md#coreprofessionscrafting): `create`; `create(config)` returns `craft`, `plan` and the constant `MAX_STACK`.
- [gathering](../api-signatures.md#coreprofessionsgathering): `create`; `create(config)` returns `computeYield`, `emptyState`, `projectNode`, `step` and the constants `MAX_YIELD_MULTIPLIER`, `MIN_YIELD_MULTIPLIER` and `REALMS`.
- [milestones](../api-signatures.md#coreprofessionsmilestones): `create`; `create(definitions)` returns `normalize`, `receipt`.
- [session](../api-signatures.md#coreprofessionssession): `create`; `create(config)` returns `begin`, `check` and the constant `MOVE_TOLERANCE`.
- [skills](../api-signatures.md#coreprofessionsskills): `create`; `create(config)` returns `canLearn`, `canLearnRecipe`, `colorFor`, `copy`, `default`, `freezeState`, `knownRecipes`, `knows`, `learn`, `learnFromItem`, `learnRecipe`, `normalize`, `primaryCount`, `primarySlotsFree`, `profession`, `rollSkillUp`, `sameState`, `skillOf`, `skillUpChance`, `trainerRoster`, `unlearn`, the tables `catalogue` and `byId` and the constants `PRIMARY_SLOTS`, `SKILL_CAP`, `SKILL_UP_CHANCE` and `START_SKILL`.
- [workOrders](../api-signatures.md#coreorderswork): `emptyState`, `projectOrder`, `projectState`, `step`; the same module as `orders.work`.

**Required host operations.** Supply catalogs, skill curves/chances, quality and yield rules, stations, item/profile
operations, clocks and random samples. The adapter commits through injected profile/world ports.

Recipe `source` and `rung` are caller-defined labels. Play does not impose a game's source taxonomy or activity names;
the game owns their admission and presentation.

**Runnable example.** `lute run tools/gate.luau --file src/core/professions/professions.verify.luau --name "admits configured skills and releases recipes without changing the prior snapshot"`

**Invariants.** Failed crafting spends nothing. Node claims replay safely. Catalogs and game rewards remain
caller-owned. `session.check` keeps no state, so drop a session on its first verdict other than `continue`.

## orders

Advance work orders and realm patron payouts with durable claims.

[orders.luau](../../examples/snippets/orders.luau) begins with its require:
```luau
local Orders = require("@play/src/core/orders")
```

Admit the authored patron catalog, pay one turn-in for the goods it consumes and replay the same turn-in id without a second payout, as in [orders.luau](../../examples/snippets/orders.luau):
```luau
local patron = Orders.patron.patron(settings)
local catalog = assert(patron.catalog(authored))
local delivery = { turnInId = "turn-in-1", orderId = "order-a", realmId = "north", held = 7, atSec = 345610 }
local paid = patron.turnIn(patron.emptyState(), catalog, delivery)
assert(paid.ok and paid.payout == 24 and paid.consume == 6 and paid.itemId == "copper_ore")
local replay = patron.turnIn(paid.state, catalog, delivery)
assert(replay.replayed and replay.payout == 0 and replay.consume == 0)
```

**State shape.** Work `State` holds orders, steps, phases and claims. Patron `State` holds order progress, calendar
carry and payout history.

**Operations.** Signatures: [patron](../api-signatures.md#coreorderspatron), [work](../api-signatures.md#coreorderswork).

**Required host operations.** Supply catalog, payout/cap/calendar policy, command identity, clocks and reward
settlement. The host persists accepted state with rewards. A patron turn-in places `atSec` in a calendar week, and the
stored state keeps that week. The week needs wall time comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/orders/patron.verify.luau --name "accepts the authored catalog and refuses a payout above the weekly cap or a duplicate id"`

**Invariants.** Malformed definitions refuse. Progress follows declared steps. Claims replay without a second payout and
respect configured caps.
