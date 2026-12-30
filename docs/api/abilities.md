# Abilities, effects and stats

[API reference](../api.md) · [Signatures](../api-signatures.md)

## cast

Queue a cast near its cooldown deadline and reject stale wakeups.

Configure the queue window, admit a cast that arrives just inside its cooldown and consume it only with the matching token once it is due, as in [cast.luau](../../examples/snippets/cast.luau):
```luau
local Cast = require("@play/src/core/cast")

local rules = Cast.queue.rules({ windowSec = 0.4, minRetrySec = 0.05, maxRequeues = 4 })
local windows = Cast.queue.windows(10, 1.5, 0, 0)
local remaining = Cast.queue.remaining(windows, 11.25)
assert(remaining == 0.25 and not Cast.queue.ready(windows, 11.25))
local idle = Cast.queue.empty<<string>>()
local queued, entry = rules.enqueue(idle, "ability-a", 0, "on_gcd", remaining, 11.25)
assert(entry ~= nil and entry.dueAt == 11.5 and entry.requeues == 1)
local early, nothing = Cast.queue.take(queued, entry.token, 11.4)
assert(early == queued and nothing == nil)
local drained, due = Cast.queue.take(queued, entry.token, 11.5)
assert(due ~= nil and due.payload == "ability-a" and drained.queued == nil)
```

**State shape.** `State<T> = { nextToken, queued? }`; queued entries retain payload, due time and a generation token.
`Windows` holds independent deadlines.

**Operations.** Signatures: [queue](../api-signatures.md#corecastqueue).

**Required host operations.** Supply time from one steady clock of the process that owns the queue, queue-window/retry
tuning and immutable payloads. The game schedules wakeups, checks actor identity and executes the cast.

**Runnable example.** `lute run tools/gate.luau --file src/core/cast/queue.verify.luau --name "queue admission preserves reason, inclusive window and finite boundaries"`

**Invariants.** Window admission is inclusive. Only a matching due token is consumed. Refusals retain the previous
queue; cancellation invalidates old callbacks.

## effects

Advance timed effects, stacks, periodic deadlines and dispels.

Apply a timed effect, advance it, stack it to the authored cap and refresh its duration, as in [effects.luau](../../examples/snippets/effects.luau):
```luau
local Effects = require("@play/src/core/effects")

local timed = Effects.timed
local bleed: Effects.TimedApplication = { durationSec = 6, stackLimit = 2, tickInSec = 2 }
local applied = timed.application(nil, bleed)
assert(applied.stacks == 1 and applied.remainingSec == 6 and applied.tickInSec == 2)
local ticking = timed.advance(applied, 2)
assert(ticking.remainingSec == 4 and ticking.tickInSec == 0)
local stacked = timed.application(timed.application(ticking, bleed), bleed)
assert(stacked.stacks == 2 and stacked.remainingSec == 6 and stacked.tickInSec == 2)
local extended = timed.refresh(ticking, 3, "extend")
assert(extended.remainingSec == 7 and extended.totalSec == 9)
local spent = timed.advance(extended, 10)
assert(spent.remainingSec == 0 and timed.expired(spent, 1e-6) and not timed.expired(extended, 1e-6))
```

**State shape.** `Entry` holds source, stack count, duration/expiry and periodic timing. `Application` and `Refresh`
describe requested updates.

**Operations.** Signatures: [timed](../api-signatures.md#coreeffectstimed).

`advanceTicks(effect, dt, intervalSec, epsilon?)` advances an effect as `advance` does. It returns the new entry and the
number of ticks that came due. It rearms `tickInSec` to the time left until the next tick and carries any overshoot, so
ticks stay on their schedule. A long step counts every tick in it. A tick that lands on the effect's last moment counts,
and no tick counts after the effect ends. An effect without `tickInSec` never ticks. A timer that `advance` already
brought to zero ticks on the next call, even when `dt` is zero. Pass the `epsilon` you pass to `expired`, so rounding
cannot drop the tick at the end of the effect. Keep it far below the interval. It defaults to zero. A negative `dt`
counts no tick. A `dt` that is not finite is refused: `advanceTicks` returns a copy of the entry with every time
unchanged and counts no tick. It does not raise for `dt`, because one bad frame delta must not stop the other effects of
that frame. `intervalSec` must be positive and finite; any other value is a programming error and raises.
Count periodic ticks and rearm the timer, as in [effects.luau](../../examples/snippets/effects.luau):
```luau
local burn: Effects.TimedApplication = { durationSec = 6, tickInSec = 2 }
local burning, ticks = timed.advanceTicks(timed.application(nil, burn), 5, 2, 1e-6)
assert(ticks == 2 and burning.remainingSec == 1 and burning.tickInSec == 1)
local ended, last = timed.advanceTicks(burning, 5, 2, 1e-6)
assert(last == 1 and timed.expired(ended, 1e-6))
local after, none = timed.advanceTicks(ended, 5, 2, 1e-6)
assert(none == 0 and after.tickInSec == ended.tickInSec)
```

**Required host operations.** Supply applications, time/delta, refresh policy and stack caps. The host installs returned
timing and applies the counted ticks before it removes an expired effect. `advance` and `advanceTimes` only count
`tickInSec` down to zero; a host that uses them applies and rearms the tick itself.

**Runnable example.** `lute run tools/gate.luau --file src/core/effects/timed.verify.luau --name "applications increment to the authored cap and reset duration and tick phase"`

**Invariants.** Stack caps hold. Refresh resets the selected duration/tick phase. Expired effects do not continue
ticking; dispel selection is deterministic.

## control

Apply diminishing control durations with fixed reset deadlines.

Configure the duration steps and categories, then apply repeated control and install each returned state, as in [control.luau](../../examples/snippets/control.luau):
```luau
local Control = require("@play/src/core/control")

local rules = Control.diminishing.rules({
	resetSec = 18,
	multipliers = { 1, 0.5, 0.25, 0 },
	categories = {
		stun = { family = "hard", durationCapSec = 6, immunityPrice = 0, immunityMinSec = 0, immunityMaxSec = 0 },
	},
})
local fresh = Control.diminishing.empty()
local first = rules.apply(fresh, "stun", 8, 100)
assert(first.step == "full" and first.grantedSec == 6)
local second = rules.apply(first.dr, "stun", 4, 105)
assert(second.step == "reduced" and second.grantedSec == 2 and second.dr.stun.windowExpiry == 118)
local third = rules.apply(second.dr, "stun", 4, 110)
local fourth = rules.apply(third.dr, "stun", 4, 117)
assert(third.grantedSec == 1 and fourth.immune and fourth.grantedSec == 0)
```

**State shape.** `State` maps both category names and family names to `Bucket` values. A category's bucket counts its
duration steps until the reset deadline. A family's bucket holds that family's immunity window. `Category` selects
policy and `Result` returns the admitted duration and next state.

**Operations.** Signatures: [diminishing](../api-signatures.md#corecontroldiminishing).

**Required host operations.** Supply category definitions, duration steps, reset windows and time. The host applies
admitted control and installs state.

**Runnable example.** `lute run tools/gate.luau --file src/core/control/diminishing.verify.luau --name "duration steps retain a fixed reset deadline and saturate until exact expiry"`

**Invariants.** Steps saturate at immunity until reset. Exact expiry resets the bucket. A repeated application does not
slide the original reset deadline.

## stats

Turn a character's level, worn gear and active effects into the numbers combat and the character sheet read. These are
effective stats after level-tier caps, maximum health, armor mitigation, configured derived values such as attack or
spell power, and gated defensive chances such as dodge or block.

The game names its stats, its equipment slot rule and every coefficient. Play owns the pipeline: base, gear and effects
add into a total, the total passes the level-tier caps into effective stats, and formulas read the effective stats. One
configuration then feeds the server's damage rules and the client's character sheet, so the two never disagree.

[stats.luau](../../examples/snippets/stats.luau) begins with its require:
```luau
local Stats = require("@play/src/core/stats")
```

Build the rules once from your stat names, slot rule and coefficients, then read a worn character's sheet, a derived value and mitigated damage, as in [stats.luau](../../examples/snippets/stats.luau):
```luau
local sheets = Stats.sheet.rules({
	keys = { "armor", "might", "vigor" },
	slotAccepts = function(slot: string, category: string): boolean
		return slots[slot] == category
	end,
	tier = { levels = 10, soft = { might = 20 }, overSoft = 0.5 },
	health = { base = 50, perLevel = 10, stat = "vigor" },
	armor = { stat = "armor", constant = 100 },
	values = { attack = { terms = { { stat = "might" } } } },
})
local sheet = sheets.forSubject({ level = 3, equipment = { head = "cap", hand = "blade" } }, resolve)
assert(sheet.total.might == 26 and sheet.effective.might == 23)
assert(sheet.maxHealth == 72 and sheet.mitigation == 0.5)
assert(sheets.value("attack", sheet.effective) == 23)
assert(sheets.mitigate(40, sheet.effective.armor) == 20)
```

**State shape.** `SheetConfig` lists the stat `keys` and a `slotAccepts(slot, category)` rule for which item categories
count in which equipment slot. It lists a `SheetTier` (levels per tier, per-tier `soft` and `hard` caps, and the value
`overSoft` kept past a soft cap). It lists a `SheetHealth` (base, per level and an optional stat that adds whole
health), and a `SheetArmor` (the armor stat and the mitigation constant). It also lists optional `values` and `chances`
formulas. Optional `base` and `effects` resolvers supply per-level or per-subject stats such as class attributes or
active buffs. `chanceInputs(subject, effective, resolve)` returns a `SheetChanceInputs` row per allowed chance; a chance
it omits is zero, so the game decides when a weapon may parry or a shield may block.

A `SheetFormula` adds `base` and its `terms` in order, then optionally takes the `mean` of the terms, applies `scale`
and clips at `cap`. Each `SheetTerm` reads one `stat` or one named `input`, optionally floor-divides it by `per` and
multiplies it by `scale`. Items resolve through `SheetResolver` to a definition with a `slot` category and a `stats`
table, or through `aggregate` to a `SheetContribution`. A `SheetSheet` holds `level`, `base`, `gear`, `effects`,
`total`, `effective`, `maxHealth`, `mitigation` and `chances`. Every stat map holds one number per key.

**Operations.** Signatures: [sheet](../api-signatures.md#corestatssheet).

**Required host operations.** None. Supply item definitions through the resolver and character records with `level` and
`equipment` (slot to item id). Build the rules once from your content and share them between the server and the client.
Read `forSubject` for a character sheet, `effective` with your own totals for actors that do not wear items, `mitigate`
for incoming damage and `value` or `chances` for combat rolls. Rolls, random sources and presentation stay in the game.

**Runnable example.** `lute run tools/gate.luau --file src/core/stats/sheet.verify.luau --name "projects a subject's level, gear, effects, caps, health, mitigation and chances"`

**Invariants.** An item contributes only when its slot accepts its category and it is worn in exactly one slot.
Negative, non-finite and non-numeric amounts contribute nothing, and a total that would overflow keeps its last finite
value. Missing or nonsense levels read as level one. Past a soft cap only the `overSoft` share of the excess counts; a
hard cap clips. Maximum health is at least one and mitigated damage of a positive hit is at least one. Mitigation stays
below one. Unknown value names raise. Malformed configuration refuses at construction. Rules are pure and keep no state.
