# API signatures

[API reference](api.md) · [Play](../README.md)

The [API reference](api.md) owns usage, returns and failures.

## Signature appendix

Declarations below are generated. Edit the contracts in the [API reference](api.md) by hand.
Refresh this page with `lute run tools/generate-api.luau --write`.
The gate checks exact declarations and factory return operations against source.

Each module lists its exported types, then its functions and values. The indented lines after a factory are the
operations it returns; a factory whose result type is declared in the same module lists them in that type.

<details>
<summary>Exact declarations and factory returns</summary>

## `checks.lint-rules.play_boundaries`

[Source](../src/checks/lint-rules/play_boundaries.luau)

```luau
function lint(root: syntax.CstStatBlock, file: path.Path?, context: unknown?): { Finding }
name = "play_boundaries"
```

## `core.actors.aggro`

[Source](../src/core/actors/aggro.luau)

```luau
export type Point = { x: number, z: number }
export type Alert = { actorId: string, remainingSec: number, totalSec: number }
export type Curve = { perLevel: number, minFraction: number, maxFraction: number }
export type Config = { curve: Curve, epsilon: number? }
export type View<T> = (member: T) -> (string, string?, Point, boolean)
export type Rules = {
	read radius: (base: number, ownLevel: number, otherLevel: number) -> number,
	read reach: (base: number) -> number,
	read alertSec: (authored: unknown) -> number,
	read alert: (actorId: string, authored: unknown) -> Alert?,
	read advance: (alert: Alert, dt: number) -> (Alert?, boolean),
	read peer: <T>(member: T, members: { [string]: T }, radius: number, view: View<T>) -> T?,
}
function System.rules(config: Config): Rules
```

## `core.actors.circuit`

[Source](../src/core/actors/circuit.luau)

```luau
export type Stop = { point: Route.Point, wait: number }
export type Sample = { point: Route.Point, index: number, resting: boolean }
function Circuit.compile(stops: { Stop }, speed: number): (number) -> Sample
```

## `core.actors.engagement`

[Source](../src/core/actors/engagement.luau)

```luau
export type Policy<T> = {
	side: (T) -> string,
	eligible: (T, T) -> boolean,
	resolve: (T, T) -> (),
}
export type Fighter = { read id: string, read pos: Route.Point, read targetId: string? }
function Engagement.assignTargets(
	attackers: { read [number]: Fighter },
	rivals: { read [number]: Fighter },
	senseStuds: number,
	across: Route.Point?,
	lateralWeight: number?
): { [string]: string }
function Engagement.step<T>(groups: { T }, policy: Policy<T>): number
```

## `core.actors.group`

[Source](../src/core/actors/group.luau)

```luau
export type Policy<T> = (group: T, elapsed: number) -> ()
function Group.advance(
	path: { Route.Point },
	distance: number,
	speed: number,
	elapsed: number
): (number, Route.Point, Route.Point)
function Group.slot(anchor: Route.Point, heading: Route.Point, forward: number, lateral: number): Route.Point
	x = anchor.x + heading.x * forward - heading.z * lateral
	z = anchor.z + heading.z * forward + heading.x * lateral
function Group.update<T>(group: T, elapsed: number, policies: { Policy<T> })
```

## `core.actors`

[Source](../src/core/actors/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.actors.AggroPoint` = `core.actors.aggro.Point`
- `core.actors.AggroAlert` = `core.actors.aggro.Alert`
- `core.actors.AggroCurve` = `core.actors.aggro.Curve`
- `core.actors.AggroConfig` = `core.actors.aggro.Config`
- `core.actors.AggroView` = `core.actors.aggro.View<T>`
- `core.actors.AggroRules` = `core.actors.aggro.Rules`
- `core.actors.LeashPoint` = `core.actors.leash.Point`
- `core.actors.LeashPursuit` = `core.actors.leash.Pursuit`
- `core.actors.LeashWatch` = `core.actors.leash.Watch`
- `core.actors.LeashVerdict` = `core.actors.leash.Verdict`
- `core.actors.LeashConfig` = `core.actors.leash.Config`
- `core.actors.LeashRules` = `core.actors.leash.Rules`
- `core.actors.RespawnConfig` = `core.actors.respawn.Config`
- `core.actors.RespawnGrace` = `core.actors.respawn.Grace`
- `core.actors.RespawnRules` = `core.actors.respawn.Rules`
- `core.actors.CircuitStop` = `core.actors.circuit.Stop`
- `core.actors.CircuitSample` = `core.actors.circuit.Sample`
- `core.actors.GroupPolicy` = `core.actors.group.Policy<T>`
- `core.actors.EngagementFighter` = `core.actors.engagement.Fighter`
- `core.actors.EngagementPolicy` = `core.actors.engagement.Policy<T>`
- `core.actors.RoutePoint` = `core.actors.route.Point`
- `core.actors.RouteAvoid` = `core.actors.route.Avoid`
- `core.actors.RouteRoads` = `core.actors.route.Roads`

```luau
export type API = {
	read circuit: typeof(Circuit),
	read group: typeof(Group),
	read engagement: typeof(Engagement),
	read route: typeof(Route),
	read aggro: typeof(Aggro),
	read leash: typeof(Leash),
	read respawn: typeof(Respawn),
}
aggro = require("./actors/aggro")
circuit = require("./actors/circuit")
engagement = require("./actors/engagement")
group = require("./actors/group")
leash = require("./actors/leash")
respawn = require("./actors/respawn")
route = require("./actors/route")
```

## `core.actors.leash`

[Source](../src/core/actors/leash.luau)

```luau
export type Point = { x: number, z: number }
export type Pursuit = { idleSec: number?, unreachableSec: number?, anchor: Point? }
export type Watch = {
	origin: Point?,
	radius: number?,
	position: Point,
	aggroRadius: number,
	target: Point?,
	unreachable: boolean,
	fleeing: boolean,
}
export type Verdict = "hold" | "leash" | "unreachable" | "timeout"
export type Config = {
	pursuitTimeoutSec: number,
	strayMultiplier: number,
	unreachableSec: number,
	evadeSpeedMultiplier: number,
	epsilon: number?,
}
export type Rules = {
	read radius: (authored: unknown) -> number?,
	read distance: (a: Point, b: Point) -> number,
	read inside: (origin: Point?, radius: number?, point: Point) -> boolean,
	read engage: (at: Point?) -> Pursuit,
	read pursue: (state: Pursuit, watch: Watch, dt: number) -> (Pursuit, Verdict),
	read evade: (position: Point, origin: Point, moveSpeed: number, dt: number) -> (Point, boolean),
}
function System.rules(config: Config): Rules
```

## `core.actors.respawn`

[Source](../src/core/actors/respawn.luau)

```luau
export type Config = { delayTicks: number, graceSec: number, epsilon: number? }
export type Grace = { actorId: string, remainingSec: number }
export type Rules = {
	read delay: (authored: unknown) -> number,
	read at: (defeatTick: number, authored: unknown) -> number,
	read due: (nowTick: number, at: number?) -> boolean,
	read grace: (killerId: string?) -> Grace?,
	read hold: (grace: Grace?, dt: number, holds: boolean) -> Grace?,
}
function System.rules(config: Config): Rules
```

## `core.actors.route`

[Source](../src/core/actors/route.luau)

```luau
export type Point = { y: number?, x: number, z: number }
export type Avoid = { read at: Point, read radius: number }
export type Roads = {
	read nodes: { Point },
	read links: { { [number]: number } },
}
SNAP_SLACK = 30
function Path.alongRoads(roads: Roads, from: Point, to: Point, avoid: { Avoid }?): { Point }
function Path.distance(a: Point, b: Point): number
function Path.headingAt(points: { Point }, s: number): Point
	x = dx / length
	z = dz / length
function Path.length(points: { Point }): number
function Path.nearestS(points: { Point }, target: Point): number
function Path.pointAt(points: { Point }, s: number): Point
	x = last.x
	z = last.z
function Path.roads(routes: { { points: { Point } } }, joinDistance: number): Roads
function Path.truncate(points: { Point }, s: number): { Point }
```

## `core.bank`

[Source](../src/core/bank/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.bank.VaultInventory` = `core.bank.vault.Inventory`
- `core.bank.VaultRequest` = `core.bank.vault.Request`
- `core.bank.VaultState` = `core.bank.vault.State`
- `core.bank.VaultConfig` = `core.bank.vault.Config<T>`
- `core.bank.VaultVault` = `core.bank.vault.Vault<T>`

```luau
export type API = {
	read vault: typeof(Vault),
}
vault = require("./bank/vault")
```

## `core.bank.vault`

[Source](../src/core/bank/vault.luau)

```luau
export type Inventory = { [string]: number }
export type Request =
	{ kind: "deposit" | "withdraw", itemId: string, count: number, bankerId: string, requestId: string }
export type State = { items: Inventory, receipts: { [string]: Request }, receiptOrder: { string } }
export type Config<T> = {
	maxStack: number,
	maxBagSlots: number,
	maxBankSlots: number,
	maxReceipts: number,
	itemIdLimit: number,
	bankerIdLimit: number,
	requestIdLimit: number,
	readProfile: (T) -> unknown,
	writeProfile: (T, Inventory, State) -> T,
	permanent: (string) -> boolean,
	fits: (T, Inventory, Inventory) -> boolean,
	transfer: (T, Request) -> T,
}
export type Vault<T> = {
	read sameRequest: (Request, Request) -> boolean,
	read default: () -> State,
	read request: (unknown) -> Request?,
	read project: (unknown) -> State?,
	read apply: (T, unknown) -> (T?, string?),
}
function Bank.adjust(
	inventory: Inventory,
	itemId: string,
	delta: number,
	maxCount: number,
	maxEntries: number
): (Inventory?, string?)
function Bank.vault<T>(config: Config<T>): Vault<T>
	sameRequest = function sameRequest(first: Request, second: Request): boolean
	default = function default(): State
	request = function request(value: unknown): Request?
	project = function project(value: unknown): State?
	apply = function(profile: T, value: unknown): (T?, string?)
```

## `core.cast`

[Source](../src/core/cast/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.cast.QueueConfig` = `core.cast.queue.Config`
- `core.cast.QueueEntry` = `core.cast.queue.Entry<T>`
- `core.cast.QueueState` = `core.cast.queue.State<T>`
- `core.cast.QueueWindows` = `core.cast.queue.Windows`

```luau
export type API = {
	read queue: typeof(Queue),
}
queue = require("./cast/queue")
```

## `core.cast.queue`

[Source](../src/core/cast/queue.luau)

```luau
export type Config = { windowSec: number, maxRequeues: number, minRetrySec: number }
export type Entry<T> = { token: number, payload: T, requeues: number, dueAt: number }
export type State<T> = { nextToken: number, queued: Entry<T>? }
export type Windows = { gcdReadyAt: number, castReadyAt: number, channelReadyAt: number }
function Queue.cancel<T>(state: State<T>, token: number?): State<T>
	nextToken = state.nextToken
function Queue.empty<T>(): State<T>
	nextToken = 1
function Queue.ready(windows: Windows, now: number): boolean
function Queue.remaining(windows: Windows, now: number): (number, number, number)
function Queue.rules(config: Config)
	shouldQueue = function shouldQueue(reason: string?, remainingSec: number?): boolean
	delayFor = function delayFor(remainingSec: number): number
	minimumCadenceSec = function(gcdSec: number): number
	enqueue = function enqueue<T>(
			state: State<T>,
			payload: T,
			requeues: number,
			reason: string?,
			remainingSec: number?,
			now: number
		): (State<T>, Entry<T>?)
function Queue.take<T>(state: State<T>, token: number, now: number): (State<T>, Entry<T>?)
	nextToken = state.nextToken
function Queue.windows(now: number, gcdSec: number, castSec: number, channelSec: number): Windows
	gcdReadyAt = now + gcdSec
	castReadyAt = now + castSec
	channelReadyAt = now + channelSec
```

## `core.character`

[Source](../src/core/character/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.character.RespawnHostRefresh` = `core.character.respawn-host.Refresh<C>`
- `core.character.RespawnHostObservation` = `core.character.respawn-host.Observation<C>`
- `core.character.RespawnHostDependencies` = `core.character.respawn-host.Dependencies<P, C, H, O, S>`
- `core.character.RespawnHostHost` = `core.character.respawn-host.Host<P, C, O>`

```luau
export type API = {
	read respawn_host: typeof(RespawnHost),
}
respawn_host = require("./character/respawn-host")
```

## `core.character.respawn-host`

[Source](../src/core/character/respawn-host.luau)

```luau
export type Refresh<C> = { previous: C?, character: C?, invalid: boolean? }
export type Observation<C> = {
	characterPresent: boolean,
	engineCharacter: C?,
	liveBody: boolean,
	actorPresent: boolean,
	alive: boolean,
	hp: number?,
	zoneId: string,
}
export type Dependencies<P, C, H, O, S> = {
	owner: O,
	child: (O) -> O,
	dispose: (O) -> (),
	own: (O, () -> ()) -> (),
	clock: () -> number,
	schedule: (number, () -> ()) -> () -> (),
	spawn: (() -> ()) -> () -> (),
	pollSec: number,
	observe: (O, P, (Observation<C>) -> ()) -> (),
	sample: (P) -> Observation<C>,
	stamp: (P, string) -> boolean,
	record: (P, string) -> (),
	error: (P, unknown) -> (),
	characterChanged: (P) -> (),
	rememberBody: (P) -> (),
	nextPending: (boolean?, boolean, number?, number, boolean) -> number?,
	recordDeath: (P) -> (),
	onCancel: (P, string) -> (),
	onUntrack: (P) -> (),
	canSchedule: (P) -> boolean,
	delaySec: () -> number,
	automatic: (P) -> boolean,
	respawn: (P) -> boolean,
	ready: (P) -> (),
	isNative: (P) -> boolean,
	currentCharacter: (P) -> C?,
	observeCharacter: (O, P, (C?) -> ()) -> (),
	findHumanoid: (C) -> H?,
	waitHumanoid: (C) -> H?,
	prepareHumanoid: (H) -> (),
	observeDeath: (O, H, () -> ()) -> (),
	isDead: (H) -> boolean,
	engineDeath: (P) -> (),
	context: (P) -> S?,
	present: (P) -> boolean,
	refreshPending: (P, boolean) -> (),
}
export type Host<P, C, O> = {
	read pendingAt: { [P]: number },
	read watchers: { [P]: O },
	read plannedRefresh: { [P]: boolean },
	read refreshes: { [P]: Refresh<C> },
	read cancelPending: (P, string) -> (),
	read schedulePending: (P) -> (),
	read reschedule: () -> (),
	read track: (P) -> (),
	read untrack: (P) -> (),
	read refresh: <F>(
		P,
		(() -> boolean) -> (unknown, string?, F?),
		() -> boolean,
		() -> (),
		(F?, () -> boolean) -> ()
	) -> boolean,
	read dispose: () -> (),
}
function Respawn.completeSpawn<F>(
	spawn: () -> (unknown, string?, F?),
	valid: () -> boolean,
	current: () -> boolean,
	pause: () -> (),
	restore: (F?) -> ()
): (boolean, string?)
function Respawn.create<P, C, H, O, S>(deps: Dependencies<P, C, H, O, S>): Host<P, C, O>
```

## `core.chat.channels`

[Source](../src/core/chat/channels.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.chat.channels.Bucket` = `core.net.rate-limit.Bucket`
- `core.chat.channels.Budget` = `core.net.rate-limit.Config`

```luau
export type Member = {
	id: number,
	realm: unknown,
	party: unknown,
	guild: unknown,
	warband: unknown,
}
export type Audience = "say" | "realm" | "party" | "guild" | "warband" | "whisper"
export type Rule = {
	audience: Audience,
	sameRealm: boolean,
	selfDelivery: boolean,
}
function Channels.allows(rule: Rule, speaker: Member, listener: Member, reachable: boolean, pair: { number }?): boolean
function Channels.consume(bucket: Bucket?, budget: Budget, now: number, cost: number?): (boolean, Bucket)
function Channels.pairName(prefix: string, first: number, second: number): string
function Channels.parse(input: string, commands: { [string]: string }): (string?, string)
function Channels.trim<T>(lines: { T }, limit: number): { T }
function Channels.window<T>(lines: { T }, now: number, duration: number, timeOf: (T) -> number): { T }
```

## `core.chat`

[Source](../src/core/chat/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.chat.ChannelsMember` = `core.chat.channels.Member`
- `core.chat.ChannelsAudience` = `core.chat.channels.Audience`
- `core.chat.ChannelsRule` = `core.chat.channels.Rule`
- `core.chat.ChannelsBucket` = `core.chat.channels.Bucket`
- `core.chat.ChannelsBudget` = `core.chat.channels.Budget`

```luau
export type API = {
	read channels: typeof(Channels),
}
channels = require("./chat/channels")
```

## `core.combat.contact`

[Source](../src/core/combat/contact.luau)

```luau
export type Identity = { read id: string, read characterId: string?, read epoch: number?, read contentId: string? }
export type Plan<P> = {
	read source: Identity,
	read target: Identity,
	read equipmentToken: string?,
	read sequence: number,
	read startedTick: number,
	read anticipationSec: number,
	read contactSec: number,
	read recoverySec: number,
	read rangeStuds: number,
	read payload: P,
}
export type State<P> = {
	read plan: Plan<P>,
	read elapsedSec: number,
	read lastTick: number,
	read contacted: boolean,
	read reserved: boolean,
}
export type Status = "waiting" | "contact" | "complete" | "cancelled" | "missed"
export type Transition<P> = { read status: Status, read next: State<P>?, read reason: string? }
export type Config<P> = { read copyPayload: (unknown) -> (P?, string?), read epsilon: number, read idLimit: number }
export type API<P> = {
	read admit: (unknown) -> Result.Result<State<P>>,
	read advance: (unknown, unknown) -> Transition<P>,
	read resolve: (unknown, unknown) -> Transition<P>,
}
function configure<P>(config: Config<P>): API<P>
	admit = function admit(raw: unknown): Result.Result<State<P>>
	advance = function advance(raw: unknown, observation: unknown): Transition<P>
	resolve = function resolve(raw: unknown, observation: unknown): Transition<P>
```

## `core.combat.hits`

[Source](../src/core/combat/hits.luau)

```luau
export type Stream = "miss" | "crit" | "skill" | "avoid" | "block" | "flat"
export type Roll = (stream: Stream, key: string) -> number
export type Miss = { base: number, perLevelAbove: number, perSkillBelowCap: number, max: number }
export type Skill = { perLevel: number, upFloor: number, favoredGap: number }
export type Crit = { chance: number, multipliers: { [string]: number } }
export type Config = {
	miss: Miss,
	skill: Skill,
	crit: Crit,
	blockFraction: number,
	flatMiss: number,
	roll: Roll?,
}
export type StrikeKeys = { miss: string?, crit: string? }
export type Strike = {
	damage: number,
	kind: string,
	miss: number?,
	crit: boolean?,
	critBonus: number?,
	keys: StrikeKeys,
}
export type StrikeOutcome = "miss" | "crit" | "hit"
export type StrikeResult = { outcome: StrikeOutcome, damage: number }
export type DefendKeys = { avoid: string, block: string }
export type Defend = { damage: number, dodge: number?, parry: number?, block: number?, keys: DefendKeys }
export type DefendOutcome = "dodge" | "parry" | "block"
export type DefendResult = { damage: number, outcome: DefendOutcome? }
export type Rules = {
	read roll: Roll,
	read skillCap: (level: number?) -> number,
	read skill: (stored: unknown, level: number?, favored: boolean) -> number,
	read missChance: (
		attackerLevel: number,
		defenderLevel: number,
		skill: number,
		cap: number,
		hitBonus: number?
	) -> number,
	read skillUpChance: (skill: number, cap: number) -> number,
	read train: (skill: number, cap: number, key: string) -> number?,
	read critMultiplier: (kind: string) -> number,
	read strike: (input: Strike) -> StrikeResult,
	read defend: (input: Defend) -> DefendResult,
	read flatMiss: (key: string) -> boolean,
}
function System.exactHash(key: string): number
function System.exactRoll(stream: Stream, key: string): number
function System.hash(key: string): number
function System.rules(config: Config): Rules
```

## `core.combat`

[Source](../src/core/combat/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.combat.HitsStream` = `core.combat.hits.Stream`
- `core.combat.HitsRoll` = `core.combat.hits.Roll`
- `core.combat.HitsMiss` = `core.combat.hits.Miss`
- `core.combat.HitsSkill` = `core.combat.hits.Skill`
- `core.combat.HitsCrit` = `core.combat.hits.Crit`
- `core.combat.HitsConfig` = `core.combat.hits.Config`
- `core.combat.HitsStrikeKeys` = `core.combat.hits.StrikeKeys`
- `core.combat.HitsStrike` = `core.combat.hits.Strike`
- `core.combat.HitsStrikeOutcome` = `core.combat.hits.StrikeOutcome`
- `core.combat.HitsStrikeResult` = `core.combat.hits.StrikeResult`
- `core.combat.HitsDefendKeys` = `core.combat.hits.DefendKeys`
- `core.combat.HitsDefend` = `core.combat.hits.Defend`
- `core.combat.HitsDefendOutcome` = `core.combat.hits.DefendOutcome`
- `core.combat.HitsDefendResult` = `core.combat.hits.DefendResult`
- `core.combat.HitsRules` = `core.combat.hits.Rules`
- `core.combat.TargetingConfig` = `core.combat.targeting.Config`
- `core.combat.TargetingSource` = `core.combat.targeting.Source`
- `core.combat.TargetingSubject` = `core.combat.targeting.Subject`
- `core.combat.TargetingRefusal` = `core.combat.targeting.Refusal`
- `core.combat.TargetingCandidate` = `core.combat.targeting.Candidate`
- `core.combat.TargetingTap` = `core.combat.targeting.Tap`
- `core.combat.TargetingCycle` = `core.combat.targeting.Cycle`
- `core.combat.TargetingPick` = `core.combat.targeting.Pick`
- `core.combat.TargetingStanding` = `core.combat.targeting.Standing`
- `core.combat.TargetingTrack` = `core.combat.targeting.Track`
- `core.combat.TargetingRules` = `core.combat.targeting.Rules`

```luau
export type API = { read contact: typeof(Contact), read hits: typeof(Hits), read targeting: typeof(Targeting) }
contact = require("./combat/contact")
hits = require("./combat/hits")
targeting = require("./combat/targeting")
```

## `core.combat.targeting`

[Source](../src/core/combat/targeting.luau)

```luau
export type Config = {
	read rangeStuds: number,
	read closeStuds: number,
	read coneHalfAngleDeg: number,
	read aimWeight: number,
	read idleResetSec: number,
	read graceSec: number,
	read releaseStuds: number,
	read releaseSec: number,
	read tapIdleShare: number,
	read tapFriendlyShare: number,
}
export type Source = { read id: string, read faction: string?, read facingX: number, read facingZ: number }
export type Subject = {
	read id: string,
	read faction: string?,
	read alive: boolean,
	read ready: boolean,
	read sheltered: boolean,
	read sightClear: boolean,
	read attacking: boolean,
	read offsetX: number,
	read offsetZ: number,
}
export type Refusal =
	"target_dead"
	| "target_not_ready"
	| "target_self"
	| "target_friendly"
	| "target_sheltered"
	| "target_out_of_range"
	| "target_out_of_sight"
export type Candidate = {
	read id: string,
	read hostile: boolean,
	read distance: number,
	read inCone: boolean,
	read attacking: boolean,
	read aim: number,
}
export type Tap = { read id: string, read pixels: number, read hostile: boolean, read attacking: boolean }
export type Cycle = {
	signature: string,
	ids: { string },
	index: number,
	at: number,
	visited: { [string]: boolean },
}
export type Pick = { id: string, cycle: Cycle }
export type Standing = { read alive: boolean, read valid: boolean, read distance: number? }
export type Track = { read invalidSince: number?, read outsideSince: number? }
export type Rules = {
	read refusal: (source: Source, subject: Subject) -> Refusal?,
	read admit: (source: Source, subject: Subject, rangeStuds: number) -> Refusal?,
	read measure: (source: Source, subject: Subject) -> Candidate,
	read candidates: (source: Source, subjects: { Subject }) -> { Candidate },
	read choices: (visible: { Candidate }) -> ({ Candidate }, boolean),
	read order: (candidates: { Candidate }) -> { string },
	read press: (cycle: Cycle?, candidates: { Candidate }, selectedId: string?, now: number) -> Pick?,
	read tap: (choices: { Tap }, radius: number) -> string?,
	read keep: (track: Track, standing: Standing, now: number) -> (boolean, Track),
}
function Targeting.aim(offsetX: number, offsetZ: number, facingX: number, facingZ: number): number
function Targeting.nextInCycle(
	previous: Cycle?,
	selectedId: string?,
	now: number,
	idleResetSec: number,
	signature: string,
	rankedIds: () -> { string }
): Pick?
function Targeting.rules(config: Config): Rules
```

## `core.control.diminishing`

[Source](../src/core/control/diminishing.luau)

```luau
export type Bucket = { count: number, windowExpiry: number }
export type State = { [string]: Bucket }
export type Category = {
	family: string,
	durationCapSec: number,
	immunityPrice: number,
	immunityMinSec: number,
	immunityMaxSec: number,
}
export type Config = { resetSec: number, multipliers: { number }, categories: { [string]: Category } }
export type Step = "full" | "reduced" | "immune"
export type Result = { dr: State, grantedSec: number, multiplier: number, step: Step, immune: boolean }
function Diminishing.clone(state: State): State
function Diminishing.empty(): State
function Diminishing.rules(config: Config)
	apply = function apply(state: State, category: string, baseDurationSec: number, nowSec: number): Result
```

## `core.control`

[Source](../src/core/control/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.control.DiminishingBucket` = `core.control.diminishing.Bucket`
- `core.control.DiminishingState` = `core.control.diminishing.State`
- `core.control.DiminishingCategory` = `core.control.diminishing.Category`
- `core.control.DiminishingConfig` = `core.control.diminishing.Config`
- `core.control.DiminishingStep` = `core.control.diminishing.Step`
- `core.control.DiminishingResult` = `core.control.diminishing.Result`

```luau
export type API = {
	read diminishing: typeof(Diminishing),
}
diminishing = require("./control/diminishing")
```

## `core.craft`

[Source](../src/core/craft/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.craft.RecipesMaterialStack` = `core.craft.recipes.MaterialStack`
- `core.craft.RecipesRecipe` = `core.craft.recipes.Recipe`
- `core.craft.RecipesSourceRule` = `core.craft.recipes.SourceRule`
- `core.craft.RecipesConfig` = `core.craft.recipes.Config`
- `core.craft.RecipesCatalog` = `core.craft.recipes.Catalog`

```luau
export type API = {
	read recipes: typeof(Recipes),
}
recipes = require("./craft/recipes")
```

## `core.craft.recipes`

[Source](../src/core/craft/recipes.luau)

```luau
export type MaterialStack = { materialId: string, source: string, quantity: number }
export type Recipe = { id: string, rung: string, outputItemId: string, inputs: { MaterialStack } }
export type SourceRule = { min: number?, max: number? }
export type Config = { sources: { [string]: boolean }, rungs: { [string]: { [string]: SourceRule } } }
export type Catalog = { read projectRecipe: (unknown) -> Recipe? }
function Recipes.catalog(config: Config): Catalog
	projectRecipe = function(value: unknown): Recipe?
```

## `core.death.debt`

[Source](../src/core/death/debt.luau)

```luau
export type Config = { startLevel: number, slice: number }
export type Debt = {
	read START_LEVEL: number,
	read SLICE: number,
	read amount: (level: number, xp: number, xpForLevel: (number) -> number) -> number,
	read floor: (level: number, xp: number, delta: number, xpForLevel: (number) -> number) -> number,
	read settles: (alive: boolean, distance: number?, reach: number) -> boolean,
}
function System.debt(config: Config): Debt
```

## `core.death`

[Source](../src/core/death/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.death.DebtConfig` = `core.death.debt.Config`
- `core.death.DebtDebt` = `core.death.debt.Debt`
- `core.death.PlacesOffset` = `core.death.places.Offset`
- `core.death.PlacesPoint` = `core.death.places.Point`
- `core.death.PlacesPlace` = `core.death.places.Place`
- `core.death.PlacesPost` = `core.death.places.Post`
- `core.death.PlacesBeacon` = `core.death.places.Beacon`
- `core.death.PlacesOffer` = `core.death.places.Offer`
- `core.death.PlacesRefusal` = `core.death.places.Refusal`
- `core.death.PlacesConfig` = `core.death.places.Config`
- `core.death.PlacesPlaces` = `core.death.places.Places`
- `core.death.ReleasePoint` = `core.death.release.Point`
- `core.death.ReleaseChoice` = `core.death.release.Choice`
- `core.death.ReleaseDebtAction` = `core.death.release.DebtAction`
- `core.death.ReleasePoints` = `core.death.release.Points`
- `core.death.ReleaseOutcome` = `core.death.release.Outcome`
- `core.death.ReleaseResetState` = `core.death.release.ResetState`
- `core.death.ReleaseConfig` = `core.death.release.Config`
- `core.death.ReleaseRelease` = `core.death.release.Release`
- `core.death.RevivePoint` = `core.death.revive.Point`
- `core.death.ReviveAlly` = `core.death.revive.Ally`
- `core.death.ReviveRefusal` = `core.death.revive.Refusal`
- `core.death.ReviveWindow` = `core.death.revive.Window`
- `core.death.ReviveClaim` = `core.death.revive.Claim`
- `core.death.ReviveConfig` = `core.death.revive.Config`
- `core.death.ReviveRevive` = `core.death.revive.Revive`

```luau
export type API = {
	read debt: typeof(Debt),
	read places: typeof(Places),
	read release: typeof(Release),
	read revive: typeof(Revive),
}
debt = require("./death/debt")
places = require("./death/places")
release = require("./death/release")
revive = require("./death/revive")
```

## `core.death.places`

[Source](../src/core/death/places.luau)

```luau
export type Offset = { x: number, z: number }
export type Point = { x: number, y: number, z: number }
export type Place = { poiId: string, name: string, kind: string, wake: Offset? }
export type Post = { poiId: string, name: string, faction: string, wake: Offset? }
export type Beacon = { poiId: string, x: number, z: number, holder: string? }
export type Offer = { id: string, poiId: string, name: string, kind: "camp" | "post" }
export type Refusal = "no_camp_for_faction" | "post_unavailable" | "unknown_choice"
export type Config = {
	places: { [string]: { Place } },
	arrivals: { [string]: Place },
	posts: { [string]: { Post } },
	zones: { string },
}
export type Places = {
	read CAMP_CHOICE: "camp",
	read POST_CHOICE: "post",
	read zones: () -> { string },
	read forZone: (zoneId: string) -> { Place },
	read arrivalFor: (zoneId: string) -> Place?,
	read wakeOffsetFor: (zoneId: string, poiId: string) -> Offset?,
	read wakePointFor: (zoneId: string, poiId: string, anchor: Point) -> Point,
	read nameFor: (zoneId: string, poiId: string) -> string?,
	read postsFor: (zoneId: string) -> { Post },
	read postFor: (zoneId: string, faction: string) -> Post?,
	read pick: (zoneId: string, fellAt: Point?, positions: { [string]: Point }, arrivalAt: Point?) -> Place?,
	read nearestBeacon: (fellAt: Point?, beacons: { Beacon }) -> Beacon?,
	read offers: (
		zoneId: string,
		faction: string,
		campPoiId: string,
		fellAt: Point?,
		beacons: { Beacon },
		atKeep: boolean?
	) -> { Offer },
	read resolve: (offers: { Offer }, choice: string?) -> (Offer?, Refusal?),
}
function System.places(config: Config): Places
```

## `core.death.release`

[Source](../src/core/death/release.luau)

```luau
export type Point = { x: number, y: number, z: number }
export type Choice = "anchor" | "release" | "post" | "bind" | "revive"
export type DebtAction = "keep" | "restore" | "forgive"
export type Points = { anchor: Point, corpse: Point, release: Point?, post: Point?, bind: Point? }
export type Outcome = { target: Point, revive: boolean, clearsEcho: boolean, debt: DebtAction }
export type ResetState = {
	playerPresent: boolean,
	characterStatePresent: boolean,
	engineCharacterPresent: boolean,
	humanoidHealth: number?,
	actorHp: number?,
}
export type Config = { holdSec: number }
export type Release = {
	read HOLD_SEC: number,
	read delaySec: (authored: number) -> number,
	read canRecover: (hp: number?, saved: boolean, deadAt: number?, now: number, delaySec: number) -> boolean,
	read lethalForEngineDeath: (hp: number, plannedRefresh: boolean?) -> number?,
	read lethalForReset: (hp: number) -> number?,
	read acceptsReset: (state: ResetState) -> boolean,
	read nextPendingAt: (
		prevAlive: boolean?,
		alive: boolean,
		currentPendingAt: number?,
		now: number,
		actorDead: boolean?
	) -> number?,
	read zoneOrder: (tracked: { [string]: boolean }, homeZoneId: string) -> { string },
	read zoneHolding: (
		tracked: { [string]: boolean },
		homeZoneId: string,
		holds: (zoneId: string) -> boolean
	) -> string,
	read choose: (choice: Choice, points: Points) -> Outcome,
}
function System.release(config: Config): Release
```

## `core.death.revive`

[Source](../src/core/death/revive.luau)

```luau
export type Point = { x: number, y: number, z: number }
export type Ally = { partyId: unknown, alive: boolean, position: Point? }
export type Refusal = "self" | "not_defeated" | "no_window" | "reviver_down" | "not_allied" | "out_of_reach"
export type Window = { generation: number, untilAt: number }
export type Claim = {
	reviverIsTarget: boolean,
	reviverAlive: boolean,
	reviverPartyId: unknown,
	targetPartyId: unknown,
	reviverPosition: Point?,
	echo: Point,
	targetDefeated: boolean,
	windowOpen: boolean,
}
export type Config = { windowSec: number, nearbyRange: number, reach: number, healthFraction: number }
export type Revive = {
	read WINDOW_SEC: number,
	read NEARBY_RANGE: number,
	read REACH: number,
	read HEALTH_FRACTION: number,
	read sameParty: (a: unknown, b: unknown) -> boolean,
	read allyNearby: (partyId: unknown, echo: Point, allies: { Ally }) -> boolean,
	read refusal: (claim: Claim) -> Refusal?,
	read open: (generation: number, now: number) -> Window,
	read isOpen: (window: Window?, generation: number?, now: number) -> boolean,
	read remainingSec: (untilAt: unknown, now: number) -> number,
	read health: (maxHp: number) -> number,
}
function System.revive(config: Config): Revive
```

## `core.dialogue.choice`

[Source](../src/core/dialogue/choice.luau)

```luau
export type Sender<P> = {
	read send: (conversation: P, index: number) -> boolean,
	read refused: () -> (),
}
function Choice.once<P>(fire: (P, number) -> ()): Sender<P>
	send = function(conversation: P, index: number): boolean
	refused = function()
```

## `core.dialogue.conversation`

[Source](../src/core/dialogue/conversation.luau)

```luau
export type PageKind = "story" | "tasks"
export type Page = {
	body: string,
	kind: PageKind,
	objectives: { string }?,
}
export type RewardItem = { id: string, name: string, count: number, iconAssetId: number? }
export type Rewards = { xp: number?, gold: number?, items: { RewardItem } }
export type Conversation = {
	title: string,
	body: string,
	choices: { string },
	npcId: string,
	audioAssetId: number?,
	rewardText: string?,
	trainer: boolean?,
	service: string?,
	turnInChoiceIndex: number?,
	pages: { Page }?,
	rewards: Rewards?,
	rewardsGranted: boolean?,
}
export type Request =
	{ read kind: "choice", read npcId: string, read index: number }
	| { read kind: "refused", read npcId: unknown, read index: unknown }
export type Point = { x: number, y: number, z: number }
export type Config = {
	services: { string }?,
	maxPages: number?,
	maxRewardItems: number?,
	maxChoiceIndex: number?,
	maxNpcIdLength: number?,
}
export type Rules = {
	read admit: (raw: unknown) -> Conversation?,
	read choosable: (conversation: Conversation, index: unknown) -> boolean,
	read request: (npcId: unknown, index: unknown) -> Request,
}
function Conversation.rules(config: Config?): Rules
function Conversation.within(actor: Point?, speaker: Point?, radius: number): boolean
```

## `core.dialogue`

[Source](../src/core/dialogue/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.dialogue.ChoiceSender` = `core.dialogue.choice.Sender<P>`
- `core.dialogue.ConversationPageKind` = `core.dialogue.conversation.PageKind`
- `core.dialogue.ConversationPage` = `core.dialogue.conversation.Page`
- `core.dialogue.ConversationRewardItem` = `core.dialogue.conversation.RewardItem`
- `core.dialogue.ConversationRewards` = `core.dialogue.conversation.Rewards`
- `core.dialogue.ConversationConversation` = `core.dialogue.conversation.Conversation`
- `core.dialogue.ConversationRequest` = `core.dialogue.conversation.Request`
- `core.dialogue.ConversationPoint` = `core.dialogue.conversation.Point`
- `core.dialogue.ConversationConfig` = `core.dialogue.conversation.Config`
- `core.dialogue.ConversationRules` = `core.dialogue.conversation.Rules`
- `core.dialogue.SessionToken` = `core.dialogue.session.Token`
- `core.dialogue.SessionRefusal` = `core.dialogue.session.Refusal`
- `core.dialogue.SessionChoice` = `core.dialogue.session.Choice<O>`
- `core.dialogue.SessionSelection` = `core.dialogue.session.Selection<O>`
- `core.dialogue.SessionConfig` = `core.dialogue.session.Config<A, S, O>`
- `core.dialogue.SessionSessions` = `core.dialogue.session.Sessions<A, S, O>`

```luau
export type API = {
	read choice: typeof(Choice),
	read conversation: typeof(Conversation),
	read session: typeof(Session),
}
choice = require("./dialogue/choice")
conversation = require("./dialogue/conversation")
session = require("./dialogue/session")
```

## `core.dialogue.session`

[Source](../src/core/dialogue/session.luau)

```luau
export type Token = { read actor: unknown }
export type Refusal = "out_of_range" | "no_active_dialogue" | "invalid_choice_index" | "npc_mismatch"
export type Choice<O> = {
	read conversation: Conversation,
	read index: number,
	read offer: O?,
	read token: Token,
}
export type Selection<O> = { read ok: true, read choice: Choice<O> } | { read ok: false, read reason: Refusal }
export type Config<A, S, O> = {
	admit: (raw: unknown) -> Conversation?,
	reach: (actor: A, speaker: S) -> boolean,
	prepare: ((actor: A, conversation: Conversation) -> (Conversation, { [number]: O }?))?,
	changed: ((actor: A, conversation: Conversation?) -> ())?,
}
export type Sessions<A, S, O> = {
	read open: (actor: A, raw: unknown, speaker: S?) -> Conversation?,
	read refresh: (actor: A, raw: unknown) -> (boolean, Refusal?),
	read close: (actor: A) -> (),
	read current: (actor: A) -> Conversation?,
	read speaker: (actor: A) -> S?,
	read token: (actor: A) -> Token?,
	read offer: (actor: A, index: number) -> O?,
	read reachable: (actor: A) -> boolean,
	read matches: (actor: A, npcId: string) -> (boolean, Refusal?),
	read select: (actor: A, index: unknown) -> Selection<O>,
	read sweep: () -> { A },
	read active: () -> { [A]: Conversation },
}
function Session.new<A, S, O>(config: Config<A, S, O>): Sessions<A, S, O>
	open = function open(actor: A, raw: unknown, speaker: S?): Conversation?
	refresh = function refresh(actor: A, raw: unknown): (boolean, Refusal?)
	close = function close(actor: A)
	current = function current(actor: A): Conversation?
	speaker = function speaker(actor: A): S?
	token = function token(actor: A): Token?
	offer = function offer(actor: A, index: number): O?
	reachable = function reachable(actor: A): boolean
	matches = function matches(actor: A, npcId: string): (boolean, Refusal?)
	select = function select(actor: A, index: unknown): Selection<O>
	sweep = function sweep(): { A }
	active = function active(): { [A]: Conversation }
```

## `core.effects`

[Source](../src/core/effects/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.effects.TimedEntry` = `core.effects.timed.Entry`
- `core.effects.TimedApplication` = `core.effects.timed.Application`
- `core.effects.TimedRefresh` = `core.effects.timed.Refresh`

```luau
export type API = {
	read timed: typeof(Timed),
}
timed = require("./effects/timed")
```

## `core.effects.timed`

[Source](../src/core/effects/timed.luau)

```luau
export type Entry = {
	remainingSec: number,
	totalSec: number,
	stacks: number?,
	tickInSec: number?,
}
export type Application = {
	durationSec: number,
	stacks: number?,
	stackLimit: number?,
	tickInSec: number?,
}
export type Refresh = "reset" | "extend" | "keep"
function Timed.advance(effect: Entry, dt: number): Entry
function Timed.advanceTicks(effect: Entry, dt: number, intervalSec: number, epsilon: number?): (Entry, number)
function Timed.advanceTimes(remainingSec: number, tickInSec: number?, dt: number): (number, number?)
function Timed.application(prior: Entry?, application: Application): Entry
function Timed.count<A, B>(buffs: { [string]: A }, debuffs: { [string]: B }): number
function Timed.dispelFirst<T>(effects: { T }, matches: (T) -> boolean, copy: (T) -> T): ({ T }, T?)
function Timed.expired(effect: Entry, epsilon: number): boolean
function Timed.refresh(effect: Entry, duration: number, mode: Refresh): Entry
function Timed.remainingFraction(endsAt: number, totalSec: number, now: number): number
function Timed.remainingSec(endsAt: number, now: number): number
```

## `core.events.catalog`

[Source](../src/core/events/catalog.luau)

```luau
export type Flag = string | boolean | number
export type Rollout = { mode: string, percent: number?, salt: string? }
export type Schedule = { startUnix: number, endUnix: number }
export type Event = {
	id: string,
	title: string,
	realm: string,
	priority: number?,
	schedule: Schedule,
	rollout: Rollout?,
	rewards: { [string]: number }?,
	contentScale: { [string]: { string } },
	flags: { [string]: Flag }?,
}
export type Catalog = { schemaVersion: number, events: { Event } }
export type Config = { schemaVersion: number, contentKeys: { string } }
function System.catalog(config: Config)
	projectEvent = function projectEvent(value: unknown): (Event?, string?)
	validateCatalog = function validateCatalog(value: unknown): (boolean, { string })
	SCHEMA_VERSION = config.schemaVersion
function finite(value: unknown): number?
```

## `core.events`

[Source](../src/core/events/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.events.CatalogFlag` = `core.events.catalog.Flag`
- `core.events.CatalogRollout` = `core.events.catalog.Rollout`
- `core.events.CatalogSchedule` = `core.events.catalog.Schedule`
- `core.events.CatalogEvent` = `core.events.catalog.Event`
- `core.events.CatalogCatalog` = `core.events.catalog.Catalog`
- `core.events.CatalogConfig` = `core.events.catalog.Config`
- `core.events.ScheduleEvent` = `core.events.schedule.Event`
- `core.events.ScheduleCatalog` = `core.events.schedule.Catalog`
- `core.events.ScheduleContext` = `core.events.schedule.Context`
- `core.events.ScheduleEffect` = `core.events.schedule.Effect`
- `core.events.ScheduleResolution` = `core.events.schedule.Resolution`
- `core.events.ScheduleConfig` = `core.events.schedule.Config`
- `core.events.WatchPhase` = `core.events.watch.Phase`
- `core.events.WatchWorkPoint` = `core.events.watch.WorkPoint`
- `core.events.WatchEvent` = `core.events.watch.Event`
- `core.events.WatchState` = `core.events.watch.State`
- `core.events.WatchResult` = `core.events.watch.Result`
- `core.events.WatchConfig` = `core.events.watch.Config`

```luau
export type API = {
	read catalog: typeof(Catalog),
	read schedule: typeof(Schedule),
	read watch: typeof(Watch),
}
catalog = require("./events/catalog")
schedule = require("./events/schedule")
watch = require("./events/watch")
```

## `core.events.schedule`

[Source](../src/core/events/schedule.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.events.schedule.Event` = `core.events.catalog.Event`
- `core.events.schedule.Catalog` = `core.events.catalog.Catalog`

```luau
export type Context = {
	nowUnix: number,
	shardId: string?,
	playerId: number?,
	liveConfig: { flags: { [string]: Catalog.Flag }, killSwitches: { [string]: boolean } }?,
}
export type Effect = {
	rewards: { [string]: number },
	flags: { [string]: Catalog.Flag },
	contentScale: { [string]: { string } },
}
export type Resolution = { events: { Event }, effect: Effect }
export type Config = {
	catalog: Catalog,
	schemaVersion: number,
	maxRewardMultiplier: number,
	multiplierKeys: { string },
	bonusKeys: { string },
	contentKeys: { string },
	killSwitch: string,
	enabledFlag: string,
}
function System.schedule(config: Config)
	resolve = function resolve(supplied: Catalog?, context: Context): Resolution
	validateCatalog = function validateCatalog(value: Catalog?): (boolean, { string })
	stableBucket = function stableBucket(key: string): number
	MAX_REWARD_MULTIPLIER = config.maxRewardMultiplier
	SCHEMA_VERSION = config.schemaVersion
```

## `core.events.watch`

[Source](../src/core/events/watch.luau)

```luau
export type Phase = "dormant" | "active" | "succeeded" | "failed" | "recovery"
export type WorkPoint = { id: string, actionText: string, position: { x: number, y: number, z: number } }
export type Event = {
	workPoints: { WorkPoint },
	protectionPlacementIds: { string },
	id: string,
	realmId: string,
	zoneKey: string,
	surfacePoiId: string,
	surfaceName: string,
	questId: string,
	mobId: string,
	arrivalText: string,
	activeText: string,
	successText: string,
	failureText: string,
	rewardId: string,
	durationSec: number,
	recoverySec: number,
	maxParticipants: number,
}
export type State = {
	workDone: { [string]: boolean },
	protectionCount: number,
	lastClockSec: number,
	cycle: number,
	phase: Phase,
	startedAtSec: number?,
	endsAtSec: number?,
	recoversAtSec: number?,
	target: number,
	progress: number,
	participantCount: number,
	participants: { [string]: boolean },
	contributions: { [string]: number },
	contributionEvents: { [string]: string },
	claims: { [string]: string },
}
export type Result = {
	state: State,
	ok: boolean,
	reason: string?,
	replayed: boolean,
	rewardId: string?,
	rewardTicket: string?,
}
export type Config = {
	realms: { [string]: boolean },
	workPointCount: number,
	minProtectionPlacements: number,
	protectionTarget: number,
	ticketPrefix: string,
	ordinaryTiers: { [string]: boolean },
}
function System.watch(config: Config)
	projectEvent = function PublicWatchCore.projectEvent(value: unknown): Event?
	protectionBindingsValid = function PublicWatchCore.protectionBindingsValid(event: Event, placements: unknown, mobs: unknown): boolean
	emptyState = function PublicWatchCore.emptyState(): State
	sync = function PublicWatchCore.sync(state: State, event: Event, nowSec: number): Result
	join = function PublicWatchCore.join(
			state: State,
			event: Event,
			actorId: string,
			actorRealmId: string,
			nowSec: number
		): Result
	work = function PublicWatchCore.work(
			state: State,
			event: Event,
			actorId: string,
			realmId: string,
			pointId: string,
			nowSec: number
		): Result
	protect = function PublicWatchCore.protect(
			state: State,
			event: Event,
			eventId: string,
			actorIds: { string },
			nowSec: number
		): Result
	leave = function PublicWatchCore.leave(state: State, event: Event, actorId: string, nowSec: number): Result
	claim = function PublicWatchCore.claim(
			state: State,
			event: Event,
			actorId: string,
			actorRealmId: string,
			nowSec: number
		): Result
```

## `core.identity.account-lease`

[Source](../src/core/identity/account-lease.luau)

```luau
export type Lease = {
	schemaVersion: number,
	userId: number,
	revision: number,
	fence: number,
	sessionId: string | false,
	acquisitionId: string | false,
	expiresAtUnix: number,
}
MAX_FENCE = 1000000000
MAX_ID_BYTES = 128
MAX_REVISION = 1000000000
MAX_SAFE_INTEGER = 9007199254740991
SCHEMA_VERSION = 1
function Record.acquire(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	nowValue: unknown,
	ttlValue: unknown
): (Lease?, string)
function Record.cleared(outcome: unknown, userId: number, revision: number, fence: number): (boolean, string?)
function Record.copy(raw: unknown): Lease?
function Record.empty(userId: unknown): Lease?
	schemaVersion = Record.SCHEMA_VERSION
	userId = userId
	revision = 0
	fence = 0
	sessionId = false
	acquisitionId = false
	expiresAtUnix = 0
function Record.equal(leftRaw: unknown, rightRaw: unknown): boolean
function Record.held(outcome: unknown, userId: number, operationId: string, now: number): (Lease?, string?)
function Record.release(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	expectedRevisionValue: unknown,
	expectedFenceValue: unknown
): (Lease?, string)
function Record.renew(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	expectedRevisionValue: unknown,
	expectedFenceValue: unknown,
	nowValue: unknown,
	ttlValue: unknown
): (Lease?, string)
function Record.validate(raw: unknown): Lease?
```

## `core.identity.account`

[Source](../src/core/identity/account.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.identity.account.DeletionState` = `core.identity.deletion.State`

```luau
export type Base = {
	schemaVersion: number,
	userId: number,
	revision: number,
	roster: RosterState,
	profiles: { Seed },
	pendingProfile: Seed | false,
	activeCreation: CreationState | false,
	activeDeletion: DeletionState | false,
	receipts: { Receipt },
}
export type CreationReceipt = {
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	receipt: Receipt,
}
export type Account<E> = Base & E
export type Extension<E> = {
	read fields: { read [string]: boolean },
	read project: (Base, unknown, DeletionState?) -> Account<E>?,
}
function create<E>(policy: Policy.Policy, extension: Extension<E>)
	transition = function Aggregate.transition(raw: unknown, nextRaw: unknown): (State?, string?)
	transitionDeletion = function Aggregate.transitionDeletion(raw: unknown, nextRaw: unknown): (State?, string?)
	clearDeletionTerminal = function Aggregate.clearDeletionTerminal(raw: unknown): (State?, string?)
	validate = function Aggregate.validate(candidate: unknown): State?
	validateStored = function Aggregate.validateStored(candidate: unknown): State?
	copy = function Aggregate.copy(raw: unknown): State?
	clearTerminal = function Aggregate.clearTerminal(raw: unknown): (State?, string?)
	removeCharacter = function Aggregate.removeCharacter(raw: unknown, characterId: unknown): (State?, string?)
	markCharacterLevel = function Aggregate.markCharacterLevel(raw: unknown, characterId: unknown, level: unknown): (State?, string?)
	markCharacterDeparted = function Aggregate.markCharacterDeparted(
			raw: unknown,
			characterId: unknown,
			destinationId: unknown
		): (State?, string?)
	markCharacterPlayed = function Aggregate.markCharacterPlayed(raw: unknown, characterId: unknown, playedAtUnix: unknown): (State?, string?)
	characterCard = function Aggregate.characterCard(raw: unknown, characterId: unknown): RosterCharacter?
	receiptFor = function Aggregate.receiptFor(raw: unknown, candidate: unknown): CreationReceipt?
	equal = function Aggregate.equal(leftRaw: unknown, rightRaw: unknown): boolean
	equalStored = function Aggregate.equalStored(leftRaw: unknown, rightRaw: unknown): boolean
	empty = function Aggregate.empty(userId: unknown): State?
```

## `core.identity.character-lease-store`

[Source](../src/core/identity/character-lease-store.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.identity.character-lease-store.StoreOutcome` = `kernel.result.Result<Atomic.Readback>`
- `core.identity.character-lease-store.Store` = `kernel.store.Port`

```luau
export type Accepted = { ok: true, value: Lease, reason: string?, takeoverPrior: Lease? }
export type Refused = { ok: false, value: nil, reason: string, takeoverPrior: Lease? }
export type Outcome = Accepted | Refused
export type Config = {
	read record: CharacterLease.API,
	read identityLimit: number,
	read zoneIdLimit: number,
}
export type API = {
	read acquire: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		now: number,
		ttl: number,
		sessionLive: ((string) -> boolean)?,
		lapsedLive: ((string) -> boolean)?,
		zoneId: string?
	) -> Outcome,
	read renew: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number,
		now: number,
		ttl: number
	) -> Outcome,
	read release: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number
	) -> Outcome,
	read retire: (store: Store, keyForCharacter: (string) -> string, rawWitness: unknown) -> Outcome,
	read restore: (store: Store, keyForCharacter: (string) -> string, rawWitness: unknown) -> Outcome,
	read arrive: (store: Store, keyForCharacter: (string) -> string, rawClaim: unknown) -> Outcome,
}
function create(config: Config): API
```

## `core.identity.character-lease`

[Source](../src/core/identity/character-lease.luau)

```luau
export type Record = CharacterLeaseRecord
export type Retirement = {
	operationId: string,
	fingerprint: string,
	fence: number,
	retiredAtUnix: number,
}
export type Arrival = {
	sessionId: string,
	acquisitionId: string,
	fence: number,
	arrivedAtUnix: number,
}
export type CharacterLeaseRecord = {
	schemaVersion: number,
	revision: number,
	characterId: string,
	zoneId: string?,
	sessionId: string?,
	acquisitionId: string?,
	expiresAt: number,
	retirement: Retirement | false,
	arrival: Arrival | false,
}
export type Witness = {
	characterId: string,
	operationId: string,
	fingerprint: string,
	fence: number,
	atUnix: number,
}
export type Claim = {
	characterId: string,
	sessionId: string,
	acquisitionId: string,
	revision: number,
	fence: number,
	atUnix: number,
}
export type Config = {
	read schemaVersion: number,
	read maxRevision: number,
	read maxTime: number,
	read maxFence: number,
	read characterIdLimit: number,
	read zoneIdLimit: number,
	read sessionIdLimit: number,
	read acquisitionIdLimit: number,
	read operationIdLimit: number,
	read fingerprintLimit: number,
	read migrate: (unknown) -> unknown,
}
export type API = {
	read SCHEMA_VERSION: number,
	read MAX_REVISION: number,
	read MAX_TIME: number,
	read MAX_FENCE: number,
	read retirementOf: (record: CharacterLeaseRecord) -> Retirement?,
	read arrivalOf: (record: CharacterLeaseRecord) -> Arrival?,
	read copy: (stored: unknown) -> (CharacterLeaseRecord?, string?),
	read create: (characterId: string) -> (CharacterLeaseRecord?, string?),
	read equal: (left: unknown, right: unknown) -> boolean,
	read witness: (raw: unknown) -> (Witness?, string?),
	read claim: (raw: unknown) -> (Claim?, string?),
	read retire: (raw: unknown, rawWitness: unknown) -> (CharacterLeaseRecord?, string),
	read restore: (raw: unknown, rawWitness: unknown) -> (CharacterLeaseRecord?, string),
	read arrive: (raw: unknown, rawClaim: unknown) -> (CharacterLeaseRecord?, string),
	read retired: (raw: unknown) -> boolean,
}
function create(config: Config): API
```

## `core.identity.creation-record`

[Source](../src/core/identity/creation-record.luau)

```luau
export type Seed = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	preparedRevision: number,
	fence: number,
	leaseRevision: number,
}
export type Receipt = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	committedRevision: number,
	fence: number,
	leaseRevision: number,
}
function create(policy: Policy.Policy)
	validate = function Record.validate(candidate: unknown): Seed?
	validateStored = function Record.validateStored(candidate: unknown): Seed?
	copy = function Record.copy(raw: unknown): Seed?
	fromTransaction = function Record.fromTransaction(raw: unknown): Seed?
	validateReceipt = function Record.validateReceipt(candidate: unknown): Receipt?
	copyReceipt = function Record.copyReceipt(raw: unknown): Receipt?
	receiptFromTransaction = function Record.receiptFromTransaction(raw: unknown): Receipt?
	receiptMatchesSeed = function Record.receiptMatchesSeed(receiptRaw: unknown, seedRaw: unknown, stored: boolean?): boolean
	matchesTransaction = function Record.matchesTransaction(seedRaw: unknown, candidate: unknown, stored: boolean?): boolean
	seedMatchesReceipt = function Record.seedMatchesReceipt(seedRaw: unknown, receiptRaw: unknown): boolean
```

## `core.identity.creation`

[Source](../src/core/identity/creation.luau)

```luau
export type Completion = {
	[string]: unknown,
	expectedRevision: number,
	expectedFence: number,
	fence: number?,
	leaseRevision: number?,
}
export type Receipt = {
	[string]: unknown,
	operationId: string,
	fingerprint: string,
	characterId: string,
	revision: number,
	fence: number,
	leaseRevision: number?,
}
export type Phase =
	"prepared"
	| "name_owned"
	| "profile_prepared"
	| "committed"
	| "lease_released"
	| "rolling_back"
	| "aborted"
export type State = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	phase: Phase,
	revision: number,
	fence: number,
	leaseRevision: number,
	initialFence: number,
	initialLeaseRevision: number,
	rollbackNeedsNameRelease: boolean,
}
export type Prepared = {
	userId: number,
	operationId: string,
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	fence: number,
	leaseRevision: number,
}
export type Rejected = { ok: false, state: State?, reason: string }
export type Accepted = { ok: true, state: State, replayed: boolean, reason: nil }
export type Result = Rejected | Accepted
export type Plan = {
	expectedRevision: number,
	expectedFence: number,
	kind: string,
	claim: NameClaim?,
	character: RosterCharacter?,
}
function create(policy: Policy.Policy)
	prepare = function prepare(existing: unknown, request: unknown): Result
	plan = function plan(raw: unknown): Plan?
	observeName = function observeName(raw: unknown, candidate: unknown): Result
	observeProfile = function observeProfile(raw: unknown, candidate: unknown): Result
	observeRoster = function observeRoster(raw: unknown, candidate: unknown): Result
	requestRollback = function requestRollback(raw: unknown, candidate: unknown): Result
	observeRollback = function observeRollback(raw: unknown, candidate: unknown): Result
	observeLeaseRelease = function observeLeaseRelease(raw: unknown, candidate: unknown): Result
	takeover = function takeover(raw: unknown, candidate: unknown): Result
	validate = function(candidate: unknown): State?
	validateStored = function(candidate: unknown): State?
	fingerprint = function fingerprint(candidate: unknown): string?
	copy = function copy(state: State): State
	SCHEMA_VERSION = SCHEMA_VERSION
	MAX_REVISION = MAX_REVISION
	MAX_FENCE = MAX_FENCE
	MAX_SAFE_INTEGER = MAX_SAFE_INTEGER
```

## `core.identity.deletion`

[Source](../src/core/identity/deletion.luau)

```luau
export type Phase = "prepared" | "roster_removed" | "name_released" | "lease_released" | "rolling_back" | "aborted"
export type State = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	displayName: string,
	requestedAtUnix: number,
	phase: Phase,
	revision: number,
	fence: number,
	leaseRevision: number,
	initialFence: number,
	initialLeaseRevision: number,
}
export type Prepared = {
	userId: number,
	operationId: string,
	characterId: string,
	displayName: string,
	requestedAtUnix: number,
	fence: number,
	leaseRevision: number,
}
export type Rejected = { ok: false, state: State?, reason: string }
export type Accepted = { ok: true, state: State, replayed: boolean, reason: nil }
export type Result = Rejected | Accepted
export type Plan = {
	expectedRevision: number,
	expectedFence: number,
	kind: string,
	characterId: string?,
	release: { displayName: string, userId: number, characterId: string }?,
}
function create(policy: Policy.Policy)
	prepare = function prepare(existing: unknown, request: unknown): Result
	plan = function plan(raw: unknown): Plan?
	observeRoster = function observeRoster(raw: unknown, candidate: unknown): Result
	observeNameRelease = function observeNameRelease(raw: unknown, candidate: unknown): Result
	observeLeaseRelease = function observeLeaseRelease(raw: unknown, candidate: unknown): Result
	requestRollback = function requestRollback(raw: unknown, candidate: unknown): Result
	observeRollback = function observeRollback(raw: unknown, candidate: unknown): Result
	takeover = function takeover(raw: unknown, candidate: unknown): Result
	validate = function validate(candidate: unknown): State?
	fingerprint = function fingerprint(candidate: unknown): string?
	copy = function copy(state: State): State
	SCHEMA_VERSION = SCHEMA_VERSION
	MAX_REVISION = MAX_REVISION
	MAX_FENCE = MAX_FENCE
	MAX_SAFE_INTEGER = MAX_SAFE_INTEGER
```

## `core.identity`

[Source](../src/core/identity/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.identity.AccountLeaseLease` = `core.identity.account-lease.Lease`
- `core.identity.AccountDeletionState` = `core.identity.account.DeletionState`
- `core.identity.AccountBase` = `core.identity.account.Base`
- `core.identity.AccountCreationReceipt` = `core.identity.account.CreationReceipt`
- `core.identity.AccountAccount` = `core.identity.account.Account<E>`
- `core.identity.AccountExtension` = `core.identity.account.Extension<E>`
- `core.identity.CharacterLeaseStoreStoreOutcome` = `core.identity.character-lease-store.StoreOutcome`
- `core.identity.CharacterLeaseStoreStore` = `core.identity.character-lease-store.Store`
- `core.identity.CharacterLeaseStoreAccepted` = `core.identity.character-lease-store.Accepted`
- `core.identity.CharacterLeaseStoreRefused` = `core.identity.character-lease-store.Refused`
- `core.identity.CharacterLeaseStoreOutcome` = `core.identity.character-lease-store.Outcome`
- `core.identity.CharacterLeaseStoreConfig` = `core.identity.character-lease-store.Config`
- `core.identity.CharacterLeaseStoreAPI` = `core.identity.character-lease-store.API`
- `core.identity.CharacterLeaseRecord` = `core.identity.character-lease.Record`
- `core.identity.CharacterLeaseRetirement` = `core.identity.character-lease.Retirement`
- `core.identity.CharacterLeaseArrival` = `core.identity.character-lease.Arrival`
- `core.identity.CharacterLeaseCharacterLeaseRecord` = `core.identity.character-lease.CharacterLeaseRecord`
- `core.identity.CharacterLeaseWitness` = `core.identity.character-lease.Witness`
- `core.identity.CharacterLeaseClaim` = `core.identity.character-lease.Claim`
- `core.identity.CharacterLeaseConfig` = `core.identity.character-lease.Config`
- `core.identity.CharacterLeaseAPI` = `core.identity.character-lease.API`
- `core.identity.CreationRecordSeed` = `core.identity.creation-record.Seed`
- `core.identity.CreationRecordReceipt` = `core.identity.creation-record.Receipt`
- `core.identity.CreationCompletion` = `core.identity.creation.Completion`
- `core.identity.CreationReceipt` = `core.identity.creation.Receipt`
- `core.identity.CreationPhase` = `core.identity.creation.Phase`
- `core.identity.CreationState` = `core.identity.creation.State`
- `core.identity.CreationPrepared` = `core.identity.creation.Prepared`
- `core.identity.CreationRejected` = `core.identity.creation.Rejected`
- `core.identity.CreationAccepted` = `core.identity.creation.Accepted`
- `core.identity.CreationResult` = `core.identity.creation.Result`
- `core.identity.CreationPlan` = `core.identity.creation.Plan`
- `core.identity.DeletionPhase` = `core.identity.deletion.Phase`
- `core.identity.DeletionState` = `core.identity.deletion.State`
- `core.identity.DeletionPrepared` = `core.identity.deletion.Prepared`
- `core.identity.DeletionRejected` = `core.identity.deletion.Rejected`
- `core.identity.DeletionAccepted` = `core.identity.deletion.Accepted`
- `core.identity.DeletionResult` = `core.identity.deletion.Result`
- `core.identity.DeletionPlan` = `core.identity.deletion.Plan`
- `core.identity.NameClaimsClaim` = `core.identity.name-claims.Claim`
- `core.identity.NameClaimsClaimStatus` = `core.identity.name-claims.ClaimStatus`
- `core.identity.NameClaimsReleaseStatus` = `core.identity.name-claims.ReleaseStatus`
- `core.identity.NameClaimsAvailability` = `core.identity.name-claims.Availability`
- `core.identity.NameRecordRecord` = `core.identity.name-record.Record`
- `core.identity.NameRecordClaim` = `core.identity.name-record.Claim`
- `core.identity.PolicyPolicy` = `core.identity.policy.Policy`
- `core.identity.RetirementDeletion` = `core.identity.retirement.Deletion`
- `core.identity.RetirementRetirement` = `core.identity.retirement.Retirement`
- `core.identity.RetirementView` = `core.identity.retirement.View`
- `core.identity.RetirementDecision` = `core.identity.retirement.Decision`
- `core.identity.RetirementConfig` = `core.identity.retirement.Config`
- `core.identity.RetirementAPI` = `core.identity.retirement.API`
- `core.identity.RosterCharacterIdentity` = `core.identity.roster.CharacterIdentity`
- `core.identity.RosterRoster` = `core.identity.roster.Roster`
- `core.identity.RosterSelectionCharacterIdentity` = `core.identity.roster-selection.CharacterIdentity`
- `core.identity.RosterSelectionProjection` = `core.identity.roster-selection.Projection`
- `core.identity.RosterSelectionIntent` = `core.identity.roster-selection.Intent`
- `core.identity.RosterSelectionOpening` = `core.identity.roster-selection.Opening`
- `core.identity.RosterSelectionStarterProfile` = `core.identity.roster-selection.StarterProfile`
- `core.identity.RosterSelectionSelected` = `core.identity.roster-selection.Selected`
- `core.identity.RosterSelectionReady` = `core.identity.roster-selection.Ready`
- `core.identity.RosterSelectionChosen` = `core.identity.roster-selection.Chosen`
- `core.identity.RosterSelectionRefused` = `core.identity.roster-selection.Refused`
- `core.identity.RosterSelectionState` = `core.identity.roster-selection.State`
- `core.identity.RosterSelectionAccountKernel` = `core.identity.roster-selection.AccountKernel<E>`
- `core.identity.RosterSelectionKernel` = `core.identity.roster-selection.Kernel`
- `core.identity.RosterSelectionAPI` = `core.identity.roster-selection.API`
- `core.identity.RoutingDestinationProjection` = `core.identity.routing.DestinationProjection`
- `core.identity.RoutingPlaceBinding` = `core.identity.routing.PlaceBinding`
- `core.identity.RoutingBinding` = `core.identity.routing.Binding`
- `core.identity.RoutingBudget` = `core.identity.routing.Budget`
- `core.identity.RoutingRefusalRow` = `core.identity.routing.RefusalRow`
- `core.identity.RoutingHandoff` = `core.identity.routing.Handoff`
- `core.identity.RoutingPolicy` = `core.identity.routing.Policy`
- `core.identity.RoutingSession` = `core.identity.routing.Session`
- `core.identity.RoutingCharacter` = `core.identity.routing.Character`
- `core.identity.RoutingRequest` = `core.identity.routing.Request`
- `core.identity.RoutingRoute` = `core.identity.routing.Route`
- `core.identity.RoutingRefusal` = `core.identity.routing.Refusal`
- `core.identity.RoutingDecision` = `core.identity.routing.Decision`
- `core.identity.RoutingArrival` = `core.identity.routing.Arrival`
- `core.identity.RoutingConfig` = `core.identity.routing.Config`
- `core.identity.RoutingAPI` = `core.identity.routing.API`

```luau
export type API = {
	read account_lease: typeof(AccountLease),
	read account: typeof(Account),
	read character_lease_store: typeof(CharacterLeaseStore),
	read character_lease: typeof(CharacterLease),
	read creation_record: typeof(CreationRecord),
	read creation: typeof(Creation),
	read deletion: typeof(Deletion),
	read name_claims: typeof(NameClaims),
	read name_record: typeof(NameRecord),
	read policy: typeof(Policy),
	read retirement: typeof(Retirement),
	read roster: typeof(Roster),
	read roster_selection: typeof(RosterSelection),
	read routing: typeof(Routing),
}
account = require("./identity/account")
account_lease = require("./identity/account-lease")
character_lease = require("./identity/character-lease")
character_lease_store = require("./identity/character-lease-store")
creation = require("./identity/creation")
creation_record = require("./identity/creation-record")
deletion = require("./identity/deletion")
name_claims = require("./identity/name-claims")
name_record = require("./identity/name-record")
policy = require("./identity/policy")
retirement = require("./identity/retirement")
roster = require("./identity/roster")
roster_selection = require("./identity/roster-selection")
routing = require("./identity/routing")
```

## `core.identity.name-claims`

[Source](../src/core/identity/name-claims.luau)

```luau
export type Claim = {
	displayName: string,
	userId: number,
	characterId: string,
	claimedAtUnix: number,
	schemaVersion: number,
}
export type ClaimStatus = "claimed" | "owned" | "taken"
export type ReleaseStatus = "released" | "absent" | "mismatch"
export type Availability = "available" | "owned" | "taken"
function create(policy: Policy.Policy)
	validate = function validate(candidate: unknown): Claim
	claim = function claim(current: unknown, requested: unknown): (Claim, ClaimStatus)
	release = function release(current: unknown, userId: unknown, characterId: unknown): (Claim?, ReleaseStatus)
	availability = function availability(current: unknown, userId: unknown, characterId: unknown): Availability
	SCHEMA_VERSION = SCHEMA_VERSION
```

## `core.identity.name-record`

[Source](../src/core/identity/name-record.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.identity.name-record.Claim` = `core.identity.name-claims.Claim`

```luau
export type Record = NameRecord
function create(policy: Policy.Policy)
	validate = function Record.validate(raw: unknown): NameRecord?
	copy = function Record.copy(raw: unknown): NameRecord?
	empty = function Record.empty(displayNameRaw: unknown): NameRecord?
	equal = function Record.equal(leftRaw: unknown, rightRaw: unknown): boolean
	claim = function Record.claim(currentRaw: unknown, requestedRaw: unknown): (NameRecord?, string)
	release = function Record.release(
			currentRaw: unknown,
			displayNameRaw: unknown,
			userId: unknown,
			characterId: unknown
		): (NameRecord?, string)
	availability = function Record.availability(
			currentRaw: unknown,
			displayNameRaw: unknown,
			userId: unknown,
			characterId: unknown
		): string
```

## `core.identity.policy`

[Source](../src/core/identity/policy.luau)

```luau
export type Policy = {
	read validateName: (unknown) -> (boolean, string?, string?),
	read registryKey: (unknown) -> (string?, string?),
	read validRegistryKey: (unknown) -> boolean,
	read validDestination: (unknown) -> boolean,
	read profilePartitionKey: (unknown, unknown) -> string,
	read realms: { [string]: boolean },
	read peoples: { [string]: boolean },
	read accountLimit: number,
	read realmLimit: number,
	read minLevel: number,
	read maxLevel: number,
}
```

## `core.identity.retirement`

[Source](../src/core/identity/retirement.luau)

```luau
export type Deletion = { characterId: string, phase: string, fence: number }
export type Retirement = { operationId: string, fingerprint: string, fence: number }
export type View = {
	characterId: string,
	rosterHolds: boolean,
	deletion: Deletion | false,
	retirement: Retirement | false,
}
export type Decision = { action: string, reason: string }
export type Config = {
	read maxFence: number,
	read characterIdLimit: number,
	read operationIdLimit: number,
	read fingerprintLimit: number,
	read phaseLimit: number,
	read retiringPhases: { [string]: boolean },
	read restoringPhases: { [string]: boolean },
}
export type API = {
	read MAX_FENCE: number,
	read view: (raw: unknown) -> (View?, string?),
	read decide: (raw: unknown) -> Decision,
}
function create(config: Config): API
```

## `core.identity.roster-selection`

[Source](../src/core/identity/roster-selection.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.identity.roster-selection.CharacterIdentity` = `core.identity.roster.CharacterIdentity`

```luau
export type Projection = {
	schemaVersion: number,
	userId: number,
	accountRevision: number,
	realms: { [string]: { CharacterIdentity } },
}
export type Intent = { kind: "select_character", accountRevision: number, characterId: string }
export type Opening = { kind: "create", characterId: false } | { kind: "character", characterId: string }
export type StarterProfile = { characterId: string, realmId: string, level: number }
export type Selected = { read userId: number, read accountRevision: number, read characterId: string }
export type Ready = { phase: "ready", projection: Projection }
export type Chosen = { read phase: "selected", read selection: Selected }
export type Refused = { phase: "refused", reason: string }
export type State = { phase: "unloaded" } | Ready | Chosen | Refused
export type AccountKernel<E> = { read validate: (unknown) -> Account.Account<E>? }
export type Kernel = {
	read initial: () -> State,
	read load: (unknown, unknown, unknown) -> State,
	read select: (unknown, unknown, unknown, unknown) -> State,
	read revalidateSelected: (unknown, unknown, unknown, unknown) -> StarterProfile?,
	read opening: (unknown) -> Opening?,
	read owned: (unknown, unknown, unknown) -> boolean,
	read SCHEMA_VERSION: number,
	read REALMS: { string },
}
export type API = { read create: typeof(create) }
function create<E>(policy: Policy.Policy, accounts: AccountKernel<E>): Kernel
```

## `core.identity.roster`

[Source](../src/core/identity/roster.luau)

```luau
export type CharacterIdentity = {
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	lastPlayedAtUnix: number,
	level: number,
	lastDestinationId: string | false,
}
export type Roster = {
	schemaVersion: number,
	userId: number,
	characters: { CharacterIdentity },
}
function create(policy: Policy.Policy)
	validate = function(candidate: unknown): Roster
	validateStored = function(candidate: unknown): Roster
	add = function add(roster: unknown, character: unknown): Roster
	remove = function(roster: unknown, characterId: unknown): (Roster, CharacterIdentity)
	removeStored = function(roster: unknown, characterId: unknown): (Roster, CharacterIdentity)
	markPlayed = function markPlayed(roster: unknown, characterId: unknown, playedAtUnix: unknown): Roster
	markLevel = function markLevel(roster: unknown, characterId: unknown, level: unknown): Roster
	markDeparted = function markDeparted(roster: unknown, characterId: unknown, destinationId: unknown): Roster
	realmCards = function realmCards(roster: unknown, realmId: unknown): { CharacterIdentity }
	profilePartitionKey = profilePartitionKey
	SCHEMA_VERSION = SCHEMA_VERSION
	ACCOUNT_LIMIT = ACCOUNT_LIMIT
	REALM_LIMIT = REALM_LIMIT
	MIN_LEVEL = MIN_LEVEL
	MAX_LEVEL = MAX_LEVEL
	NEVER_DEPARTED = NEVER_DEPARTED
	REALMS = REALMS
```

## `core.identity.routing`

[Source](../src/core/identity/routing.luau)

```luau
export type DestinationProjection = {
	read id: string,
	read zoneId: string,
	read realm: string,
	read isStarter: boolean,
	read requiresUnlock: boolean,
	read unlockId: string,
	read minLevel: number,
}
export type PlaceBinding = {
	read destinationId: string,
	read placeId: number,
}
export type Binding = {
	read channel: string,
	read universeId: number,
	read sourcePlaceId: number,
	read places: { PlaceBinding },
}
export type Budget = {
	read targetSeconds: number,
	read maxAttemptsPerSession: number,
}
export type RefusalRow = {
	read id: string,
	read recoverable: boolean,
	read retryable: boolean,
	read holdsAtDoor: boolean,
	read line: string,
}
export type Handoff = {
	read freshnessSeconds: number,
}
export type Policy = {
	read binding: Binding,
	read budget: Budget,
	read handoff: Handoff,
	read refusals: { [string]: RefusalRow },
	read destinations: { [string]: DestinationProjection },
	read placeByDestinationId: { [string]: number },
}
export type Session = {
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Character = {
	read characterId: string,
	read realmId: string,
	read level: number,
}
export type Request = {
	read channel: string,
	read universeId: number,
	read sourcePlaceId: number,
	read requestId: string,
	read destinationId: string,
	read character: Character,
	read requestSession: Session,
	read heldSession: Session,
	read selectionAtUnix: number,
	read issuedAtUnix: number,
	read nowUnix: number,
	read attempt: number,
	read resolution: unknown,
}
export type Route = {
	read requestId: string,
	read destinationId: string,
	read zoneId: string,
	read realm: string,
	read characterId: string,
	read realmId: string,
	read universeId: number,
	read sourcePlaceId: number,
	read destinationPlaceId: number,
	read sessionId: string,
	read acquisitionId: string,
	read issuedAtUnix: number,
	read deadlineAtUnix: number,
	read carrierExpiresAtUnix: number,
	read attempt: number,
}
export type Refusal = {
	read requestId: string,
	read reason: string,
	read recoverable: boolean,
	read retryable: boolean,
	read holdsAtDoor: boolean,
	read attempt: number,
	read line: string,
}
export type Decision = {
	read outcome: string,
	read route: Route?,
	read refusal: Refusal?,
}
export type Arrival = {
	read channel: string,
	read universeId: number,
	read placeId: number,
	read sourceUniverseId: number,
	read sourcePlaceId: number,
	read destinationId: string,
	read characterId: string,
}
export type Config = {
	read realms: { [string]: string },
	read structuralId: (unknown) -> string?,
	read namespacedId: (unknown) -> string?,
	read idLimit: number,
	read refusalLineLimit: number,
	read unroutedStatusLimit: number,
	read unroutedReasonLimit: number,
	read unknownRequestId: string,
	read invalidBinding: RefusalRow,
}
export type API = {
	read projectPolicy: (unknown) -> Policy?,
	read refuse: (unknown, unknown, unknown, unknown) -> Decision,
	read decide: (unknown, unknown) -> Decision,
	read accept: (unknown, unknown) -> Decision,
	read boundPlaceIds: (unknown) -> { number },
	read REASON_IDS: { string },
	read REALMS: { [string]: string },
}
function create(config: Config): API
```

## `core.inventory.cargo`

[Source](../src/core/inventory/cargo.luau)

```luau
export type Status = "carried" | "dropped" | "banked" | "lost"
export type Cause = "death" | "disconnect" | "teleport"
export type Claim = {
	claimId: string,
	materialId: string,
	count: number,
	originActorId: string,
	status: Status,
	holderId: string,
}
export type Drop = {
	dropId: string,
	actorId: string,
	cause: Cause,
	droppedAtSec: number,
	expiresAtSec: number,
	claimIds: { string },
	recoveredBy: string?,
	expired: boolean,
}
export type Total = {
	materialId: string,
	count: number,
}
export type Extraction = {
	extractionId: string,
	actorId: string,
	campId: string,
	atSec: number,
	claimIds: { string },
	totals: { Total },
}
export type State = {
	lastClockSec: number,
	claims: { Claim },
	drops: { Drop },
	extractions: { Extraction },
}
export type Intent = {
	eventId: string,
	kind: string,
	materialId: string,
	count: number,
	actorId: string,
	at: number,
}
export type CommandKind = "carry" | "release" | "recover" | "expire" | "extract"
export type Command = {
	claimIds: { string }?,
	kind: CommandKind,
	claimId: string?,
	actorId: string?,
	materialId: string?,
	count: number?,
	dropId: string?,
	cause: Cause?,
	expiresAtSec: number?,
	extractionId: string?,
	campId: string?,
}
export type Result = {
	state: State,
	replayed: boolean,
	carriedCount: number,
	droppedCount: number,
	recoveredCount: number,
	expiredCount: number,
	bankedCount: number,
	dropId: string?,
	extractionId: string?,
	intents: { Intent },
}
export type CensusRow = {
	materialId: string,
	carried: number,
	dropped: number,
	banked: number,
	lost: number,
}
export type Config = {
	maxText: number,
	maxCount: number,
	maxAt: number,
	ledgerEventKind: string,
	intentPrefix: string,
	intentSeparator: string,
}
function Cargo.create(config: Config)
	emptyState = function Claims.emptyState(): State
	projectState = function Claims.projectState(value: unknown): (State?, string?)
	retireTransient = function Claims.retireTransient(stateValue: unknown): (State?, string?)
	step = function Claims.step(stateValue: unknown, commandValue: unknown, nowSecValue: unknown): (Result?, string?)
	carriedOf = function Claims.carriedOf(stateValue: unknown, actorIdValue: unknown): ({ Total }?, string?)
	census = function Claims.census(stateValue: unknown): ({ CensusRow }?, string?)
	openDrops = function Claims.openDrops(stateValue: unknown, nowSecValue: unknown): ({ Drop }?, string?)
```

## `core.inventory.equipment`

[Source](../src/core/inventory/equipment.luau)

```luau
export type Requirements = {
	read levelReq: number,
	read classReq: { read [number]: string }?,
	read armorFamily: string?,
	read weaponFamily: string?,
	read handTopology: string?,
}
export type ItemDef = Requirements & {
	read slot: string?,
	read bagSlots: number?,
	read durability: {
		read maximum: number,
		read contactWear: number,
		read damageWear: number,
		read repairCopper: number,
	}?,
}
export type ItemLookup = (string) -> ItemDef?
export type Equipment = { [string]: string }
export type Inventory = { [string]: number }
export type Wear = { equipped: { [string]: number }, bag: { [string]: { number } }, bank: { [string]: { number } } }
export type Decision = { equip: true, slot: string, reason: nil } | { equip: false, slot: nil, reason: string }
export type InventoryPort = {
	read removeFromBag: (Inventory, string, number) -> (Inventory, boolean),
	read addToBag: (Inventory, string, number) -> Inventory,
	read entries: (Inventory) -> number,
	read capacity: (string?) -> number,
	read fits: (Inventory, Inventory, number) -> boolean,
}
export type Config = {
	read inventory: InventoryPort,
	read maxStack: number,
	read decide: (ItemDef, number, string, Equipment, unknown) -> Decision,
	read resolveSlot: (string, Equipment) -> string?,
	read equipDenial: (Requirements, number, string, unknown) -> string?,
}
export type Plan = {
	ok: boolean,
	reason: string?,
	bag: Inventory,
	slots: Equipment,
	slot: string?,
	displaced: string?,
	bagItem: string?,
}
export type API = {
	read defaultWear: () -> Wear,
	read normalizeWear: (unknown, Equipment, Inventory, { read [string]: number? }, ItemLookup) -> Wear?,
	read copyWear: (Wear) -> Wear,
	read equipWear: (Wear, Equipment, string, string) -> Wear,
	read unequipWear: (Wear, Equipment, string) -> Wear,
	read reconcileWear: (Wear, Equipment, Equipment) -> Wear,
	read transferWear: (Wear, string, number, "deposit" | "withdraw") -> Wear,
	read discardWear: (Wear, string, number) -> Wear,
	read applyWear: (Wear, Equipment, "contact" | "damage", ItemLookup, number?) -> Wear,
	read activeEquipment: (Wear, Equipment, ItemLookup) -> Equipment,
	read repairQuote: (Wear, Equipment, ItemLookup) -> number,
	read repairWear: (Wear, Equipment, number, number, ItemLookup) -> (Wear?, number, string?),
	read resolveSlot: (string, Equipment) -> string?,
	read equipDenial: (Requirements, number, string, unknown) -> string?,
	read planEquip: (Inventory, Equipment, string, number, string, ItemLookup, unknown, string?) -> Plan,
	read planUnequip: (Inventory, Equipment, string, string?) -> Plan,
}
function equipment(config: Config): API
```

## `core.inventory`

[Source](../src/core/inventory/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.inventory.CargoStatus` = `core.inventory.cargo.Status`
- `core.inventory.CargoCause` = `core.inventory.cargo.Cause`
- `core.inventory.CargoClaim` = `core.inventory.cargo.Claim`
- `core.inventory.CargoDrop` = `core.inventory.cargo.Drop`
- `core.inventory.CargoTotal` = `core.inventory.cargo.Total`
- `core.inventory.CargoExtraction` = `core.inventory.cargo.Extraction`
- `core.inventory.CargoState` = `core.inventory.cargo.State`
- `core.inventory.CargoIntent` = `core.inventory.cargo.Intent`
- `core.inventory.CargoCommandKind` = `core.inventory.cargo.CommandKind`
- `core.inventory.CargoCommand` = `core.inventory.cargo.Command`
- `core.inventory.CargoResult` = `core.inventory.cargo.Result`
- `core.inventory.CargoCensusRow` = `core.inventory.cargo.CensusRow`
- `core.inventory.CargoConfig` = `core.inventory.cargo.Config`
- `core.inventory.StacksInventory` = `core.inventory.stacks.Inventory`
- `core.inventory.StacksHoldings` = `core.inventory.stacks.Holdings`
- `core.inventory.StacksConfig` = `core.inventory.stacks.Config`
- `core.inventory.EquipmentRequirements` = `core.inventory.equipment.Requirements`
- `core.inventory.EquipmentItemDef` = `core.inventory.equipment.ItemDef`
- `core.inventory.EquipmentItemLookup` = `core.inventory.equipment.ItemLookup`
- `core.inventory.EquipmentEquipment` = `core.inventory.equipment.Equipment`
- `core.inventory.EquipmentInventory` = `core.inventory.equipment.Inventory`
- `core.inventory.EquipmentWear` = `core.inventory.equipment.Wear`
- `core.inventory.EquipmentDecision` = `core.inventory.equipment.Decision`
- `core.inventory.EquipmentInventoryPort` = `core.inventory.equipment.InventoryPort`
- `core.inventory.EquipmentConfig` = `core.inventory.equipment.Config`
- `core.inventory.EquipmentPlan` = `core.inventory.equipment.Plan`
- `core.inventory.EquipmentAPI` = `core.inventory.equipment.API`

```luau
export type API = {
	read cargo: typeof(Cargo),
	read equipment: typeof(Equipment),
	read stacks: typeof(Stacks),
}
cargo = require("./inventory/cargo")
equipment = require("./inventory/equipment")
stacks = require("./inventory/stacks")
```

## `core.inventory.stacks`

[Source](../src/core/inventory/stacks.luau)

```luau
export type Inventory = { [string]: number }
export type Holdings = {
	read inventory: Inventory,
	read equipment: { [string]: string },
	read bank: unknown,
	read itemWear: { equipped: { [string]: number }, bag: { [string]: { number } }, bank: { [string]: { number } } }?,
	read boundItems: Inventory?,
}
export type Config = {
	maxStack: number,
	baseCapacity: number,
	permanentItems: { [string]: boolean },
	bagBonus: {
		[string]: number,
	},
}
function System.stacks(config: Config)
	isValidCount = function isValidCount(count: unknown): boolean
	addToBag = function addToBag(bag: Inventory, itemId: string, count: number): Inventory
	removeFromBag = function removeFromBag(bag: Inventory, itemId: string, count: number): (Inventory, boolean)
	hasItem = function hasItem(bag: Inventory, itemId: string, count: number?): boolean
	copyBag = function copyBag(bag: Inventory): Inventory
	MAX_STACK = MAX_STACK
	BASE_CAPACITY = BASE_CAPACITY
	permanent = function permanent(itemId: string): boolean
	capacity = function capacity(bagItem: string?): number
	entries = function entries(bag: Inventory): number
	fits = function fits(before: Inventory, after: Inventory, limit: number): boolean
	normalizeBindings = function normalizeBindings(raw: unknown, profile: Holdings): Inventory
	unboundCount = function unboundCount(profile: Holdings, itemId: string): number
```

## `core.loot.decision`

[Source](../src/core/loot/decision.luau)

```luau
export type Choice = "need" | "greed" | "pass"
export type Seat = { userId: string, needLegal: boolean }
export type Result = {
	winner: string?,
	by: "need" | "greed" | "round_robin",
	rolls: { [string]: number },
	cursorAfter: number,
}
export type Decision = {
	id: string,
	itemId: string,
	openedAt: number,
	deadline: number,
	seats: { Seat },
	declarations: { [string]: Choice },
	cursor: number,
	result: Result?,
}
export type Refusal =
	"settled"
	| "closed"
	| "not_eligible"
	| "need_not_legal"
	| "already_declared"
	| "bad_choice"
	| "not_due"
export type Config = { windowSeconds: number }
function System.decision(config: Config)
	open = function open(id: string, itemId: string, seats: { Seat }, now: number, cursor: number): Decision?
	declare = function declare(decision: Decision, userId: string, choice: unknown, now: number): (Decision?, Refusal?)
	due = function due(decision: Decision, now: number): boolean
	settle = function settle(decision: Decision, now: number): (Decision?, Refusal?)
```

## `core.loot`

[Source](../src/core/loot/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.loot.DecisionChoice` = `core.loot.decision.Choice`
- `core.loot.DecisionSeat` = `core.loot.decision.Seat`
- `core.loot.DecisionResult` = `core.loot.decision.Result`
- `core.loot.DecisionDecision` = `core.loot.decision.Decision`
- `core.loot.DecisionRefusal` = `core.loot.decision.Refusal`
- `core.loot.DecisionConfig` = `core.loot.decision.Config`
- `core.loot.RollRoll` = `core.loot.roll.Roll`
- `core.loot.RollTable` = `core.loot.roll.Table`
- `core.loot.RollDrop` = `core.loot.roll.Drop`
- `core.loot.RollConfig` = `core.loot.roll.Config`

```luau
export type API = {
	read decision: typeof(Decision),
	read roll: typeof(Roll),
}
decision = require("./loot/decision")
roll = require("./loot/roll")
```

## `core.loot.roll`

[Source](../src/core/loot/roll.luau)

```luau
export type Roll = {
	itemId: string,
	weight: number,
	minCount: number,
	maxCount: number,
}
export type Table = {
	id: string,
	zoneId: string?,
	mobIds: { string },
	rolls: { Roll },
	picks: number?,
}
export type Drop = {
	tableId: string,
	itemId: string,
	count: number,
}
export type Config = { receiptPrefix: string }
function System.roll(config: Config)
	validRoll = function validRoll(raw: unknown): Roll?
	tableForMob = function tableForMob<T>(tables: { T }?, mobId: unknown): T?
	dropFor = function dropFor(tables: unknown, mobId: unknown, actorId: unknown, tickIndex: unknown): Drop?
	dropsFor = function dropsFor(tables: unknown, mobId: unknown, actorId: unknown, tickIndex: unknown): { Drop }
	receiptFor = function receiptFor(
			drop: Drop,
			mobId: string,
			actorId: string,
			tickIndex: number,
			epoch: number?,
			pick: number?
		): string
```

## `core.mail`

[Source](../src/core/mail/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.mail.MailboxInventory` = `core.mail.mailbox.Inventory`
- `core.mail.MailboxAccount` = `core.mail.mailbox.Account`
- `core.mail.MailboxStack` = `core.mail.mailbox.Stack`
- `core.mail.MailboxAttachments` = `core.mail.mailbox.Attachments`
- `core.mail.MailboxPhase` = `core.mail.mailbox.Phase`
- `core.mail.MailboxEnvelope` = `core.mail.mailbox.Envelope`
- `core.mail.MailboxPointer` = `core.mail.mailbox.Pointer`
- `core.mail.MailboxConfig` = `core.mail.mailbox.Config<T>`
- `core.mail.MailboxMailbox` = `core.mail.mailbox.Mailbox<T>`

```luau
export type API = {
	read mailbox: typeof(Mailbox),
}
mailbox = require("./mail/mailbox")
```

## `core.mail.mailbox`

[Source](../src/core/mail/mailbox.luau)

```luau
export type Inventory = { [unknown]: unknown }
export type Account = { coin: number, inventory: Inventory }
export type Stack = { itemId: string, count: number }
export type Attachments = { coin: number, items: { Stack } }
export type Phase =
	"prepared"
	| "in_transit"
	| "claiming"
	| "returning"
	| "expired"
	| "claimed"
	| "returned"
	| "cancelled"
export type Envelope = {
	id: string,
	senderId: number,
	recipientId: number,
	attachments: Attachments,
	createdAt: number,
	expiresAt: number,
	phase: Phase,
	senderCharacterId: string?,
	recipientCharacterId: string?,
	returnedAt: number?,
}
export type Pointer = { id: string, envelope: Envelope, intent: "hold" | "claim" }
export type Config<T> = {
	maxItems: number,
	maxCount: number,
	maxCoin: number,
	maxUserId: number,
	maxTimestamp: number,
	maxTtl: number,
	itemIdLimit: number,
	requestIdLimit: number,
	characterIdLimit: number,
	maxPointers: number,
	readAccount: (T) -> unknown,
	writeAccount: (T, Account) -> T,
	capacity: (T) -> number,
	entries: (Inventory) -> number,
}
export type Mailbox<T> = {
	read attachments: (unknown) -> Attachments?,
	read id: (number, unknown) -> string?,
	read prepare: (string, number, number, unknown, number, number) -> Envelope?,
	read read: (unknown) -> Envelope?,
	read valid: (unknown) -> boolean,
	read pointers: (unknown) -> { [string]: Pointer }?,
	read sameRequest: (unknown, unknown) -> boolean,
	read advance: (unknown, string, number?) -> Envelope?,
	read debit: (T, Attachments) -> (T?, string?),
	read credit: (T, Attachments) -> (T?, string?),
}
function Mail.mailbox<T>(config: Config<T>): Mailbox<T>
	attachments = function attachments(value: unknown): Attachments?
	read = function envelope(value: unknown): Envelope?
	id = function id(senderId: number, requestId: unknown): string?
	prepare = function(
				mailId: string,
				senderId: number,
				recipientId: number,
				value: unknown,
				now: number,
				ttl: number
			): Envelope?
	valid = function(value: unknown): boolean
	pointers = function(value: unknown): { [string]: Pointer }?
	sameRequest = function(first: unknown, second: unknown): boolean
	advance = function(value: unknown, action: string, at: number?): Envelope?
	debit = function(profile: T, value: Attachments): (T?, string?)
	credit = function(profile: T, value: Attachments): (T?, string?)
```

## `core.map.coordinates`

[Source](../src/core/map/coordinates.luau)

```luau
export type Bounds = {
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
}
export type WorldPoint = {
	x: number,
	z: number,
}
export type NormalizedPoint = {
	u: number,
	v: number,
}
function ZoneMapProjectionCore.mapToWorld(boundsValue: unknown, normalizedValue: unknown): WorldPoint?
function ZoneMapProjectionCore.worldToMap(boundsValue: unknown, worldValue: unknown): NormalizedPoint?
```

## `core.map.exploration`

[Source](../src/core/map/exploration.luau)

```luau
export type Record<K> = {
	zoneId: string,
	poiId: string,
	displayName: string,
	kind: K,
	position: { u: number, v: number },
	hub: boolean?,
}
export type CatalogValue<K> = { records: { Record<K> }, byZone: { [string]: { Record<K> } } }
export type ExploredState = { [string]: { [string]: true } }
export type Identity = { zoneId: string, poiId: string }
export type WorldPoint = { x: number, z: number }
export type Poi = { zoneId: string, poiId: string, position: WorldPoint }
export type Observation = { zoneId: string, position: WorldPoint }
export type RevealResult = { ok: boolean, reason: string?, state: ExploredState, discoveries: { Identity } }
export type Presentation<K> = { zoneId: string, poiId: string, name: string, kind: K, hub: boolean? }
export type Transition<K> = { state: ExploredState, presentations: { Presentation<K> } }
export type System<K> = {
	catalog: { normalize: (unknown) -> CatalogValue<K>? },
	reveal: {
		emptyState: () -> ExploredState,
		transition: (ExploredState, Observation, { Poi }) -> RevealResult,
		REVEAL_RADIUS_STUDS: number,
	},
	state: {
		defaultState: () -> ExploredState,
		resetState: () -> ExploredState,
		normalize: (unknown, unknown) -> ExploredState?,
		merge: (unknown, unknown, unknown) -> ExploredState?,
		ordered: (unknown, unknown) -> { Identity }?,
	},
	discovery: { project: (unknown, unknown) -> { Presentation<K> }? },
	pipeline: { transition: (unknown, unknown, unknown, unknown) -> Transition<K>? },
}
function Exploration.new<K>(config: { read readKind: (unknown) -> K?, read revealRadius: number }): System<K>
```

## `core.map.geometry`

[Source](../src/core/map/geometry.luau)

```luau
export type PanOffset = {
	x: number,
	y: number,
}
export type MarkerProjection = {
	x: number,
	y: number,
	withinWindow: boolean,
	edgeClamped: boolean,
}
function MinimapGeometry.imagePan(playerU: unknown, playerV: unknown, imageScale: unknown): PanOffset?
	x = 0.5 - playerU * imageScale
	y = 0.5 - playerV * imageScale
function MinimapGeometry.projectMarker(
	playerU: unknown,
	playerV: unknown,
	markerU: unknown,
	markerV: unknown,
	imageScale: unknown
): MarkerProjection?
function MinimapGeometry.projectTrackedWaypoint(
	playerU: unknown,
	playerV: unknown,
	waypointU: unknown,
	waypointV: unknown,
	imageScale: unknown
): MarkerProjection?
	x = 0.5 + deltaX * edgeScale
	y = 0.5 + deltaY * edgeScale
	withinWindow = false
	edgeClamped = true
```

## `core.map.grid-path`

[Source](../src/core/map/grid-path.luau)

```luau
export type Cell = { x: number, y: number }
export type Point = { read x: number, read y: number }
export type Grid = {
	read width: number,
	read height: number,
	read open: (x: number, y: number) -> boolean,
	read pass: ((x: number, y: number, nextX: number, nextY: number) -> boolean)?,
}
export type Options = { read budget: number?, read snap: number? }
function find(grid: Grid, from: Point, to: Point, options: Options?): { Cell }
```

## `core.map`

[Source](../src/core/map/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.map.CoordinatesBounds` = `core.map.coordinates.Bounds`
- `core.map.CoordinatesWorldPoint` = `core.map.coordinates.WorldPoint`
- `core.map.CoordinatesNormalizedPoint` = `core.map.coordinates.NormalizedPoint`
- `core.map.ExplorationRecord` = `core.map.exploration.Record<K>`
- `core.map.ExplorationCatalogValue` = `core.map.exploration.CatalogValue<K>`
- `core.map.ExplorationExploredState` = `core.map.exploration.ExploredState`
- `core.map.ExplorationIdentity` = `core.map.exploration.Identity`
- `core.map.ExplorationWorldPoint` = `core.map.exploration.WorldPoint`
- `core.map.ExplorationPoi` = `core.map.exploration.Poi`
- `core.map.ExplorationObservation` = `core.map.exploration.Observation`
- `core.map.ExplorationRevealResult` = `core.map.exploration.RevealResult`
- `core.map.ExplorationPresentation` = `core.map.exploration.Presentation<K>`
- `core.map.ExplorationTransition` = `core.map.exploration.Transition<K>`
- `core.map.ExplorationSystem` = `core.map.exploration.System<K>`
- `core.map.GeometryPanOffset` = `core.map.geometry.PanOffset`
- `core.map.GeometryMarkerProjection` = `core.map.geometry.MarkerProjection`
- `core.map.GridPathCell` = `core.map.grid-path.Cell`
- `core.map.GridPathPoint` = `core.map.grid-path.Point`
- `core.map.GridPathGrid` = `core.map.grid-path.Grid`
- `core.map.GridPathOptions` = `core.map.grid-path.Options`
- `core.map.PolylinePixelPoint` = `core.map.polyline.PixelPoint`
- `core.map.RendererPreferredInput` = `core.map.renderer.PreferredInput`
- `core.map.RendererSurface` = `core.map.renderer.Surface`
- `core.map.RendererInput` = `core.map.renderer.Input<K>`
- `core.map.RendererResult` = `core.map.renderer.Result`
- `core.map.UpdatesNormalizedPoint` = `core.map.updates.NormalizedPoint`
- `core.map.UpdatesSample` = `core.map.updates.Sample`
- `core.map.UpdatesState` = `core.map.updates.State`
- `core.map.UpdatesPanUpdate` = `core.map.updates.PanUpdate`
- `core.map.UpdatesMarkerUpdate` = `core.map.updates.MarkerUpdate`
- `core.map.UpdatesOutput` = `core.map.updates.Output`
- `core.map.UpdatesResult` = `core.map.updates.Result`
- `core.map.ViewportNormalizedPoint` = `core.map.viewport.NormalizedPoint`
- `core.map.ViewportMarkerRow` = `core.map.viewport.MarkerRow`
- `core.map.ViewportTrackedWaypoint` = `core.map.viewport.TrackedWaypoint`
- `core.map.ViewportInput` = `core.map.viewport.Input`
- `core.map.ViewportPoiMarker` = `core.map.viewport.PoiMarker`
- `core.map.ViewportViewport` = `core.map.viewport.Viewport`

```luau
export type API = {
	read coordinates: typeof(Coordinates),
	read exploration: typeof(Exploration),
	read geometry: typeof(Geometry),
	read gridPath: typeof(GridPath),
	read polyline: typeof(Polyline),
	read renderer: typeof(Renderer),
	read updates: typeof(Updates),
	read viewport: typeof(Viewport),
}
coordinates = require("./map/coordinates")
exploration = require("./map/exploration")
geometry = require("./map/geometry")
gridPath = require("./map/grid-path")
polyline = require("./map/polyline")
renderer = require("./map/renderer")
updates = require("./map/updates")
viewport = require("./map/viewport")
```

## `core.map.polyline`

[Source](../src/core/map/polyline.luau)

```luau
export type PixelPoint = { x: number, y: number }
function Polyline.simplifyPolyline(points: { PixelPoint }, tolerance: number): { PixelPoint }
function Polyline.smoothPolyline(points: { PixelPoint }): { PixelPoint }
```

## `core.map.renderer`

[Source](../src/core/map/renderer.luau)

```luau
export type PreferredInput = "pointer" | "touch"
export type Surface = {
	preferredInput: PreferredInput,
	enabled: boolean,
	diameterPx: number,
	northLocked: boolean,
	rotates: boolean,
}
export type Input<K> = {
	preferredInput: PreferredInput,
	explicitEnabled: boolean?,
	previousUpdateState: UpdateTypes.State,
	sample: UpdateTypes.Sample,
	zoneId: string,
	markerRows: { Exploration.Record<K> },
	exploredMap: Exploration.ExploredState,
	imageScale: number,
	trackedWaypoint: MapViewportModel.TrackedWaypoint?,
}
export type Result = {
	surface: Surface,
	updateState: UpdateTypes.State,
	viewportUpdate: MapViewportModel.Viewport?,
}
function Renderer.new<K>(deps: {
	read normalize: (unknown) -> Exploration.CatalogValue<K>?,
	read resolve: (unknown, unknown) -> Surface?,
	read update: (unknown, unknown) -> UpdateTypes.Result?,
})
	compose = function MinimapRenderCore.compose(input: unknown): Result?
```

## `core.map.updates`

[Source](../src/core/map/updates.luau)

```luau
export type NormalizedPoint = {
	u: number,
	v: number,
}
export type Sample = {
	atSeconds: number,
	player: NormalizedPoint,
	markerRevision: number,
}
export type State = {
	lastSampleAtSeconds: number?,
	lastPanAtSeconds: number?,
	markerRevision: number?,
}
export type PanUpdate = {
	atSeconds: number,
	player: NormalizedPoint,
}
export type MarkerUpdate = {
	atSeconds: number,
	player: NormalizedPoint,
	revision: number,
}
export type Output = {
	pan: PanUpdate?,
	markers: MarkerUpdate?,
}
export type Result = {
	state: State,
	output: Output,
}
function Updates.new(updateHz: number)
	emptyState = function MinimapUpdateCore.emptyState(): State
	transition = function MinimapUpdateCore.transition(previous: unknown, nextSample: unknown): Result?
```

## `core.map.viewport`

[Source](../src/core/map/viewport.luau)

```luau
export type NormalizedPoint = {
	u: number,
	v: number,
}
export type MarkerRow = {
	zoneId: string,
	poiId: string,
	position: NormalizedPoint,
}
export type TrackedWaypoint = {
	zoneId: string,
	position: NormalizedPoint,
}
export type Input = {
	zoneId: string,
	exploredMap: MapRevealCore.ExploredState,
	markerRows: { MarkerRow },
	player: NormalizedPoint,
	imageScale: number,
	trackedWaypoint: TrackedWaypoint?,
}
export type PoiMarker = {
	zoneId: string,
	poiId: string,
	projection: MinimapGeometry.MarkerProjection,
}
export type Viewport = {
	imagePan: MinimapGeometry.PanOffset,
	player: MinimapGeometry.MarkerProjection,
	poiMarkers: { PoiMarker },
	trackedWaypoint: MinimapGeometry.MarkerProjection?,
}
function MapViewportModel.build(value: unknown): Viewport?
	imagePan = imagePan
	player = player
	poiMarkers = markers
	trackedWaypoint = tracked
```

## `core.market.book`

[Source](../src/core/market/book.luau)

```luau
export type Listing = {
	listingId: string,
	itemId: string?,
	sellerId: number,
	sellerCharacterId: string?,
	count: number,
	unitPrice: number,
	listedAtSec: number,
	expiresAtSec: number,
	sold: number?,
}
export type ReceiptKind = "proceeds" | "purchase" | "return"
export type Receipt = {
	receiptId: string,
	itemId: string?,
	ownerId: number,
	ownerCharacterId: string?,
	kind: ReceiptKind,
	opId: string,
	coin: number,
	goods: number,
	issuedAtSec: number,
}
export type Parcel = { serial: number, ownerId: number, receipts: { Receipt } }
export type Operation = { fingerprint: string, atSec: number, actorId: number, awaiting: boolean? }
export type State = {
	schemaVersion: number,
	realmId: string,
	materialId: string,
	feeBps: number,
	lastClockSec: number,
	listings: { Listing },
	receipts: { Receipt },
	operations: { [string]: Operation },
	operationOrder: { string },
	burnedCoin: number,
	outbox: { Parcel }?,
	spillSerial: number?,
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}
export type Command =
	{
		kind: "list",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		actorRealmId: string,
		count: number,
		unitPrice: number,
	}
	| {
		kind: "cancel",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		listingId: string,
	}
	| {
		kind: "fill",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		actorRealmId: string,
		quantity: number,
		ceilingUnitPrice: number,
		holdCoin: number,
	}
	| {
		kind: "ack",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		receiptIds: { string },
		settledOpIds: { string }?,
	}
	| { kind: "bind", opId: string, actorId: number, characterId: string, receiptIds: { string } }
	| { kind: "sweep", opId: string, itemId: string?, actorId: number? }
	| { kind: "void", opId: string, itemId: string?, actorId: number? }
	| { kind: "spill", opId: string, itemId: string?, actorId: number?, limit: number }
	| { kind: "clear", opId: string, itemId: string?, actorId: number?, serials: { number } }
export type Search = {
	limit: number?,
	sellerId: number?,
	sellerCharacterId: string?,
	itemId: string?,
	ceilingUnitPrice: number?,
}
export type Config = {
	listingTtlSec: number,
	minFeeBps: number,
	maxFeeBps: number,
	defaultFeeBps: number,
	maxListings: number,
	maxReceipts: number,
	operationRetentionSec: number,
	actorWindowSec: number,
	maxReceiptsPerOwner: number,
	maxOperations: number,
	maxOperationsPerActor: number,
	settledRetentionSec: number?,
	fenceReserve: number?,
	maxParcels: number?,
	maxListingsPerSeller: number,
	maxCount: number,
	maxPrice: number,
	maxId: number,
	maxTime: number,
	maxCoin: number,
	categoryPrefix: string,
	maxSearch: number,
	realms: { [string]: boolean },
}
function Market.book(config: Config)
	emptyState = function Book.emptyState(realmId: unknown, materialId: unknown, feeBps: unknown): State?
	projectState = function Book.projectState(value: unknown): State?
	knowsOperation = function Book.knowsOperation(value: unknown, opId: unknown): boolean
	apply = function Book.apply(previous: unknown, commandValue: unknown, nowSecValue: unknown): Result
	search = function Book.search(value: unknown, query: unknown, nowSecValue: unknown): { Listing }?
	receiptsFor = function Book.receiptsFor(value: unknown, ownerId: unknown, characterValue: unknown?): { Receipt }?
	projectReceipt = function Book.projectReceipt(value: unknown): Receipt?
```

## `core.market.conservation`

[Source](../src/core/market/conservation.luau)

```luau
export type Totals = { coin: number, goods: { [string]: number } }
export type Audit = { ok: boolean, coin: number, goods: { [string]: number }, reason: string? }
export type Config = {
	projectBook: (unknown) -> Book.State?,
	projectWallet: (unknown) -> Wallet.State?,
	projectLocker: ((unknown) -> Locker.State?)?,
}
function Conservation.conservation(config: Config)
	measure = function Audit.measure(walletValues: unknown, bookValues: unknown, lockerValues: unknown?): (Totals?, string?)
	audit = function Audit.audit(walletValues: unknown, bookValues: unknown, expected: Totals, lockerValues: unknown?): Audit
```

## `core.market.goods`

[Source](../src/core/market/goods.luau)

```luau
export type ItemFacts = {
	id: string,
	slot: string?,
	levelReq: number?,
	rarity: string?,
	weaponFamily: string?,
	armorFamily: string?,
	classReq: { string }?,
}
export type Class = { id: string, displayName: string, weaponFamilies: { string }, armorCeiling: string }
export type Config<T> = {
	books: { [string]: string },
	order: { string },
	slots: { [string]: string },
	bindRules: { [string]: boolean },
	boundSlots: { [string]: boolean },
	recipePrefixes: { string },
	consumablePrefix: string,
	recipeCategory: string,
	consumableCategory: string,
	defaultCategory: string,
	armorRanks: { [string]: number },
	classOf: (string) -> Class?,
	unboundCount: (T, string) -> number,
}
export type Filters = {
	slot: string?,
	minLevel: number?,
	maxLevel: number?,
	rarity: string?,
	family: string?,
	classId: string?,
}
function Goods.catalog<T>(config: Config<T>)
	bookIds = function catalog.bookIds(): { string }
	isCategoryBook = function catalog.isCategoryBook(bookId: unknown): boolean
	bookFor = function catalog.bookFor(value: unknown): (string?, string?)
	tradeableCount = function catalog.tradeableCount(def: unknown, profile: T): number
	matches = function catalog.matches(def: ItemFacts, value: unknown): boolean
```

## `core.market`

[Source](../src/core/market/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.market.BookListing` = `core.market.book.Listing`
- `core.market.BookReceiptKind` = `core.market.book.ReceiptKind`
- `core.market.BookReceipt` = `core.market.book.Receipt`
- `core.market.BookOperation` = `core.market.book.Operation`
- `core.market.BookParcel` = `core.market.book.Parcel`
- `core.market.BookState` = `core.market.book.State`
- `core.market.BookResult` = `core.market.book.Result`
- `core.market.BookCommand` = `core.market.book.Command`
- `core.market.BookSearch` = `core.market.book.Search`
- `core.market.BookConfig` = `core.market.book.Config`
- `core.market.ConservationTotals` = `core.market.conservation.Totals`
- `core.market.ConservationAudit` = `core.market.conservation.Audit`
- `core.market.ConservationConfig` = `core.market.conservation.Config`
- `core.market.GoodsItemFacts` = `core.market.goods.ItemFacts`
- `core.market.GoodsClass` = `core.market.goods.Class`
- `core.market.GoodsConfig` = `core.market.goods.Config<T>`
- `core.market.GoodsFilters` = `core.market.goods.Filters`
- `core.market.LockerRow` = `core.market.locker.Row`
- `core.market.LockerState` = `core.market.locker.State`
- `core.market.LockerResult` = `core.market.locker.Result`
- `core.market.LockerCommand` = `core.market.locker.Command`
- `core.market.LockerConfig` = `core.market.locker.Config`
- `core.market.WalletPending` = `core.market.wallet.Pending`
- `core.market.WalletState` = `core.market.wallet.State`
- `core.market.WalletLedger` = `core.market.wallet.Ledger`
- `core.market.WalletResult` = `core.market.wallet.Result`
- `core.market.WalletConfig` = `core.market.wallet.Config`

```luau
export type API = {
	read book: typeof(Book),
	read conservation: typeof(Conservation),
	read goods: typeof(Goods),
	read locker: typeof(Locker),
	read wallet: typeof(Wallet),
}
book = require("./market/book")
conservation = require("./market/conservation")
goods = require("./market/goods")
locker = require("./market/locker")
wallet = require("./market/wallet")
```

## `core.market.locker`

[Source](../src/core/market/locker.luau)

```luau
export type Row = { bookId: string, receipt: Book.Receipt }
export type State = {
	schemaVersion: number,
	realmId: string,
	ownerId: number,
	rows: { Row },
	applied: { [string]: number },
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Book.Receipt }?,
	fence: string?,
}
export type Command =
	{ kind: "deliver", bookId: string, serial: number, receipts: { Book.Receipt } }
	| { kind: "ack", characterId: string?, receiptIds: { string } }
	| { kind: "bind", characterId: string, receiptIds: { string } }
export type Config = {
	projectReceipt: (unknown) -> Book.Receipt?,
	maxRows: number,
	maxBooks: number,
	maxId: number,
	maxTime: number,
	realms: { [string]: boolean },
}
function Lockers.locker(config: Config)
	emptyState = function Locker.emptyState(realmId: unknown, ownerId: unknown): State?
	projectState = function Locker.projectState(value: unknown): State?
	apply = function Locker.apply(previous: unknown, commandValue: unknown): Result
```

## `core.market.wallet`

[Source](../src/core/market/wallet.luau)

```luau
export type Pending = {
	kind: "consign" | "buy",
	realmId: string,
	materialId: string,
	bookId: string?,
	count: number,
	hold: number,
	startedAtSec: number,
}
export type State = {
	schemaVersion: number,
	userId: number,
	coin: number,
	goods: { [string]: number },
	pending: { [string]: Pending },
	claimedOrder: { string },
}
export type Ledger = {
	schemaVersion: number,
	pending: { [string]: Pending },
	claimedOrder: { string },
}
export type Result =
	{ ok: true, state: State, replayed: boolean, reason: nil }
	| { ok: false, state: nil, replayed: false, reason: string }
export type Config = {
	claimedWindow: number,
	healRetentionSec: number,
	maxPending: number,
	maxId: number,
	maxCount: number,
	maxCoin: number,
	maxTime: number,
	realms: { [string]: boolean },
}
function Wallets.wallet(config: Config)
	emptyState = function Wallet.emptyState(userId: unknown, coin: unknown, goods: unknown): State?
	projectState = function Wallet.projectState(value: unknown): State?
	beginConsign = function Wallet.beginConsign(
			previous: unknown,
			opId: unknown,
			realmId: unknown,
			materialId: unknown,
			count: unknown,
			nowSec: unknown,
			bookId: unknown?
		): Result
	beginBuy = function Wallet.beginBuy(
			previous: unknown,
			opId: unknown,
			realmId: unknown,
			materialId: unknown,
			hold: unknown,
			nowSec: unknown,
			bookId: unknown?
		): Result
	refund = function Wallet.refund(previous: unknown, opId: unknown): Result
	settleConsign = function Wallet.settleConsign(previous: unknown, opId: unknown): Result
	claim = function Wallet.claim(previous: unknown, receiptValue: unknown, materialId: unknown, characterId: unknown?): Result
	heal = function Wallet.heal(previous: unknown, opId: unknown, bookKnowsOperation: unknown, nowSec: unknown): Result
	npcTrade = function Wallet.npcTrade(
			previous: unknown,
			side: unknown,
			materialId: unknown,
			count: unknown,
			unitPrice: unknown
		): Result
	emptyLedger = function Wallet.emptyLedger(): Ledger
	compose = function Wallet.compose(userId: unknown, coin: unknown, goods: unknown, ledgerValue: unknown): State?
	projectLedger = function Wallet.projectLedger(userId: unknown, value: unknown): Ledger?
	ledgerOf = function Wallet.ledgerOf(stateValue: unknown): Ledger?
```

## `core.match.inbox`

[Source](../src/core/match/inbox.luau)

```luau
export type Refusal = "PEER_LIMIT" | "ACTIVE_LIMIT" | "FULL"
export type Inbox<Row, Entry> = {
	ids: { string },
	rows: { [string]: Row },
	pending: { [string]: Entry },
}
export type Config<Row, Entry> = {
	activeLimit: number,
	peerLimit: number,
	retainedLimit: number,
	open: (row: Row) -> boolean,
	updatedAt: (row: Row) -> number,
	rowPeer: (row: Row) -> number?,
	entryPeer: (entry: Entry) -> number?,
	token: (entry: Entry) -> string,
	newer: (current: Row, incoming: Row) -> boolean,
}
function Inbox.rules<Row, Entry>(config: Config<Row, Entry>)
	reserve = function reserve(
			inbox: Inbox<Row, Entry>,
			id: string,
			entry: Entry,
			pinned: ((id: string) -> boolean)?
		): (Refusal?, string?)
	project = function project(inbox: Inbox<Row, Entry>, id: string, row: Row, token: string?): boolean
	ordered = function ordered(inbox: Inbox<Row, Entry>): { Row }
```

## `core.match`

[Source](../src/core/match/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.match.TurnsConfig` = `core.match.turns.Config`
- `core.match.TurnsRecord` = `core.match.turns.Record<S>`
- `core.match.TurnsReceipt` = `core.match.turns.Receipt`
- `core.match.TurnsRequest` = `core.match.turns.Request`
- `core.match.TurnsRefusal` = `core.match.turns.Refusal`
- `core.match.TurnsAdmission` = `core.match.turns.Admission`
- `core.match.InboxConfig` = `core.match.inbox.Config<Row, Entry>`
- `core.match.Inbox` = `core.match.inbox.Inbox<Row, Entry>`
- `core.match.InboxRefusal` = `core.match.inbox.Refusal`
- `core.match.RatingConfig` = `core.match.rating.Config`
- `core.match.RatingStanding` = `core.match.rating.Standing`
- `core.match.RatingChange` = `core.match.rating.Change`
- `core.match.SearchTicket` = `core.match.search.Ticket`
- `core.match.SearchConfig` = `core.match.search.Config<Entry>`
- `core.match.PairTicket` = `core.match.pairing.Ticket<E>`
- `core.match.Pair` = `core.match.pairing.Pair<E>`
- `core.match.PairReply` = `core.match.pairing.Reply<E>`
- `core.match.PairStore` = `core.match.pairing.Store<T>`
- `core.match.PairEffect` = `core.match.pairing.Effect`
- `core.match.PairAPI` = `core.match.pairing.API<E>`
- `core.match.InvitationStatus` = `core.match.invitations.Status`
- `core.match.InvitationCursor` = `core.match.invitations.Cursor`
- `core.match.Invitation` = `core.match.invitations.Invitation<M, L>`
- `core.match.InvitationEntry` = `core.match.invitations.Entry<M, L>`
- `core.match.InvitationReference` = `core.match.invitations.Reference<M, L>`
- `core.match.InvitationMailbox` = `core.match.invitations.Mailbox<M, L>`
- `core.match.InvitationOutbox` = `core.match.invitations.Outbox<M, L>`
- `core.match.InvitationStore` = `core.match.invitations.Store<T>`
- `core.match.InvitationReply` = `core.match.invitations.Reply<M, L, G>`
- `core.match.InvitationConfig` = `core.match.invitations.Config<M, L, G>`
- `core.match.RegionalConfig` = `core.match.regional-admission.Config`
- `core.match.RegionalTicket` = `core.match.regional-admission.Ticket`
- `core.match.RegionalRequest` = `core.match.regional-admission.Request`
- `core.match.RegionalAuthority` = `core.match.regional-admission.Authority`
- `core.match.RegionalServer` = `core.match.regional-admission.Server`
- `core.match.RegionalSlotState` = `core.match.regional-admission.SlotState`
- `core.match.RegionalSlot` = `core.match.regional-admission.Slot`
- `core.match.RegionalRoute` = `core.match.regional-admission.Route`
- `core.match.RegionalState` = `core.match.regional-admission.State`
- `core.match.RegionalChange` = `core.match.regional-admission.Change`
- `core.match.RegionalRules` = `core.match.regional-admission.Rules`
- `core.match.RegionalRecords` = `core.match.regional-admission.Records<R>`
- `core.match.RegionalDeps` = `core.match.regional-admission.Deps<R>`
- `core.match.RegionalGrant` = `core.match.regional-admission.Grant<R>`
- `core.match.RegionalHandle` = `core.match.regional-admission.Handle<R>`
- `core.match.LeaderboardLedger` = `core.match.leaderboard.Ledger`
- `core.match.LeaderboardEntry` = `core.match.leaderboard.Entry`
- `core.match.LeaderboardRow` = `core.match.leaderboard.Row`
- `core.match.LeaderboardPage` = `core.match.leaderboard.Page`
- `core.match.LeaderboardIndex` = `core.match.leaderboard.Index`
- `core.match.LeaderboardProjection` = `core.match.leaderboard.Projection<S>`

```luau
export type API = {
	read inbox: typeof(Inbox),
	read invitations: typeof(Invitations),
	read leaderboard: typeof(Leaderboard),
	read pairing: typeof(Pairing),
	read rating: typeof(Rating),
	read regional_admission: typeof(RegionalAdmission),
	read search: typeof(Search),
	read turns: typeof(Turns),
}
inbox = require("./match/inbox")
invitations = require("./match/invitations")
leaderboard = require("./match/leaderboard")
pairing = require("./match/pairing")
rating = require("./match/rating")
regional_admission = require("./match/regional-admission")
search = require("./match/search")
turns = require("./match/turns")
```

## `core.match.invitations`

[Source](../src/core/match/invitations.luau)

```luau
export type Status = "pending" | "accepted" | "declined" | "cancelled"
export type Cursor = { id: string, createdAt: number }
export type Terms<M, L> = { mode: M, language: L, sourceMatchId: string? }
export type Invitation<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	from: number,
	to: number,
	senderName: string,
	matchId: string,
	expiresAt: number,
	status: Status,
}
export type Entry<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	from: number,
	to: number,
	senderName: string,
	matchId: string,
	expiresAt: number,
	status: Status,
	seed: number,
	ready: boolean,
}
export type Reference<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	userId: number,
	invitation: Invitation<M, L>?,
}
export type Mailbox<M, L> = {
	schemaVersion: number,
	allowed: boolean,
	blocked: { [string]: boolean },
	entries: { [string]: Entry<M, L> },
}
export type Outbox<M, L> = { schemaVersion: number, entries: { [string]: Reference<M, L> } }
export type Store<T> = {
	read: (number) -> (T?, string),
	change: (number, (T) -> string?) -> (T?, string),
}
export type Source<M, L> = { opponent: number, mode: M, language: L }
export type Reply<M, L, G> = {
	ok: boolean,
	code: string,
	view: G?,
	allowed: boolean?,
	invitation: Invitation<M, L>?,
	invitations: { Invitation<M, L> }?,
	outgoing: { Reference<M, L> }?,
	nextSentCursor: Cursor?,
}
export type Config<M, L, G> = {
	mail: Store<Mailbox<M, L>>,
	sent: Store<Outbox<M, L>>,
	lifetime: number,
	retention: number,
	capacity: number,
	blockLimit: number,
	pageSize: number,
	now: () -> number,
	identity: () -> (string, number),
	source: (number, string) -> (Source<M, L>?, string),
	create: (Entry<M, L>) -> ("saved" | "pending" | "closed", string),
	open: (number, string) -> (G?, string),
}
export type API<M, L, G> = {
	read send: (number, number, string, string, M, L, boolean) -> Reply<M, L, G>,
	read rematch: (number, string, string, string) -> Reply<M, L, G>,
	read list: (number) -> Reply<M, L, G>,
	read sent: (number, Cursor?) -> Reply<M, L, G>,
	read respond: (number, string, boolean) -> Reply<M, L, G>,
	read cancel: (number, number, string) -> Reply<M, L, G>,
	read allow: (number, boolean) -> Reply<M, L, G>,
	read block: (number, number) -> Reply<M, L, G>,
	read contact: (number, number) -> (boolean, string),
}
function Invitations.new<M, L, G>(config: Config<M, L, G>): API<M, L, G>
	send = function send(
			from: number,
			to: number,
			id: string,
			name: string,
			mode: M,
			language: L,
			immediate: boolean
		): Reply<M, L, G>
	rematch = function again(actor: number, sourceId: string, id: string, name: string): Reply<M, L, G>
	respond = function respond(actor: number, id: string, accept: boolean): Reply<M, L, G>
	cancel = function cancel(actor: number, to: number, id: string): Reply<M, L, G>
	list = function list(actor: number): Reply<M, L, G>
	sent = function history(actor: number, cursor: Cursor?): Reply<M, L, G>
	allow = function allow(actor: number, value: boolean): Reply<M, L, G>
	block = function block(actor: number, peer: number): Reply<M, L, G>
	contact = function contact(a: number, b: number): (boolean, string)
function Invitations.public<M, L>(entry: Entry<M, L>): Invitation<M, L>
	id = entry.id
	createdAt = entry.createdAt
	expiresAt = entry.expiresAt
	from = entry.from
	to = entry.to
	senderName = entry.senderName
	status = entry.status
	matchId = entry.matchId
	mode = entry.mode
	language = entry.language
	sourceMatchId = entry.sourceMatchId
function Invitations.sameTerms<M, L>(a: Terms<M, L>, b: Terms<M, L>): boolean
```

## `core.match.leaderboard`

[Source](../src/core/match/leaderboard.luau)

```luau
export type Config = { period: number, anchor: number, maximumPoints: number }
export type Ledger = {
	schemaVersion: number,
	points: number,
	achievedAt: number,
	receipts: { [string]: boolean },
	opponents: { [string]: string },
}
export type Contribution = {
	read matchId: string,
	read move: number,
	read userId: number,
	read opponentId: number,
	read points: number,
	read at: number,
	read ranked: boolean,
	read human: boolean,
	read eligible: boolean,
}
export type Entry = { userId: number, points: number, achievedAt: number, name: string, image: string }
export type Row = Entry & { rank: number }
export type Page = {
	rows: { Row },
	own: Row?,
	nextCursor: number?,
	startsAt: number,
	endsAt: number,
	friends: boolean,
	updating: boolean?,
}
export type Index = { entries: { Entry }, seen: { [number]: Entry }, safe: number, lastPacked: number? }
export type Store = {
	get: (string) -> (boolean, unknown),
	update: (string, (unknown) -> unknown?) -> (boolean, unknown),
}
export type Projection<S> = {
	ledger: Store,
	decode: (unknown) -> Ledger,
	key: (number, number, S) -> string,
	ordered: (number, S) -> Store,
}
export type Turn = {
	read revision: number,
	read player: number,
	read kind: string,
	read points: number,
	read at: number?,
}
export type Batch = {
	progress: Store,
	key: string,
	revision: number,
	maximumRevision: number,
	history: { read [number]: Turn },
	minimumPerPlayer: number,
	limit: number,
	scoringKind: string,
	emit: (number, number, number, number) -> boolean,
}
function Board.batch(batch: Batch): (boolean, string)
function Board.empty(): Ledger
function Board.index(): Index
	entries = {}
	seen = {}
	safe = 0
function Board.pinned(page: Page): Row?
function Board.rules(config: Config)
	start = function start(at: number): number
	packed = function packed(points: number, at: number): number
	points = function points(value: number): number
	post = function post(ledger: Ledger, move: Contribution): Ledger
	page = function page(
			entries: { Entry },
			actor: number,
			cursor: number,
			limit: number,
			at: number,
			friends: { [number]: boolean }?,
			updating: boolean?
		): Page
	writer = function writer<S>(host: Projection<S>)
	append = function append(index: Index, at: number, user: number, value: number, name: string, image: string)
	prefix = function prefix(index: Index, complete: boolean): { Entry }
```

## `core.match.pairing`

[Source](../src/core/match/pairing.luau)

```luau
export type Ticket<E> = {
	schemaVersion: number,
	search: E,
	state: "open" | "reserved" | "matched" | "cancelled" | "expired",
	pairId: string?,
}
export type Pair<E> = {
	schemaVersion: number,
	id: string,
	createdAt: number,
	searches: { E },
	seed: number,
	phase: "preparing" | "aborted" | "committed" | "complete",
}
export type Reply<E> = { ok: boolean, code: string, blockedBy: string?, matchId: string?, ticket: Ticket<E>? }
export type Store<T> = {
	get: (id: string) -> (boolean, T?),
	update: (id: string, transform: (T?) -> T?) -> (boolean, T?),
}
export type Effect = { ok: boolean, code: string, blockedBy: string? }
export type Guard<E> = {
	reserve: (Pair<E>) -> Effect,
	release: (Pair<E>) -> Effect,
	complete: (Pair<E>) -> Effect,
	denied: (code: string) -> boolean,
}
export type Config<E> = {
	tickets: Store<Ticket<E>>,
	pairs: Store<Pair<E>>,
	now: () -> number,
	project: (E) -> Search.Ticket,
	equal: (E, E) -> boolean,
	compatible: (E, E, number) -> boolean,
	eligible: (E, E) -> boolean,
	guard: Guard<E>?,
	create: (Pair<E>) -> Effect,
}
export type API<E> = {
	read enqueue: (E) -> Reply<E>,
	read get: (number, string) -> Reply<E>,
	read cancel: (number, string) -> Reply<E>,
	read claim: (string, { string }, number) -> Reply<E>,
	read repair: (string) -> Reply<E>,
}
function Pairing.new<E>(config: Config<E>): API<E>
	enqueue = function enqueue(entry: E): Reply<E>
	get = function get(actor: number, key: string): Reply<E>
	cancel = function cancel(actor: number, key: string): Reply<E>
	claim = function claim(id: string, ids: { string }, seed: number): Reply<E>
	repair = function repair(id: string): Reply<E>
```

## `core.match.rating`

[Source](../src/core/match/rating.luau)

```luau
export type Standing = { rating: number, games: number, wins: number, losses: number, draws: number }
export type Change = {
	before: Standing,
	after: Standing,
	delta: number,
	unclamped: number,
	clamped: boolean,
	factor: number,
	expected: number,
}
export type Config = {
	initial: number,
	floor: number,
	maximumGames: number,
	maximumFactor: number,
	factor: (standing: Standing) -> number,
}
function Rating.expected(first: number, second: number): number
function Rating.rules(config: Config)
	empty = function empty(): Standing
	read = function read(value: unknown): Standing?
	pair = function pair(first: Standing, second: Standing, winner: number?): { Change }
	expected = Rating.expected
```

## `core.match.regional-admission`

[Source](../src/core/match/regional-admission.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.match.regional-admission.Change` = `kernel.result.Result<State>`

```luau
export type Config = {
	read placeId: number,
	read capacity: number,
	read partyLimit: number,
	read idLimit: number,
	read reservationSeconds: number,
	read partySeconds: number,
	read reconnectSeconds: number,
	read allocationSeconds: number,
	read bootSeconds: number,
}
export type Ticket = { read userId: number, read characterId: string, read routeId: string, read fence: number }
export type Request = Ticket & { read matchmakingType: string, read partyId: string, read members: { number } }
export type Authority = { read sessionId: string?, read fence: number, read expiresAt: number }
export type Server = {
	read privateServerId: string,
	read jobId: string,
	read matchmakingType: string,
	read fence: number,
}
export type SlotState = "reserved" | "active" | "reconnect"
export type Slot = {
	state: SlotState,
	expiresAt: number,
	partyExpiresAt: number,
	partyId: string,
	roster: string,
	characterId: string?,
	routeId: string?,
	fence: number?,
	cancelled: boolean?,
	ownerFence: number?,
	ownerExpiresAt: number?,
}
export type Route = {
	placeId: number,
	allocationId: string?,
	allocationExpiry: number?,
	matchmakingType: string?,
	accessCode: string?,
	privateServerId: string?,
}
export type State = { capacity: number, revision: number, slots: { [string]: Slot }, route: Route }
export type Rules = {
	read empty: () -> State,
	read copy: Codec.Decoder<State>,
	read allocate: (State, Authority, matchmakingType: string, allocationId: string, now: number) -> Change,
	read open: (
		State,
		allocationId: string,
		accessCode: string,
		privateServerId: string,
		now: number
	) -> Change,
	read reserve: (State, Authority, request: Request, now: number) -> Change,
	read assign: (State, server: Server) -> Change,
	read claim: (State, Authority, server: Server, ticket: Ticket, now: number) -> Change,
	read restore: (State, Authority, server: Server, ticket: Ticket, now: number) -> Change,
	read renew: (State, Authority, server: Server, now: number) -> Change,
	read depart: (
		State,
		Authority,
		server: Server,
		ticket: Ticket,
		deliberate: boolean,
		now: number
	) -> Change,
	read cancel: (State, ticket: Ticket) -> Change,
	read reconnect: (State, Authority, server: Server, userId: number, now: number) -> Change,
	read ticketOf: (State, userId: number) -> Ticket?,
}
export type Records<R> = {
	read copy: Codec.Decoder<R>,
	read create: (allocationId: string) -> R,
	read view: (R) -> (State?, Authority),
	read install: (R, State) -> R,
}
export type Deps<R> = {
	read key: string,
	read store: Atomic.Writer,
	read records: Records<R>,
	read clock: () -> number,
	read id: () -> string,
	read reserveServer: () -> (string, string),
	read sleep: (number) -> (),
	read retrySeconds: number,
	read maxAttempts: number,
}
export type Grant<R> = { read record: R, read accessCode: string, read privateServerId: string }
export type Handle<R> = {
	read reserve: (Request) -> Result.Result<Grant<R>>,
	read assign: (Server) -> Result.Result<R>,
	read claim: (Ticket, Server) -> Result.Result<R>,
	read restore: (Ticket, Server) -> Result.Result<R>,
	read renew: (Server) -> Result.Result<R>,
	read depart: (Ticket, Server, deliberate: boolean) -> Result.Result<R>,
	read cancel: (Ticket) -> Result.Result<R>,
	read reconnect: (userId: number, Server) -> Result.Result<Ticket>,
}
function Admission.host<R>(rules: Rules, deps: Deps<R>): Handle<R>
	reserve = function reserve(request: Request): Result.Result<Grant<R>>
	assign = function(server: Server): Result.Result<R>
	claim = function(ticket: Ticket, server: Server): Result.Result<R>
	restore = function(ticket: Ticket, server: Server): Result.Result<R>
	renew = function(server: Server): Result.Result<R>
	depart = function(ticket: Ticket, server: Server, deliberate: boolean): Result.Result<R>
	cancel = function(ticket: Ticket): Result.Result<R>
	reconnect = function(userId: number, server: Server): Result.Result<Ticket>
function Admission.rules(config: Config): Rules
```

## `core.match.search`

[Source](../src/core/match/search.luau)

```luau
export type Ticket = { id: string, userId: number, rating: number, createdAt: number, expiresAt: number }
export type Config<Entry> = {
	maximumCandidates: number,
	initialWindow: number,
	step: number,
	interval: number,
	unrestrictedAfter: number,
	ticket: (entry: Entry) -> Ticket,
	samePool: (a: Entry, b: Entry) -> boolean,
}
function Search.rules<Entry>(config: Config<Entry>)
	active = function(entry: Entry, at: number): boolean
	window = function window(waited: number): number
	compatible = function compatible(a: Entry, b: Entry, at: number): boolean
	choose = function choose(origin: Entry, candidates: { Entry }, at: number, excluded: { [number]: boolean }): Entry?
```

## `core.match.turns`

[Source](../src/core/match/turns.luau)

```luau
export type Receipt = { actor: number, fingerprint: string, revision: number }
export type Record<S> = {
	id: string,
	players: { number },
	kind: string,
	revision: number,
	createdAt: number,
	updatedAt: number,
	deadline: number?,
	state: S,
	receipts: { [string]: Receipt },
}
export type Request = { id: string, revision: number, fingerprint: string }
export type Refusal = "REQUEST_REUSED" | "REVISION" | "CLOCK" | "TURN" | "ENDED" | "FORBIDDEN"
export type Admission =
	{ status: "admitted", at: number, seat: number }
	| { status: "applied" }
	| {
		status: "refused",
		reason: Refusal,
	}
export type Config = {
	deadlines: { [string]: number },
	clockSkew: number,
	maximumPlayers: number,
}
function Turns.rules(config: Config)
	deadline = function deadline(kind: string, now: number): number?
	new = function new<S>(id: string, players: { number }, kind: string, state: S, now: number): Record<S>
	admit = function admit<S>(
			record: Record<S>,
			actor: number,
			request: Request,
			now: number,
			turn: number?,
			anySeat: boolean
		): Admission
	commit = function commit<S>(
			record: Record<S>,
			actor: number,
			request: Request,
			state: S,
			at: number,
			ended: boolean
		): Record<S>
	expire = function expire<S>(
			record: Record<S>,
			now: number,
			timeout: (state: S, seat: number) -> S,
			turn: number?
		): Record<S>
seat = function seatOf<S>(record: Record<S>, actor: number): number?
```

## `core.motion.action`

[Source](../src/core/motion/action.luau)

```luau
export type Timing = { anticipation: number, contact: number, recovery: number, hold: boolean? }
export type Phase = "anticipation" | "hold" | "contact" | "recovery" | "done"
export type Marks = { contact: number, recovery: number?, ending: number }
function phase(timing: Timing, elapsed: number, confirmed: number?, refused: boolean?): Phase
function position(timing: Timing, elapsed: number, marks: Marks): (number, number)
```

## `core.motion.blend`

[Source](../src/core/motion/blend.luau)

```luau
export type Fade = { weights: { [string]: number } }
export type Track = {
	read clip: Pose.Clip,
	read position: number,
	read weight: number,
	read joints: { read [string]: boolean }?,
}
export type Layer = { read pose: Pose.Pose, read weight: number }
export type Request = { read base: { Track }, read overlays: { Track }?, read layers: { Layer }? }
function Blend.accumulate(layers: { Layer }): Pose.Pose
function Blend.approach(current: number, target: number, dt: number, seconds: number): number
function Blend.envelope(elapsed: number, attack: number, release: number): number
function Blend.fade(state: Fade, target: string, dt: number, seconds: number): { [string]: number }
function Blend.new(name: string): Fade
	weights = { [name] = 1 }
function Blend.ramp(current: number, target: number, dt: number, seconds: number): number
function Blend.smooth(u: number): number
function Blend.solve(request: Request): Pose.Transforms
```

## `core.motion`

[Source](../src/core/motion/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.motion.ActionTiming` = `core.motion.action.Timing`
- `core.motion.ActionPhase` = `core.motion.action.Phase`
- `core.motion.ActionMarks` = `core.motion.action.Marks`
- `core.motion.LocomotionGait` = `core.motion.locomotion.Gait`
- `core.motion.LocomotionConfig` = `core.motion.locomotion.Config`
- `core.motion.LocomotionSettle` = `core.motion.locomotion.Settle`
- `core.motion.BlendFade` = `core.motion.blend.Fade`
- `core.motion.BlendTrack` = `core.motion.blend.Track`
- `core.motion.BlendLayer` = `core.motion.blend.Layer`
- `core.motion.BlendRequest` = `core.motion.blend.Request`
- `core.motion.PoseVector` = `core.motion.pose.Vector`
- `core.motion.PoseMatrix` = `core.motion.pose.Matrix`
- `core.motion.PosePose` = `core.motion.pose.Pose`
- `core.motion.PoseTransforms` = `core.motion.pose.Transforms`
- `core.motion.PoseMotor` = `core.motion.pose.Motor`
- `core.motion.PoseRig` = `core.motion.pose.Rig`
- `core.motion.PoseFrame` = `core.motion.pose.Frame`
- `core.motion.PoseClip` = `core.motion.pose.Clip`
- `core.motion.PoseChain` = `core.motion.pose.Chain`
- `core.motion.PoseReach` = `core.motion.pose.Reach`

```luau
export type API = {
	read action: typeof(Action),
	read blend: typeof(Blend),
	read locomotion: typeof(Locomotion),
	read pose: typeof(Pose),
}
action = require("./motion/action")
blend = require("./motion/blend")
locomotion = require("./motion/locomotion")
pose = require("./motion/pose")
```

## `core.motion.locomotion`

[Source](../src/core/motion/locomotion.luau)

```luau
export type Gait = { name: string, speed: number }
export type Config = { gaits: { Gait }, settle: number }
export type Settle = { state: string?, since: number, last: number?, tally: { [string]: number } }
function classify(config: Config, speed: number): string
function new(config: Config): Settle
	state = nil
	since = 0
	last = nil
	tally = {}
function settle(config: Config, state: Settle, candidate: string, now: number): string
function step(config: Config, state: Settle, speed: number, now: number): string
```

## `core.motion.pose`

[Source](../src/core/motion/pose.luau)

```luau
export type Vector = { number }
export type Matrix = { number }
export type Pose = { [string]: { number } }
export type Transforms = { [string]: Matrix }
export type Motor = { read parent: string, read child: string, read c0: Matrix, read c1: Matrix }
export type Rig = { read root: string, read motors: { read [string]: Motor } }
export type Frame = { read time: number, read pose: Pose, read marker: string? }
export type Clip = { read frames: { Frame }, read easing: ("Linear" | "Cubic")?, read looped: boolean? }
export type Chain = { read first: string, read second: string, read last: string }
export type Reach = { read joints: Transforms, read frames: Transforms }
function Pose.duration(clip: Clip): number
function Pose.forward(rig: Rig, transforms: Transforms): Transforms
function identity(): Matrix
function interpolate(a: Matrix, b: Matrix, u: number): Matrix
function inverse(m: Matrix): Matrix
function Pose.joint(m: Matrix): { number }
function multiply(a: Matrix, b: Matrix): Matrix
function point(m: Matrix, v: Vector): Vector
function Pose.reach(rig: Rig, frames: Transforms, chain: Chain, target: Matrix, pole: Vector): (Reach?, string?)
	joints = {
				[chain.first] = between(parent, a, first),
				[chain.second] = between(first, b, second),
				[chain.last] = between(second, c, target),
			}
	frames = { [a.child] = first, [b.child] = second, [c.child] = table.clone(target) }
function Pose.sample(clip: Clip, at: number): Transforms
function Pose.transform(joint: { number }): Matrix
```

## `core.net`

[Source](../src/core/net/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.net.RateLimitConfig` = `core.net.rate-limit.Config`
- `core.net.RateLimitBucket` = `core.net.rate-limit.Bucket`
- `core.net.RateLimitKeyedState` = `core.net.rate-limit.KeyedState`
- `core.net.PayloadBounds` = `core.net.payload.Bounds`
- `core.net.PayloadArguments` = `core.net.payload.Arguments`
- `core.net.PayloadConfig` = `core.net.payload.Config`

```luau
export type API = {
	read rate_limit: typeof(RateLimit),
	read payload: typeof(Payload),
}
payload = require("./net/payload")
rate_limit = require("./net/rate-limit")
```

## `core.net.payload`

[Source](../src/core/net/payload.luau)

```luau
export type Bounds = { maxArguments: number, maxEntries: number, maxDepth: number, maxString: number, maxKey: number }
export type Arguments = { n: number, [number]: unknown }
export type Config = { bounds: Bounds, atom: ((unknown) -> boolean)? }
function create(config: Config)
	decode = function decode(...: unknown): Result.Result<Arguments>
```

## `core.net.rate-limit`

[Source](../src/core/net/rate-limit.luau)

```luau
export type Config = {
	capacity: number,
	refillPerSec: number,
}
export type Bucket = {
	tokens: number,
	lastRefill: number,
}
export type KeyedState = { [string]: Bucket }
consume = function rl_consume(state: KeyedState, key: string, cfg: Config, now: number, n: number?): (boolean, KeyedState)
newBucket = function rl_newBucket(cfg: Config, now: number): Bucket
tryConsume = function rl_tryConsume(bucket: Bucket, cfg: Config, now: number, n: number?): (boolean, Bucket)
	tokens = refilled - cost
	lastRefill = at
```

## `core.orders`

[Source](../src/core/orders/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.orders.PatronOrder` = `core.orders.patron.Order`
- `core.orders.PatronCatalog` = `core.orders.patron.Catalog`
- `core.orders.PatronState` = `core.orders.patron.State`
- `core.orders.PatronResult` = `core.orders.patron.Result`
- `core.orders.PatronConfig` = `core.orders.patron.Config`
- `core.orders.WorkPhase` = `core.orders.work.Phase`
- `core.orders.WorkWorkOrderStep` = `core.orders.work.WorkOrderStep`
- `core.orders.WorkWorkOrder` = `core.orders.work.WorkOrder`
- `core.orders.WorkState` = `core.orders.work.State`
- `core.orders.WorkCommandKind` = `core.orders.work.CommandKind`
- `core.orders.WorkCommand` = `core.orders.work.Command`
- `core.orders.WorkResult` = `core.orders.work.Result`

```luau
export type API = {
	read patron: typeof(Patron),
	read work: typeof(Work),
}
patron = require("./orders/patron")
work = require("./orders/work")
```

## `core.orders.patron`

[Source](../src/core/orders/patron.luau)

```luau
export type Order = {
	orderId: string,
	realmId: string,
	itemId: string,
	count: number,
	payout: number,
	label: string,
}
export type Catalog = {
	weeklyCoinCap: number,
	orders: { [string]: Order },
	ordered: { Order },
}
export type State = {
	schemaVersion: number,
	weekIndex: number,
	paidThisWeek: number,
	carry: number,
	receiptOrder: { { turnInId: string, payout: number } },
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	payout: number,
	consume: number,
	itemId: string?,
}
export type Config = {
	weekSec: number,
	weekAnchorSec: number,
	receiptWindow: number,
	maxId: number,
	maxOrders: number,
	maxCount: number,
	maxCoin: number,
	maxTime: number,
	realms: { [string]: boolean },
}
function System.patron(config: Config)
	catalog = function PatronOrderCore.catalog(value: unknown): (Catalog?, string?)
	emptyState = function PatronOrderCore.emptyState(): State
	projectState = function PatronOrderCore.projectState(value: unknown): State?
	weekOf = function PatronOrderCore.weekOf(atSec: number): number
	allowance = function PatronOrderCore.allowance(value: unknown, catalogValue: Catalog, atSec: number): number?
	turnIn = function PatronOrderCore.turnIn(previous: unknown, catalog: Catalog, turnInValue: unknown): Result
```

## `core.orders.work`

[Source](../src/core/orders/work.luau)

```luau
export type Phase = "unaccepted" | "accepted" | "completed"
export type WorkOrderStep = {
	id: string,
	tag: string,
	targetCount: number,
}
export type WorkOrder = {
	id: string,
	rewardId: string,
	repeatable: boolean,
	steps: { WorkOrderStep },
}
export type State = {
	lastClockSec: number,
	phase: Phase,
	stepProgress: { [string]: number },
	claimed: boolean,
	claims: { [string]: string },
}
export type CommandKind = "accept" | "progress" | "complete" | "claim"
export type Command = {
	kind: CommandKind,
	stepTag: string?,
	amount: number?,
	eventId: string?,
}
export type Result = {
	state: State,
	phase: Phase,
	accepted: boolean,
	progressed: boolean,
	completed: boolean,
	claimed: boolean,
	replayed: boolean,
	rewardId: string?,
	eventId: string?,
}
function WorkOrderCore.emptyState(): State
function WorkOrderCore.projectOrder(value: unknown): WorkOrder?
function WorkOrderCore.projectState(value: unknown, orderValue: unknown): State?
function WorkOrderCore.step(
	previousStateValue: unknown,
	orderValue: unknown,
	commandValue: unknown,
	nowSecValue: unknown
): Result?
```

## `core.persistence`

[Source](../src/core/persistence/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.persistence.ProfileSessionFlightKind` = `core.persistence.profile-session.FlightKind`
- `core.persistence.ProfileSessionState` = `core.persistence.profile-session.State`
- `core.persistence.ProfileSessionOutcome` = `core.persistence.profile-session.Outcome`
- `core.persistence.ProfileSessionConfig` = `core.persistence.profile-session.Config`
- `core.persistence.SessionLockLockState` = `core.persistence.session-lock.LockState`
- `core.persistence.SessionLockAcquireResult` = `core.persistence.session-lock.AcquireResult`
- `core.persistence.StoreHostOutcome` = `core.persistence.store-host.Outcome`
- `core.persistence.StoreHostDrainOutcome` = `core.persistence.store-host.DrainOutcome`
- `core.persistence.StoreHostOperation` = `core.persistence.store-host.Operation`
- `core.persistence.StoreHostObservation` = `core.persistence.store-host.Observation`
- `core.persistence.StoreHostObserver` = `core.persistence.store-host.Observer`
- `core.persistence.StoreHostBudgetKind` = `core.persistence.store-host.BudgetKind`
- `core.persistence.StoreHostQueuedWrite` = `core.persistence.store-host.QueuedWrite`
- `core.persistence.StoreHostCircuit` = `core.persistence.store-host.Circuit`
- `core.persistence.StoreHostRawStore` = `core.persistence.store-host.RawStore`
- `core.persistence.StoreHostRealDependencies` = `core.persistence.store-host.RealDependencies`
- `core.persistence.StoreHostMemoryStore` = `core.persistence.store-host.MemoryStore`
- `core.persistence.StoreHostTestOptions` = `core.persistence.store-host.TestOptions`
- `core.persistence.StoreHostStore` = `core.persistence.store-host.Store`
- `core.persistence.StoreHostConfig` = `core.persistence.store-host.Config`
- `core.persistence.RecordStoreAccepted` = `core.persistence.record-store.Accepted<R>`
- `core.persistence.RecordStoreRefused` = `core.persistence.record-store.Refused`
- `core.persistence.RecordStoreOutcome` = `core.persistence.record-store.Outcome<R>`
- `core.persistence.RecordStoreView` = `core.persistence.record-store.View`
- `core.persistence.RecordStoreConfig` = `core.persistence.record-store.Config<R>`
- `core.persistence.RecordStoreAPI` = `core.persistence.record-store.API<R>`
- `core.persistence.RecordStoreStore` = `core.persistence.record-store.Store`
- `core.persistence.RecordStoreStoreOutcome` = `core.persistence.record-store.StoreOutcome`
- `core.persistence.StoreHostRawKeyInfo` = `core.persistence.store-host.RawKeyInfo`
- `core.persistence.StoreHostRawTransform` = `core.persistence.store-host.RawTransform`

```luau
export type API = {
	read profile_session: typeof(ProfileSession),
	read session_lock: typeof(SessionLock),
	read store_host: typeof(StoreHost),
	read record_store: typeof(RecordStore),
}
profile_session = require("./persistence/profile-session")
record_store = require("./persistence/record-store")
session_lock = require("./persistence/session-lock")
store_host = require("./persistence/store-host")
```

## `core.persistence.profile-session`

[Source](../src/core/persistence/profile-session.luau)

```luau
export type FlightKind = "save" | "close" | "renewal"
export type State = {
	leaseExpiresAt: number,
	dirty: boolean,
	dirtyDueAt: number?,
	generation: number,
	inFlightGeneration: number?,
	inFlightKind: FlightKind?,
	closed: boolean,
	shutdownDueAt: number?,
	failed: boolean,
	leaseLost: boolean,
	released: boolean,
}
export type Outcome = { ok: boolean, reason: string?, generation: number?, kind: FlightKind? }
export type Config = {
	leaseSeconds: number,
	renewBeforeSeconds: number,
	coalesceSeconds: number,
	shutdownSeconds: number,
	ordinaryReason: string,
	immediateReasons: { [string]: boolean },
}
function Session.create(config: Config)
	open = function M.open(now: number)
	openAcquired = function M.openAcquired(now: number, persistedExpiry: number): (State?, string?)
	dirty = function M.dirty(s: State, now: number, reason: string): Outcome
	due = function M.due(s: State, now: number): boolean
	begin = function M.begin(s: State, now: number): Outcome
	finish = function M.finish(s: State, now: number, ok: boolean): Outcome
	close = function M.close(s: State, now: number): Outcome
```

## `core.persistence.record-store`

[Source](../src/core/persistence/record-store.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.persistence.record-store.StoreOutcome` = `kernel.result.Result<Atomic.Readback>`
- `core.persistence.record-store.Store` = `kernel.store.Port`

```luau
export type Accepted<R> = { ok: true, value: R, reason: string?, found: boolean? }
export type Refused = { ok: false, value: nil, reason: string?, found: boolean? }
export type Outcome<R> = Accepted<R> | Refused
export type View = { read partitionId: string, read subjectId: string, read revision: number }
export type Config<R> = {
	read codec: Atomic.Codec<R>,
	read empty: (string, string) -> (R?, string?),
	read view: (R) -> View,
	read withRevision: (R, number) -> R,
	read maxRevision: number,
}
export type API<R> = {
	read read: (Store, (string, string) -> string, string, string) -> Outcome<R>,
	read update: (Store, (string, string) -> string, unknown, unknown) -> Outcome<R>,
}
function configure<R>(config: Config<R>): API<R>
	read = function read(
			store: Store,
			keyFor: (string, string) -> string,
			partitionId: string,
			subjectId: string
		): Outcome<R>
	update = function update(
			store: Store,
			keyFor: (string, string) -> string,
			snapshot: unknown,
			desired: unknown
		): Outcome<R>
```

## `core.persistence.session-lock`

[Source](../src/core/persistence/session-lock.luau)

```luau
export type LockState = {
	sessionId: string?,

	lockExpiry: number,
}
export type AcquireResult = {
	granted: boolean,
	newState: LockState?,
	reason: string,
}
copy = function sl_copy(raw: unknown): LockState
isLocked = function sl_isLocked(state: LockState, sessionId: string, now: number): boolean
release = function sl_release(state: LockState, sessionId: string): LockState?
	sessionId = nil
	lockExpiry = 0
tryAcquire = function sl_tryAcquire(state: LockState, requesterId: string, now: number, ttl: number): AcquireResult
```

## `core.persistence.store-host`

[Source](../src/core/persistence/store-host.luau)

```luau
export type Outcome = { ok: boolean, value: unknown, reason: string? }
export type DrainOutcome = { ok: boolean, flushed: number, remaining: number, reason: string? }
export type Operation = "Get" | "Set" | "Update"
export type Observation = {
	store: string,
	operation: Operation,
	durationMs: number,
	budgetWaitMs: number,
	budgetSleeps: number,
	retries: number,
}
export type Observer = (Observation) -> ()
export type BudgetKind = "get" | "set" | "update"
export type QueuedWrite = { id: string, storeName: string, key: string, nextAttemptAt: number }
export type Circuit = {
	success: () -> (),
	failure: (number, unknown) -> (),
	canAttempt: (number) -> boolean,
	begin: (number) -> (),
	enqueue: (
		{ storeName: string, key: string, kind: "set" | "update", payload: unknown },
		number
	) -> (boolean, string?, QueuedWrite?),
	markFailure: (string, number, unknown) -> (),
	markSuccess: (string) -> (),
	hasQueued: (string, string) -> boolean,
	isReadOnly: () -> boolean,
	list: () -> { QueuedWrite },
}
export type RawKeyInfo = {
	read GetUserIds: (RawKeyInfo) -> { number },
	read GetMetadata: (RawKeyInfo) -> { [string]: unknown },
}
export type RawTransform = (unknown, RawKeyInfo?) -> (unknown, ...unknown)
export type RawStore = {
	GetAsync: (RawStore, string, unknown?) -> unknown,
	SetAsync: (RawStore, string, unknown, { number }?) -> (),
	UpdateAsync: (RawStore, string, RawTransform) -> ...unknown,
}
export type RealDependencies = {
	raw: RawStore,
	sleep: (number) -> (),
	jitter: () -> number,
	now: () -> number,
	clock: () -> number,
	requestBudget: ((BudgetKind) -> number)?,
	waitForBudget: ((BudgetKind) -> (boolean, number?))?,
	observer: (() -> Observer?)?,
	uncachedOptions: () -> unknown,
	validUncachedOptions: (unknown) -> boolean,
	userIdsOf: ((key: string, value: unknown) -> { number }?)?,
}
export type MemoryStore = {
	name: string,
	get: (string) -> unknown,
	set: (string, unknown) -> (),
	update: (string, (unknown) -> unknown) -> unknown,
}
export type TestOptions = { rerun: boolean?, fault: (() -> string?)? }
export type Store = {
	read name: string,
	read backend: "real" | "memory",
	read get: (string) -> unknown,
	read getOutcome: (string) -> Outcome,
	read getUncachedOutcome: (string) -> Outcome,
	read set: (string, unknown) -> Outcome,
	read update: (string, (unknown) -> unknown) -> unknown,
	read updateOutcome: (string, (unknown) -> unknown) -> Outcome,
	read flushQueuedWrites: () -> number,
	read hasPendingWrite: (string) -> boolean,
	read isReadOnly: () -> boolean,
	read readBudget: (() -> number)?,
	read writeBudget: (() -> number)?,
}
export type Config = {
	clock: () -> number,
	maxKeyBytes: number,
	maxAttempts: number,
	backoff: (number, number) -> number,
	retry: <T>(() -> (boolean, T), (number) -> (), () -> number) -> (boolean, T),
	warning: (string) -> (),
}
function StoreHost.create(config: Config)
	memory = function makeMemoryStore(store: MemoryStore, options: TestOptions?, observerOf: () -> Observer?): Store
	real = function makeRealStore(name: string, state: unknown, circuit: Circuit, dependencies: RealDependencies): Store
	drain = function drainQueuedWrites(
		flush: () -> number,
		remaining: () -> number,
		deadline: number,
		clock: () -> number,
		sleep: (number) -> ()
	): DrainOutcome
drain = function drainQueuedWrites(
	flush: () -> number,
	remaining: () -> number,
	deadline: number,
	clock: () -> number,
	sleep: (number) -> ()
): DrainOutcome
```

## `core.professions.crafting`

[Source](../src/core/professions/crafting.luau)

```luau
export type Plan = {
	ok: boolean,
	reason: string?,
	recipe: Recipe?,
	color: string?,
}
export type Outcome = {
	ok: boolean,
	reason: string?,
	state: State,
	inventory: Inventory,
	skillUp: boolean,
	color: string?,
	skill: number,
	quality: string?,
	produced: { itemId: string, quantity: number }?,
}
export type Config = {
	core: {
		read knows: (State, string) -> boolean,
		read skillOf: (State, string) -> number,
		read colorFor: (number, Types.Thresholds) -> string?,
		read rollSkillUp: (State, string, Types.Thresholds, number) -> (State, boolean, string?),
	},
	maxStack: number,
	recipes: {
		get: (unknown) -> Recipe?,
		isGear: (Recipe) -> boolean,
		rollQuality: (string?, number?) -> string,
		qualityItemId: (string, string) -> string,
	},
}
function System.create(config: Config)
	plan = function Crafting.plan(state: State, recipeId: unknown, inventory: Inventory, stations: { [string]: boolean }): Plan
	craft = function Crafting.craft(
			state: State,
			recipeId: unknown,
			inventory: Inventory,
			stations: { [string]: boolean },
			roll: number,
			qualityRoll: number?,
			maxInventoryEntries: number?
		): Outcome
```

## `core.professions.fishing`

[Source](../src/core/professions/fishing.luau)

```luau
export type Phase = "idle" | "waiting" | "bite"
export type Line = {
	phase: Phase,
	castAt: number,
	biteAt: number,
	missAt: number,
}
export type Catch = {
	ok: boolean,
	reason: string?,
	state: State,
	itemId: string?,
	isFish: boolean,
	skillUp: boolean,
	color: string?,
	skill: number,
}
export type Config = {
	core: {
		read knows: (State, string) -> boolean,
		read skillOf: (State, string) -> number,
		read colorFor: (number, Types.Thresholds) -> string?,
		read rollSkillUp: (State, string, Types.Thresholds, number) -> (State, boolean, string?),
	},
	professionId: string,
	waitMin: number,
	waitMax: number,
	biteWindow: number,
	fishTable: (string) -> { FishRow },
	junk: { FishRow },
}
function System.create(config: Config)
	idle = function Fishing.idle(): Line
	cast = function Fishing.cast(line: Line, state: State, now: number, waitRoll: number): (Line?, string?)
	observe = function Fishing.observe(line: Line, now: number): Line
	hook = function Fishing.hook(line: Line, now: number): (boolean, string)
	pick = function Fishing.pick(zoneId: string, skill: number, roll: number): FishRow?
	isJunk = function Fishing.isJunk(itemId: string): boolean
	reel = function Fishing.reel(state: State, zoneId: string, rng: () -> number): Catch
```

## `core.professions.gathering`

[Source](../src/core/professions/gathering.luau)

```luau
export type RealmId = string
export type SpaceKind = "pve" | "contested"
export type Phase = "ready" | "gathering"
export type Node = {
	id: string,
	materialId: string,
	spaceKind: SpaceKind,
	gatherDurationSec: number,
	respawnPeriodSec: number,
	baseYield: number,
}
export type State = {
	lastClockSec: number,
	phase: Phase,
	startedAtSec: number?,
	completesAtSec: number?,
	harvestedSlot: number?,
	claims: { [string]: number },
}
export type CommandKind = "start" | "interrupt" | "complete"
export type Command = {
	kind: CommandKind,
	eventId: string?,
	gatheringRealmId: RealmId?,
	populationMultiplier: number?,
}
export type Result = {
	state: State,
	phase: Phase,
	available: boolean,
	completed: boolean,
	interrupted: boolean,
	replayed: boolean,
	yieldAmount: number,
	materialId: string?,
	eventId: string?,
}
function System.create(config: {
	realms: { [string]: boolean },
	minYieldMultiplier: number,
	maxYieldMultiplier: number,
	resolveYield: (Node, unknown, unknown) -> number?,
})
	emptyState = function GatheringCore.emptyState(): State
	projectNode = function GatheringCore.projectNode(value: unknown): Node?
	computeYield = function GatheringCore.computeYield(
			nodeValue: unknown,
			gatheringRealmIdValue: unknown,
			populationMultiplierValue: unknown
		): number?
	step = function GatheringCore.step(
			previousStateValue: unknown,
			nodeValue: unknown,
			commandValue: unknown,
			nowSecValue: unknown
		): Result?
```

## `core.professions.harvest`

[Source](../src/core/professions/harvest.luau)

```luau
export type Yield = { itemId: string, quantity: number }
export type Outcome = {
	ok: boolean,
	reason: string?,
	state: State,
	yields: { Yield },
	skillUp: boolean,
	color: string?,
	skill: number,
}
export type Config = {
	core: {
		read profession: (unknown) -> Skills.Profession?,
		read knows: (State, string) -> boolean,
		read skillOf: (State, string) -> number,
		read colorFor: (number, Types.Thresholds) -> string?,
		read rollSkillUp: (State, string, Types.Thresholds, number) -> (State, boolean, string?),
	},
	skinningId: string,
}
function System.create(config: Config)
	canAttempt = function Gather.canAttempt(state: State, professionId: string, row: NodeKind | SkinRow): (boolean, string?)
	harvestNode = function Gather.harvestNode(state: State, nodeKind: NodeKind, rng: () -> number): Outcome
	skinCorpse = function Gather.skinCorpse(state: State, skinRow: SkinRow, rng: () -> number): Outcome
```

## `core.professions`

[Source](../src/core/professions/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.professions.CraftingPlan` = `core.professions.crafting.Plan`
- `core.professions.CraftingOutcome` = `core.professions.crafting.Outcome`
- `core.professions.CraftingConfig` = `core.professions.crafting.Config`
- `core.professions.FishingPhase` = `core.professions.fishing.Phase`
- `core.professions.FishingLine` = `core.professions.fishing.Line`
- `core.professions.FishingCatch` = `core.professions.fishing.Catch`
- `core.professions.FishingConfig` = `core.professions.fishing.Config`
- `core.professions.GatheringRealmId` = `core.professions.gathering.RealmId`
- `core.professions.GatheringSpaceKind` = `core.professions.gathering.SpaceKind`
- `core.professions.GatheringPhase` = `core.professions.gathering.Phase`
- `core.professions.GatheringNode` = `core.professions.gathering.Node`
- `core.professions.GatheringState` = `core.professions.gathering.State`
- `core.professions.GatheringCommandKind` = `core.professions.gathering.CommandKind`
- `core.professions.GatheringCommand` = `core.professions.gathering.Command`
- `core.professions.GatheringResult` = `core.professions.gathering.Result`
- `core.professions.HarvestYield` = `core.professions.harvest.Yield`
- `core.professions.HarvestOutcome` = `core.professions.harvest.Outcome`
- `core.professions.HarvestConfig` = `core.professions.harvest.Config`
- `core.professions.MilestonesReceipt` = `core.professions.milestones.Receipt`
- `core.professions.MilestonesDefinition` = `core.professions.milestones.Definition`
- `core.professions.MilestonesConfig` = `core.professions.milestones.Config`
- `core.professions.MilestonesState` = `core.professions.milestones.State`
- `core.professions.ProgressionTokens` = `core.professions.progression.Tokens`
- `core.professions.ProgressionWorkOrder` = `core.professions.progression.WorkOrder`
- `core.professions.ProgressionState` = `core.professions.progression.State`
- `core.professions.ProgressionConfig` = `core.professions.progression.Config`
- `core.professions.TokensTokens` = `core.professions.tokens.Tokens`
- `core.professions.TokensConfig` = `core.professions.tokens.Config`
- `core.professions.WorkOrdersPhase` = `core.orders.work.Phase`
- `core.professions.WorkOrdersWorkOrderStep` = `core.orders.work.WorkOrderStep`
- `core.professions.WorkOrdersWorkOrder` = `core.orders.work.WorkOrder`
- `core.professions.WorkOrdersState` = `core.orders.work.State`
- `core.professions.WorkOrdersCommandKind` = `core.orders.work.CommandKind`
- `core.professions.WorkOrdersCommand` = `core.orders.work.Command`
- `core.professions.WorkOrdersResult` = `core.orders.work.Result`
- `core.professions.SessionKind` = `core.professions.session.Kind`
- `core.professions.SessionSession` = `core.professions.session.Session`
- `core.professions.SessionSample` = `core.professions.session.Sample`
- `core.professions.SkillsKind` = `core.professions.skills.Kind`
- `core.professions.SkillsProfession` = `core.professions.skills.Profession`
- `core.professions.SkillsState` = `core.professions.skills.State`
- `core.professions.SkillsColor` = `core.professions.skills.Color`
- `core.professions.SkillsConfig` = `core.professions.skills.Config`
- `core.professions.TypesSustain` = `core.professions.types.Sustain`
- `core.professions.TypesReagent` = `core.professions.types.Reagent`
- `core.professions.TypesQuestInput` = `core.professions.types.QuestInput`
- `core.professions.TypesThresholds` = `core.professions.types.Thresholds`
- `core.professions.TypesSource` = `core.professions.types.Source`
- `core.professions.TypesDescriptor` = `core.professions.types.Descriptor`
- `core.professions.TypesRecipe` = `core.professions.types.Recipe`
- `core.professions.TypesExtra` = `core.professions.types.Extra`
- `core.professions.TypesNodeKind` = `core.professions.types.NodeKind`
- `core.professions.TypesSkinRow` = `core.professions.types.SkinRow`
- `core.professions.TypesFishRow` = `core.professions.types.FishRow`

```luau
export type API = {
	read crafting: typeof(Crafting),
	read fishing: typeof(Fishing),
	read gathering: typeof(Gathering),
	read harvest: typeof(Harvest),
	read milestones: typeof(Milestones),
	read progression: typeof(Progression),
	read session: typeof(Session),
	read skills: typeof(Skills),
	read tokens: typeof(Tokens),
	read types: typeof(Types),
	read workOrders: typeof(WorkOrders),
}
crafting = require("./professions/crafting")
fishing = require("./professions/fishing")
gathering = require("./professions/gathering")
harvest = require("./professions/harvest")
milestones = require("./professions/milestones")
progression = require("./professions/progression")
session = require("./professions/session")
skills = require("./professions/skills")
tokens = require("./professions/tokens")
types = require("./professions/types")
workOrders = require("./orders/work")
```

## `core.professions.milestones`

[Source](../src/core/professions/milestones.luau)

```luau
export type Receipt = { characterId: string, transactionId: string, eventKind: string }
export type Definition = { transactionId: string, eventKind: string }
export type Config = { [string]: Definition }
export type State = { [string]: Receipt }
function Milestones.create(config: Config)
	receipt = function receipt(characterId: string, name: string): Receipt
	normalize = function normalize(raw: unknown, characterId: unknown): State?
```

## `core.professions.progression`

[Source](../src/core/professions/progression.luau)

```luau
export type Tokens = { craft: string, equip: string, order: string }
export type WorkOrder = { orderId: string, capabilityRank: number, state: WorkOrders.State }
export type State = {
	revision: number,
	gatherSlots: { [string]: number },
	milestones: Milestones.State,
	tokens: Tokens,
	workOrder: WorkOrder,
}
export type Config = {
	nodeIds: { [string]: boolean },
	milestones: Milestones.Config,
	orders: { [string]: WorkOrders.WorkOrder },
	maxTokenLength: number,
}
MAX_INTEGER = 9007199254740991
function Progression.create(config: Config)
	default = function default(): State
	normalize = function normalize(raw: unknown, characterId: unknown): (State?, string?)
	tokens = function projectTokens(raw: unknown): (Tokens?, string?)
	milestone = milestones.receipt
```

## `core.professions.session`

[Source](../src/core/professions/session.luau)

```luau
export type Kind = "gather" | "skin" | "craft" | "fish"
export type Session = {
	kind: Kind,
	key: string,
	startedAt: number,
	endsAt: number,
	startX: number,
	startZ: number,
	startHealth: number,
}
export type Sample = {
	now: number,
	x: number,
	z: number,
	health: number,
	alive: boolean,
	inCombat: boolean,
	arrivalProtected: boolean?,
}
function System.create(config: { moveTolerance: number, blocked: (Kind, Sample) -> string? })
	begin = function Session.begin(kind: Kind, key: string, durationSec: number, sample: Sample): (Session?, string?)
	check = function Session.check(session: Session, sample: Sample): (string, string?)
```

## `core.professions.skills`

[Source](../src/core/professions/skills.luau)

```luau
export type Kind = "gathering" | "primary_craft" | "secondary"
export type Profession = {
	id: string,
	name: string,
	kind: Kind,
	primary: boolean,
	order: number,
}
export type State = {
	skills: { [string]: number },
	recipes: { [string]: boolean },
	questInputs: { [string]: boolean }?,
}
export type Color = "orange" | "yellow" | "green" | "grey"
export type Config = {
	catalogue: { Profession },
	skillCap: number,
	primarySlots: number,
	startSkill: number,
	skillUpChance: { [string]: number },
	questInputs: (unknown) -> { [string]: boolean }?,
	recipes: {
		read get: (unknown) -> Recipe?,
		read forProfession: (string) -> { read [number]: Recipe },
		read forRecipeItem: (unknown) -> Recipe?,
	},
}
function Skills.create(config: Config)
	profession = function Core.profession(id: unknown): Profession?
	default = function Core.default(): State
	normalize = function Core.normalize(raw: unknown): State
	copy = function Core.copy(state: State): State
	knows = function Core.knows(state: State, professionId: string): boolean
	skillOf = function Core.skillOf(state: State, professionId: string): number
	primaryCount = function Core.primaryCount(state: State): number
	primarySlotsFree = function Core.primarySlotsFree(state: State): number
	canLearn = function Core.canLearn(state: State, professionId: unknown): (boolean, string?)
	learn = function Core.learn(state: State, professionId: unknown): (State?, string?)
	unlearn = function Core.unlearn(state: State, professionId: unknown): (State?, string?)
	skillUpChance = function Core.skillUpChance(color: Color?): number
	rollSkillUp = function Core.rollSkillUp(
			state: State,
			professionId: string,
			thresholds: Thresholds,
			roll: number
		): (State, boolean, Color?)
	knownRecipes = function Core.knownRecipes(state: State, professionId: string): { Recipe }
	canLearnRecipe = function Core.canLearnRecipe(state: State, recipeId: unknown, via: "trainer" | "item"): (boolean, string?)
	learnRecipe = function Core.learnRecipe(state: State, recipeId: unknown, via: "trainer" | "item"): (State?, string?)
	learnFromItem = function Core.learnFromItem(state: State, itemId: unknown): (State?, string?, Recipe?)
	trainerRoster = function Core.trainerRoster(
			state: State,
			professionId: string
		): { { recipe: Recipe, status: string, cost: number } }
	sameState = function Core.sameState(left: State, right: State): boolean
	freezeState = function Core.freezeState(state: State): State
```

## `core.professions.tokens`

[Source](../src/core/professions/tokens.luau)

```luau
export type Tokens = { [string]: string }
export type Config = { names: { string }, maxLength: number }
function Tokens.create(config: Config)
	normalize = function normalize(raw: unknown, allowEmpty: boolean?): Tokens?
	matches = function matches(raw: unknown, name: string, supplied: unknown): boolean
```

## `core.professions.types`

[Source](../src/core/professions/types.luau)

```luau
export type Sustain = {
	read resource: "hp" | "mana" | "none",
	read verb: string,
	read durationSec: number,
	read fractionPerSec: number,
	read combat: boolean?,
	read buff: { slot: "food" | "elixir", durationSec: number, stats: { [string]: number } }?,
}
export type Reagent = { read itemId: string, read quantity: number }
export type QuestInput = { read questId: string, read objectiveId: string, read itemId: string, read quantity: number }
export type Thresholds = { read orange: number, read yellow: number, read green: number, read grey: number }
export type Source = string
export type Descriptor = {
	read kind: "gear" | "consumable" | "material",
	read name: string,
	read lore: string,
	read rarity: string,
	read slot: string?,
	read armorFamily: string?,
	read weaponFamily: string?,
	read handTopology: string?,
	read levelReq: number,
	read ladderSource: string?,
	read stack: number?,
	read sustain: Sustain?,
}
export type Recipe = {
	read id: string,
	read realmId: string?,
	read profession: string,
	read slug: string,
	read name: string,
	read requiredSkill: number,
	read thresholds: Thresholds,
	read reagents: { Reagent },
	read output: Reagent,
	read source: Source,
	read rung: string,
	read station: string?,
	read recipeItemId: string?,
	read trainerCost: number?,
	read vendor: { price: number, stock: number }?,
	read dropBosses: { string }?,
	read dropChance: number?,
	read item: Descriptor,
	read questInputs: { QuestInput }?,
}
export type Extra = { itemId: string, chance: number, quantity: number }
export type NodeKind = {
	id: string,
	profession: string,
	name: string,
	itemId: string,
	requiredSkill: number,
	thresholds: Thresholds,
	minYield: number,
	maxYield: number,
	gatherSec: number,
	respawnSec: number,
	extras: { Extra },
}
export type SkinRow = {
	mobId: string,
	itemId: string,
	requiredSkill: number,
	thresholds: Thresholds,
	minYield: number,
	maxYield: number,
	skinSec: number,
	extras: { Extra },
}
export type FishRow = {
	itemId: string,
	weight: number,
	requiredSkill: number,
	thresholds: Thresholds,
}
```

## `core.progression.actionbar`

[Source](../src/core/progression/actionbar.luau)

```luau
export type State = { custom: boolean, level: number, slots: { [string]: string } }
export type Context = {
	authored: { [number]: string },
	owned: { [string]: boolean },
	required: { [string]: number },
	level: number,
	carried: { [string]: boolean }?,
}
export type Layout = { [number]: string }
export type Intent = {
	op: string?,
	slot: number?,
	from: number?,
	actionId: string?,
}
export type Config = { barSize: number, barCount: number, maxActionId: number, maxLevel: number, itemPrefix: string }
function System.actionbar(config: Config)
	BAR_SIZE = BAR_SIZE
	BAR_COUNT = BAR_COUNT
	SLOT_COUNT = SLOT_COUNT
	MAX_WIRE_BYTES = MAX_WIRE_BYTES
	itemId = function itemId(actionId: string): string?
	itemAction = function itemAction(id: string): string
	default = function default(): State
	copy = function copy(state: State): State
	contextFor = function contextFor(loadout: unknown, level: unknown, items: { [string]: boolean }?): Context
	effective = function effective(state: unknown, ctx: Context): Layout
	normalize = function normalize(raw: unknown, ctx: Context): State
	project = function project(raw: unknown): State?
	assign = function assign(state: unknown, ctx: Context, slot: unknown, abilityId: unknown): (State?, string?)
	swap = function swap(state: unknown, ctx: Context, first: unknown, second: unknown): (State?, string?)
	clear = function clear(state: unknown, ctx: Context, slot: unknown): (State?, string?)
	apply = function apply(state: unknown, ctx: Context, intent: unknown): (State?, string?)
	placed = function placed(layout: Layout, abilityId: string): number?
	encodeWire = function encodeWire(layout: Layout): string
	decodeWire = function decodeWire(wire: unknown, ctx: Context): Layout?
	slotFor = function slotFor(position: unknown, layer: unknown): number?
	resolvePress = function resolvePress(layout: Layout, position: unknown, layer: unknown): string?
	layerEntries = function layerEntries(
			layout: Layout,
			layer: unknown
		): { { position: number, slot: number, actionId: string } }
```

## `core.progression.consumables`

[Source](../src/core/progression/consumables.luau)

```luau
export type Buff = { read slot: "food" | "elixir", read durationSec: number, read stats: { [string]: number } }
export type Item = {
	read resource: "hp" | "mana" | "none",
	read verb: string,
	read durationSec: number,
	read fractionPerSec: number,
	read combat: boolean?,
	read buff: Buff?,
}
export type Channel = { itemId: string, startedAt: number, tickedAt: number, endsAt: number, x: number, z: number }
export type ActiveBuff = { itemId: string, endsAt: number, stats: { [string]: number } }
export type State = {
	serial: number,
	cue: string,
	hp: Channel?,
	mana: Channel?,
	hpGained: number?,
	manaGained: number?,
	food: ActiveBuff?,
	elixir: ActiveBuff?,
}
export type Actor = {
	id: string,
	classId: string?,
	hp: number,
	maxHp: number?,
	mana: number?,
	maxMana: number?,
	pos: { x: number, y: number?, z: number },
	sustenance: State?,
	sustenanceGeneration: number?,
	fights: { [string]: number }?,
	pendingControl: unknown?,
	gcdRemainingSec: number?,
	crowdControls: { [string]: { remainingSec: number, totalSec: number? } }?,
}
export type ActorView = {
	read id: string,
	read classId: string?,
	read hp: number,
	read maxHp: number?,
	read mana: number?,
	read maxMana: number?,
	read pos: { read x: number, read y: number?, read z: number },
	read sustenance: State?,
	read sustenanceGeneration: number?,
	read fights: { read [string]: number }?,
	read pendingControl: unknown?,
	read gcdRemainingSec: number?,
	read crowdControls: { read [string]: { read remainingSec: number, read totalSec: number? } }?,
}
export type Mob = { read hp: number, read targetActorId: string?, read threat: { read [string]: number }? }
export type Config = {
	maxBuffStat: number,
	maxBuffSeconds: number,
	movementToleranceSquared: number,
	drinksMana: (ActorView) -> boolean,
	consumedCue: string,
	channelCue: string,
	finishedCue: string,
	interruptedCue: (string) -> string,
}
function Consumables.create(config: Config)
	register = function Core.register(itemId: unknown, raw: unknown): boolean
	registerAll = function Core.registerAll(map: unknown): number
	item = function Core.item(itemId: unknown): Item?
	copy = function Core.copy(state: State?): State
	eligibility = function Core.eligibility(actor: ActorView?, mobs: { read [string]: Mob }?, item: Item?): string?
	begin = function Core.begin(
			state: State?,
			actor: ActorView,
			mobs: { read [string]: Mob }?,
			itemId: unknown,
			rawSerial: unknown,
			rawNow: unknown
		): (State?, string?)
	interrupt = function Core.interrupt(state: State?, reason: string): State?
	interruptActor = function Core.interruptActor(actor: { sustenanceGeneration: number?, sustenance: State? }, reason: string)
	activeStats = function Core.activeStats(state: State?, now: number): { [string]: number }
	advance = function Core.advance(
			state: State?,
			actor: ActorView,
			mobs: { read [string]: Mob }?,
			now: number
		): (State?, number, number)
```

## `core.progression.fingerprinted-transactions`

[Source](../src/core/progression/fingerprinted-transactions.luau)

```luau
export type Bounds = { maxDepth: number, maxEntries: number, maxBytes: number }
export type Receipts = { [string]: string }
export type Result<T> = { state: T, outcome: "committed" | "replayed" | "rejected", reason: string? }
export type ReceiptCodec<R> = { fingerprint: (R) -> string?, create: (string) -> R }
export type ReceiptConfig<T, R> = {
	maxTransactionId: number?,
	maxRecords: number?,
	bounds: Bounds?,
	fingerprint: ((unknown) -> (string?, string?))?,
	copy: (T) -> T,
	receipts: (T) -> { [string]: R },
	withReceipts: (T, { [string]: R }) -> T,
}
export type Config<T> = ReceiptConfig<T, string>
function create<T>(config: Config<T>)
function createWithReceipts<T, R>(config: ReceiptConfig<T, R>, codec: ReceiptCodec<R>)
	commit = function commit(profile: T, transactionId: string, payload: unknown, effect: (T) -> (T?, string?)): Result<T>
function fingerprint(payload: unknown, bounds: Bounds): (string?, string?)
```

## `core.progression.grants`

[Source](../src/core/progression/grants.luau)

```luau
export type Grant = {
	abilityId: string,
	level: number,
}
export type GrantIndex = { [string]: number }
export type ProductionRegistry = { [string]: { Grant } }
export type ProductionRegistryResult = {
	ok: boolean,
	registry: ProductionRegistry?,
	problems: { string },
}
export type Config = { slotCount: number, maxLevel: number, kits: ProductionRegistry }
export type Lesson = { read abilityId: string, read requiredLevel: number }
function System.grants(config: Config)
	SLOT_COUNT = SLOT_COUNT
	MAX_LEVEL = MAX_LEVEL
	CLASS_KITS = CLASS_KITS
	forClass = function forClass(classId: string): { Grant }?
	indexOf = function indexOf(grants: { Grant }): GrantIndex
	gateFor = function gateFor(index: GrantIndex, abilityId: string): number?
	isGranted = function isGranted(index: GrantIndex, abilityId: string, level: number): boolean
	grantedIds = function grantedIds(grants: { Grant }, level: number): { string }
	problemsFor = function problemsFor(grants: { Grant }, curve: string): { string }
	problemsForClassSchema = function problemsForClassSchema(grants: { Grant }): { string }
	compileProductionRegistry = function compileProductionRegistry(
			authoritiesValue: unknown,
			expectedClassIds: { string }
		): ProductionRegistryResult
function System.trainedKit(roster: { read [number]: Lesson }, level: number): ({ string }, { [string]: number })
```

## `core.progression.hearth-host`

[Source](../src/core/progression/hearth-host.luau)

```luau
export type Point = { x: number, y: number, z: number }
export type Anchor<F> = { position: Point, frame: F }
export type Observation = { position: Point?, alive: boolean, inCombat: boolean }
export type Status = { bindName: string?, bindZoneId: string?, hearthReadyAt: number, returning: boolean }
export type Rules = {
	read destination: (zoneId: unknown, npcId: unknown) -> Hearth.Destination?,
	read homeZone: (faction: unknown) -> string?,
	read normalize: (raw: unknown) -> Hearth.State,
	read bind: (
		state: unknown,
		zoneId: unknown,
		npcId: unknown,
		distance: unknown,
		alive: boolean
	) -> (Hearth.BoundState?, string?),
	read hearth: (state: unknown, now: unknown, alive: boolean, inCombat: boolean) -> (Hearth.BoundState?, string?),
	read arrived: (state: unknown) -> Hearth.State,
}
export type Dependencies<P, C, R, B, F, S> = {
	rules: Rules,
	present: (P) -> boolean,
	context: (P) -> C?,
	record: (C) -> R?,
	body: (P) -> B?,
	admit: (R) -> string?,
	travel: (R) -> unknown,
	withTravel: (R, unknown) -> R,
	faction: (R) -> unknown,
	update: (C, (R) -> R) -> (),
	save: (C) -> boolean,
	zoneId: () -> string,
	observe: (P, B, zoneId: string) -> Observation?,
	restriction: ((P, zoneId: string) -> string?)?,
	departsFrom: ((zoneId: string) -> boolean)?,
	anchor: (zoneId: string, npcId: string) -> Anchor<F>?,
	place: (B, F) -> (),
	depart: (P, zoneId: string) -> boolean,
	clock: () -> number,
	resumes: ((departed: C, current: C, snapshot: S) -> boolean)?,
	notify: ((P, accepted: boolean, reason: string, remainingSec: number) -> ())?,
}
export type Host<P, S> = {
	read bind: (P, npcId: unknown) -> (boolean, string),
	read hearth: (P) -> (boolean, string),
	read resume: (P) -> (boolean, string),
	read status: (P) -> Status,
	read recover: (P, snapshot: S?) -> (),
	read forget: (P) -> (),
}
function System.debounce<P>(intervalSec: number): (subject: P, now: number) -> boolean
function System.new<P, C, R, B, F, S>(deps: Dependencies<P, C, R, B, F, S>): Host<P, S>
	bind = function(subject: P, npcId: unknown): (boolean, string)
	hearth = function(subject: P): (boolean, string)
	resume = function(subject: P): (boolean, string)
	status = function status(subject: P): Status
	recover = function recover(subject: P, snapshot: S?)
	forget = function(subject: P)
```

## `core.progression.hearth`

[Source](../src/core/progression/hearth.luau)

```luau
export type Destination = { npcId: string, name: string }
export type Bind = { zoneId: string, npcId: string }
export type State = { bind: Bind?, hearthReadyAt: number, returningTo: Bind? }
export type BoundState = { bind: Bind, hearthReadyAt: number, returningTo: Bind? }
export type Config = {
	destinations: { [string]: { Destination } },
	homeZones: { [string]: string },
	cooldownSec: number,
	bindRange: number,
}
function System.hearth(config: Config)
	destination = function Core.destination(zoneId: unknown, npcId: unknown): Destination?
	homeZone = function Core.homeZone(faction: unknown): string?
	normalize = function Core.normalize(raw: unknown): State
	bind = function Core.bind(
			state: unknown,
			zoneId: unknown,
			npcId: unknown,
			distance: unknown,
			alive: boolean
		): (BoundState?, string?)
	hearth = function Core.hearth(state: unknown, now: unknown, alive: boolean, inCombat: boolean): (BoundState?, string?)
	arrived = function Core.arrived(state: unknown): State
```

## `core.progression`

[Source](../src/core/progression/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.progression.ActionbarState` = `core.progression.actionbar.State`
- `core.progression.ActionbarContext` = `core.progression.actionbar.Context`
- `core.progression.ActionbarLayout` = `core.progression.actionbar.Layout`
- `core.progression.ActionbarIntent` = `core.progression.actionbar.Intent`
- `core.progression.ActionbarConfig` = `core.progression.actionbar.Config`
- `core.progression.ConsumablesBuff` = `core.progression.consumables.Buff`
- `core.progression.ConsumablesItem` = `core.progression.consumables.Item`
- `core.progression.ConsumablesChannel` = `core.progression.consumables.Channel`
- `core.progression.ConsumablesActiveBuff` = `core.progression.consumables.ActiveBuff`
- `core.progression.ConsumablesState` = `core.progression.consumables.State`
- `core.progression.ConsumablesActor` = `core.progression.consumables.Actor`
- `core.progression.ConsumablesActorView` = `core.progression.consumables.ActorView`
- `core.progression.ConsumablesMob` = `core.progression.consumables.Mob`
- `core.progression.ConsumablesConfig` = `core.progression.consumables.Config`
- `core.progression.GrantsGrant` = `core.progression.grants.Grant`
- `core.progression.GrantsGrantIndex` = `core.progression.grants.GrantIndex`
- `core.progression.GrantsProductionRegistry` = `core.progression.grants.ProductionRegistry`
- `core.progression.GrantsProductionRegistryResult` = `core.progression.grants.ProductionRegistryResult`
- `core.progression.GrantsConfig` = `core.progression.grants.Config`
- `core.progression.FingerprintedTransactionsBounds` = `core.progression.fingerprinted-transactions.Bounds`
- `core.progression.FingerprintedTransactionsReceipts` = `core.progression.fingerprinted-transactions.Receipts`
- `core.progression.FingerprintedTransactionsResult` = `core.progression.fingerprinted-transactions.Result<T>`
- `core.progression.FingerprintedTransactionsConfig` = `core.progression.fingerprinted-transactions.Config<T>`
- `core.progression.HearthDestination` = `core.progression.hearth.Destination`
- `core.progression.HearthBind` = `core.progression.hearth.Bind`
- `core.progression.HearthState` = `core.progression.hearth.State`
- `core.progression.HearthBoundState` = `core.progression.hearth.BoundState`
- `core.progression.HearthConfig` = `core.progression.hearth.Config`
- `core.progression.HearthHostPoint` = `core.progression.hearth-host.Point`
- `core.progression.HearthHostAnchor` = `core.progression.hearth-host.Anchor<F>`
- `core.progression.HearthHostObservation` = `core.progression.hearth-host.Observation`
- `core.progression.HearthHostStatus` = `core.progression.hearth-host.Status`
- `core.progression.HearthHostRules` = `core.progression.hearth-host.Rules`
- `core.progression.HearthHostDependencies` = `core.progression.hearth-host.Dependencies<P, C, R, B, F, S>`
- `core.progression.HearthHostHost` = `core.progression.hearth-host.Host<P, S>`
- `core.progression.LevelsCurveRow` = `core.progression.levels.CurveRow`
- `core.progression.LevelsCurve` = `core.progression.levels.Curve`
- `core.progression.LevelsConfig` = `core.progression.levels.Config`
- `core.progression.LevelsProgression` = `core.progression.levels.Progression`
- `core.progression.LevelsSnapshot` = `core.progression.levels.Snapshot`
- `core.progression.LevelsRewardProjection` = `core.progression.levels.RewardProjection`
- `core.progression.RecoveryPoint` = `core.progression.recovery.Point`
- `core.progression.RecoveryCost` = `core.progression.recovery.Cost`
- `core.progression.RecoveryDeath` = `core.progression.recovery.Death`
- `core.progression.RecoveryPosition` = `core.progression.recovery.Position<Travel>`
- `core.progression.RecoveryAnchoredPosition` = `core.progression.recovery.AnchoredPosition`
- `core.progression.RecoveryConfig` = `core.progression.recovery.Config`
- `core.progression.ReputationEventKind` = `core.progression.reputation.EventKind`
- `core.progression.ReputationEvent` = `core.progression.reputation.Event`
- `core.progression.ReputationState` = `core.progression.reputation.State`
- `core.progression.ReputationApplyResult` = `core.progression.reputation.ApplyResult`
- `core.progression.ReputationLadder` = `core.progression.reputation.Ladder`
- `core.progression.ReputationStanding` = `core.progression.reputation.Standing`
- `core.progression.ReputationConfig` = `core.progression.reputation.Config`
- `core.progression.SeasonEvent` = `core.progression.season.Event`
- `core.progression.SeasonState` = `core.progression.season.State`
- `core.progression.SeasonResult` = `core.progression.season.Result`
- `core.progression.SeasonPlaySource` = `core.progression.season.PlaySource`
- `core.progression.SeasonObjective` = `core.progression.season.Objective`
- `core.progression.SeasonReward` = `core.progression.season.Reward`
- `core.progression.SeasonAuthoredDefinition` = `core.progression.season.AuthoredDefinition`
- `core.progression.SeasonDefinition` = `core.progression.season.Definition`
- `core.progression.SeasonProjectionObjective` = `core.progression.season.ProjectionObjective`
- `core.progression.SeasonProjection` = `core.progression.season.Projection`
- `core.progression.SeasonConfig` = `core.progression.season.Config`
- `core.progression.SettlementRewardReceipt` = `core.progression.settlement.RewardReceipt<Q>`
- `core.progression.SettlementRewardHistory` = `core.progression.settlement.RewardHistory<Q>`
- `core.progression.SettlementRewardRequest` = `core.progression.settlement.RewardRequest`
- `core.progression.SettlementRewardGrant` = `core.progression.settlement.RewardGrant<Q>`
- `core.progression.SettlementRewardApplied` = `core.progression.settlement.RewardApplied<S, Q>`
- `core.progression.SettlementRewardRejected` = `core.progression.settlement.RewardRejected<S, Q>`
- `core.progression.SettlementRewardResult` = `core.progression.settlement.RewardResult<S, Q>`
- `core.progression.SettlementGrantResult` = `core.progression.settlement.GrantResult<S>`
- `core.progression.SettlementQueueNotice` = `core.progression.settlement.QueueNotice`
- `core.progression.SettlementQueueConfig` = `core.progression.settlement.QueueConfig<M, R, P>`
- `core.progression.SettlementConfig` = `core.progression.settlement.Config<P, S, C, Q>`
- `core.progression.StandingCreditOutcome` = `core.progression.standing-credit.Outcome`
- `core.progression.StandingCreditConfig` = `core.progression.standing-credit.Config`
- `core.progression.TalentRanksLoadout` = `core.progression.talent-ranks.Loadout`
- `core.progression.TalentRanksResult` = `core.progression.talent-ranks.Result`
- `core.progression.TalentRanksNode` = `core.progression.talent-ranks.Node`
- `core.progression.TalentRanksTier` = `core.progression.talent-ranks.Tier`
- `core.progression.TalentRanksLine` = `core.progression.talent-ranks.Line`
- `core.progression.TalentRanksSpec` = `core.progression.talent-ranks.Spec`
- `core.progression.TalentRanksBucket` = `core.progression.talent-ranks.Bucket`
- `core.progression.TalentRanksRoleReason` = `core.progression.talent-ranks.RoleReason`
- `core.progression.TalentsState` = `core.progression.talents.State`
- `core.progression.TalentsLoadout` = `core.progression.talents.Loadout`
- `core.progression.TalentsIntent` = `core.progression.talents.Intent`
- `core.progression.TalentsResult` = `core.progression.talents.Result`
- `core.progression.TrackingConfig` = `core.progression.tracking.Config`
- `core.progression.TransactionsCollectionSet` = `core.progression.transactions.CollectionSet`
- `core.progression.TransactionsOutcome` = `core.progression.transactions.Outcome`
- `core.progression.TransactionsResult` = `core.progression.transactions.Result<T>`
- `core.progression.TransactionsConfig` = `core.progression.transactions.Config<T>`

```luau
export type API = {
	read actionbar: typeof(Actionbar),
	read consumables: typeof(Consumables),
	read grants: typeof(Grants),
	read fingerprinted_transactions: typeof(FingerprintedTransactions),
	read hearth: typeof(Hearth),
	read hearth_host: typeof(HearthHost),
	read levels: typeof(Levels),
	read recovery: typeof(Recovery),
	read reputation: typeof(Reputation),
	read season: typeof(Season),
	read settlement: typeof(Settlement),
	read standing_credit: typeof(StandingCredit),
	read talent_ranks: typeof(TalentRanks),
	read talents: typeof(Talents),
	read tracking: typeof(Tracking),
	read transactions: typeof(Transactions),
}
actionbar = require("./progression/actionbar")
consumables = require("./progression/consumables")
fingerprinted_transactions = require("./progression/fingerprinted-transactions")
grants = require("./progression/grants")
hearth = require("./progression/hearth")
hearth_host = require("./progression/hearth-host")
levels = require("./progression/levels")
recovery = require("./progression/recovery")
reputation = require("./progression/reputation")
season = require("./progression/season")
settlement = require("./progression/settlement")
standing_credit = require("./progression/standing-credit")
talent_ranks = require("./progression/talent-ranks")
talents = require("./progression/talents")
tracking = require("./progression/tracking")
transactions = require("./progression/transactions")
```

## `core.progression.levels`

[Source](../src/core/progression/levels.luau)

```luau
export type CurveRow = { level: number, totalXp: number }
export type Curve = { id: string, maxLevel: number, rows: { CurveRow } }
export type Config = { curve: unknown, curveId: string, maxLevel: number }
export type Progression = {
	read xp: number?,
	read level: number?,
}
export type Snapshot = {
	level: number,
	experience: number,
}
export type RewardProjection = {
	previousLevel: number,
	currentLevel: number,
	leveledUp: boolean,
}
function System.levels(config: Config)
	levelForXp = function levelForXp(xp: number): number
	xpForLevel = function thresholdForLevel(level: number): number
	resolveLevel = function resolveLevel(rows: { CurveRow }, maxLevel: number, xp: number): number
	validateCurve = function validateCurve(candidate: unknown): Curve
	awardXp = function awardXp<T>(progression: T & Progression, amount: number): T & Progression
	xpBracket = function xpBracket(xp: number): (number, number)
	rewardProjection = function rewardProjection(xpAfter: number, rewardXp: number): RewardProjection
	snapshotFromValues = function snapshotFromValues(_level: unknown, experience: unknown): Snapshot
	MAX_LEVEL = MAX_LEVEL
```

## `core.progression.recovery`

[Source](../src/core/progression/recovery.luau)

```luau
export type Point = { x: number, y: number, z: number }
export type Cost = { items: number, currency: number, experience: number, durability: number, delaySec: number }
export type Death = {
	generation: number,
	phase: "dead" | "released" | "resolved",
	cause: string,
	zoneId: string,
	corpse: Point,
	anchor: Point,
	cost: Cost,
}
export type Position<Travel> = {
	x: number,
	y: number,
	z: number,
	yaw: number,
	saved: boolean,
	recoveryZoneId: string?,
	travel: Travel?,
}
export type AnchoredPosition = Raw & {
	x: number,
	y: number,
	z: number,
	yaw: number,
	saved: boolean,
	recoveryZoneId: string,
	travel: unknown,
}
export type Config = { coordinateLimit: number, lowHealthRatio: number, defaultCause: string }
function System.recovery(config: Config)
	encodeEcho = function encodeEcho(point: Point): string
	decodeEcho = function decodeEcho(value: unknown): Point?
	lowHealth = function lowHealth(hp: number, maxHp: number): boolean
	echoDistance = function echoDistance(position: Point, echo: Point): number
	die = function die(
			previous: Death?,
			cause: string,
			zoneId: string,
			corpse: Point,
			anchor: Point,
			delaySec: number
		): Death?
	release = function release(death: Death, generation: number): Death?
	recover = function recover(death: Death, generation: number): (Death?, Point?)
	anchoredLastPosition = function anchoredLastPosition(current: unknown, death: Death): Raw
	anchorPosition = function anchorPosition<Travel>(current: Position<Travel>, death: Death): Position<Travel>
```

## `core.progression.reputation`

[Source](../src/core/progression/reputation.luau)

```luau
export type EventKind = string
export type Event = {
	eventId: string,
	kind: EventKind,
	accountId: string,
	realmId: string,
	seasonId: string,
	units: number,
	at: number,
}
export type State = {
	events: { Event },
}
export type ApplyResult = {
	state: State,
	replayed: boolean,
	points: number,
}
export type Ladder = {
	seasonId: string,
	thresholds: { number },
	pointsPerUnit: { [string]: number },
	rankNames: { [string]: { string } },
}
export type Standing = {
	accountId: string,
	realmId: string,
	seasonId: string,
	points: number,
	rank: number,
	rankName: string?,
	nextRankAt: number?,
	pointsToNextRank: number?,
	lifetimePoints: number,
}
export type Config = {
	maxText: number,
	maxAt: number,
	maxUnits: number,
	maxPointsPerUnit: number,
	maxThreshold: number,
	kinds: { [string]: boolean },
	realms: { [string]: boolean },
	increasingIncrements: boolean,
	firstGrantReachesRank: boolean,
}
function Reputation.create(config: Config)
	emptyState = function Ledger.emptyState(): State
	projectEvent = function Ledger.projectEvent(value: unknown): (Event?, string?)
	projectState = function Ledger.projectState(value: unknown): (State?, string?)
	projectLadder = function Ledger.projectLadder(value: unknown): (Ladder?, string?)
	pointsFor = function Ledger.pointsFor(ladder: Ladder, kind: EventKind, units: number): number
	rankFor = function Ledger.rankFor(ladderValue: unknown, pointsValue: unknown): (number?, string?)
	apply = function Ledger.apply(stateValue: unknown, eventValue: unknown, ladderValue: unknown): (ApplyResult?, string?)
	standings = function Ledger.standings(stateValue: unknown, ladderValue: unknown): ({ Standing }?, string?)
```

## `core.progression.season`

[Source](../src/core/progression/season.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.progression.season.Event` = `core.internal.season-read.Event`
- `core.progression.season.State` = `core.internal.season-read.State`
- `core.progression.season.Result` = `core.internal.season-read.Result`
- `core.progression.season.PlaySource` = `core.internal.season-read.PlaySource`
- `core.progression.season.Objective` = `core.internal.season-read.Objective`
- `core.progression.season.Reward` = `core.internal.season-read.Reward`
- `core.progression.season.AuthoredDefinition` = `core.internal.season-read.AuthoredDefinition`
- `core.progression.season.Definition` = `core.internal.season-read.Definition`
- `core.progression.season.ProjectionObjective` = `core.internal.season-read.ProjectionObjective`
- `core.progression.season.Projection` = `core.internal.season-read.Projection`
- `core.progression.season.Config` = `core.internal.season-read.Config`

```luau
function System.season(config: Config)
	definition = function SeasonTrackCore.definition(value: unknown): (Definition?, string?)
	emptyState = function SeasonTrackCore.emptyState(track: { seasonId: string, endsAtSec: number }): State?
	projectState = function SeasonTrackCore.projectState(value: unknown): State?
	apply = function SeasonTrackCore.apply(previous: unknown, track: Definition, eventValue: unknown): Result
	claim = function SeasonTrackCore.claim(previous: unknown, track: Definition, tierValue: unknown): Result
	projection = function SeasonTrackCore.projection(value: unknown, track: Definition, nowSec: number): Projection?
	projectTracks = function SeasonTrackCore.projectTracks(value: unknown): { [string]: State }?
	recordIn = function SeasonTrackCore.recordIn(
			tracksValue: unknown,
			track: Definition,
			event: unknown
		): ({ [string]: State }?, Result)
	claimIn = function SeasonTrackCore.claimIn(
			tracksValue: unknown,
			track: Definition,
			tier: unknown
		): ({ [string]: State }?, Result)
	projectionIn = function SeasonTrackCore.projectionIn(tracksValue: unknown, track: Definition, nowSec: number): Projection?
```

## `core.progression.settlement`

[Source](../src/core/progression/settlement.luau)

```luau
export type RewardReceipt<Q> = {
	requestFingerprint: string,
	runId: string,
	roleId: string,
	itemId: string,
	quality: Q,
	clearNumber: number,
}
export type RewardHistory<Q> = {
	schemaVersion: number,
	expeditionId: string,
	characterId: string,
	revision: number,
	eligibleClears: number,
	receipts: { [string]: RewardReceipt<Q> },
	rewardedRuns: { [string]: string },
}
export type RewardRequest = {
	transactionId: string,
	expectedRevision: number,
	characterId: string,
	roleId: string,
}
export type RewardGrant<Q> = {
	transactionId: string,
	itemId: string,
	quality: Q,
	clearNumber: number,
	roleUpgrade: boolean,
}
export type RewardApplied<S, Q> = {
	ok: true,
	history: RewardHistory<Q>,
	personalState: S,
	reward: RewardGrant<Q>,
	replayed: boolean,
}
export type RewardRejected<S, Q> = {
	ok: false,
	history: RewardHistory<Q>?,
	personalState: S?,
	reason: string,
}
export type RewardResult<S, Q> = RewardApplied<S, Q> | RewardRejected<S, Q>
export type GrantResult<S> = { ok: true, state: S, replayed: boolean } | { ok: false, reason: string }
export type Config<P, S, C, Q> = {
	readPackage: (unknown) -> P?,
	packageId: (P) -> string,
	readRunState: (unknown, P) -> RunState?,
	copyPersonalState: (unknown) -> S?,
	readQuality: (unknown) -> Q?,
	roleUpgrade: (Q) -> boolean,
	knownRole: (P, string) -> boolean,
	rewardForClear: (P, string, number) -> RewardGrant<Q>?,
	hasReceipt: (S, string) -> boolean,
	grant: (S, string, string, C) -> GrantResult<S>,
}
export type QueueNotice = "locked" | "save_pending" | "delivery_pending"
export type QueueConfig<M, R, P> = {
	claimKey: (string, M) -> string,
	stage: (M, string, (boolean) -> ()) -> (),
	loaded: (M) -> boolean,
	save: (M) -> boolean,
	saveReleased: (M) -> boolean,
	scope: () -> P?,
	members: () -> { M },
	pending: (P, M) -> { R }?,
	marker: (R) -> string,
	deliver: (M, R) -> (boolean, string?),
	reward: (M, R) -> (),
	notice: (M, QueueNotice, string?) -> (),
}
function System.rewardQueue<M, R, P>(deps: QueueConfig<M, R, P>)
	stage = function runtime.stage(eventId: string, members: { M })
	settled = function runtime.settled(eventId: string): boolean
	drain = function runtime.drain()
function System.settlement<P, S, C, Q>(config: Config<P, S, C, Q>)
	emptyRewardHistory = function emptyRewardHistory(expeditionId: unknown, characterId: unknown): RewardHistory<Q>?
	applyPersonalReward = function applyPersonalReward(
			packageValue: unknown,
			runStateValue: unknown,
			historyValue: unknown,
			personalStateValue: unknown,
			catalogs: C,
			requestValue: unknown
		): RewardResult<S, Q>
```

## `core.progression.standing-credit`

[Source](../src/core/progression/standing-credit.luau)

```luau
export type Outcome = {
	read ok: boolean,
	read reason: string?,
	read deferred: boolean?,
	read idle: boolean?,
	read characterId: string?,
	read standing: number?,
	read retryable: boolean?,
}
export type Config = {
	clock: () -> number,
	intervalSec: number,
	maxPoints: number,
	capacity: number,
	authority: () -> boolean,
	writeReady: () -> boolean,
	read: () -> { [string]: number },
	validId: (string) -> boolean,
}
function Credit.create(config: Config)
```

## `core.progression.talent-ranks`

[Source](../src/core/progression/talent-ranks.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.progression.talent-ranks.Loadout` = `core.progression.talents.Loadout`
- `core.progression.talent-ranks.Result` = `core.progression.talents.Result`

```luau
export type Node = { read id: string, read lineId: string, read tier: number, read ranks: number }
export type Tier = { read tier: number, read gate: number, read costPerRank: number }
export type Line = { read id: string }
export type Spec = { read class: string, read lines: List<Line>, read tiers: List<Tier>, read nodes: List<Node> }
export type Bucket = { ranks: { [string]: number }, respecCount: number }
export type RoleReason = "ambiguous role" | "unknown role"
FULL_RANK = "talent at full rank"
INVALID_STATE = "invalid talent state"
NO_POINTS = "no talent points available"
TIER_LOCKED = "tier locked"
UNKNOWN_TALENT = "unknown talent"
function addRank(
	loadout: Talents.Loadout?,
	specs: List<Spec>,
	role: string,
	points: number,
	talentId: string
): Talents.Result
	ok = true
	state = nextLoadout
	reason = nil
function availablePoints(loadout: Talents.Loadout?, specs: List<Spec>, role: string, points: number): number
function bucketOf(loadout: Talents.Loadout?, role: string): Bucket
function rankRefusal(
	loadout: Talents.Loadout?,
	specs: List<Spec>,
	role: string,
	points: number,
	talentId: string
): string?
function respecRole(loadout: Talents.Loadout?, specs: List<Spec>, role: string): Talents.Result
	ok = true
	state = nextLoadout
	reason = nil
function specForRole<S>(specs: List<S & Spec>, role: string): ((S & Spec)?, RoleReason?)
function spendByLine(spec: Spec, ranks: { [string]: number }, belowTier: number?): { [string]: number }
function spentPoints(loadout: Talents.Loadout?, specs: List<Spec>, role: string): number
function stateProblem(spec: Spec, bucket: Bucket, points: number): string?
```

## `core.progression.talents`

[Source](../src/core/progression/talents.luau)

```luau
export type State = {
	classId: string,
	revision: number,
	ranks: { [string]: number },
	respecCount: number,
}
export type Loadout = { roles: { [string]: { ranks: { [string]: number }, respecCount: number } } }
export type Intent =
	{ kind: "view" }
	| { kind: "select", revision: number, talentId: string }
	| { kind: "respec", revision: number }
export type Result = { ok: boolean, state: Loadout, reason: string? }
function System.change(
	state: State,
	intent: Intent,
	admission: (true | string)?,
	advance: (Loadout, Intent) -> Result
): (State?, string?)
function System.decodeIntent(value: unknown): (Intent?, string?)
function System.default(classId: string): State
function System.fromLoadout(classId: string, revision: number, loadout: Loadout): State
function System.rules<R, C>(runtimeClass: (R) -> string, compile: (Loadout, string, number, R) -> (C?, string?))
	normalize = function Core.normalize(raw: unknown, classId: string, level: number, runtime: R?): (State?, string?, C?)
	load = function Core.load(raw: unknown, classId: string, level: number, runtime: R?): (State?, string?)
function System.toLoadout(state: State): Loadout
	roles = { [state.classId] = { ranks = table.clone(state.ranks), respecCount = state.respecCount } }
```

## `core.progression.tracking`

[Source](../src/core/progression/tracking.luau)

```luau
export type Config = { statuses: { [string]: boolean } }
function System.tracking(config: Config)
	canTrack = function canTrack(progress: unknown): boolean
```

## `core.progression.transactions`

[Source](../src/core/progression/transactions.luau)

```luau
export type CollectionSet = { [string]: boolean }
export type Outcome = "committed" | "replayed" | "rejected"
export type Result<T> = {
	state: T,
	outcome: Outcome,
	reason: string?,
}
export type Config<T> = {
	ledgerPrefix: string,
	orderPrefix: string,
	maxTransactionId: number,
	maxRecords: number,
	copy: (T) -> T,
	collections: (T) -> CollectionSet?,
	withCollections: (T, CollectionSet) -> T,
	pinned: (T, string) -> boolean,
}
function System.transactions<T>(config: Config<T>)
	LEDGER_PREFIX = LEDGER_PREFIX
	MAX_TRANSACTION_ID = MAX_TRANSACTION_ID
	MAX_RECORDS = MAX_RECORDS
	Reason = Reason
	ledgerKey = function ledgerKey(transactionId: unknown): string?
	isRecorded = function isRecorded(collections: unknown, transactionId: unknown): boolean
	recordedKeys = function recordedKeys(collections: CollectionSet): { string }
	commit = function commit(profile: T, transactionId: unknown, effect: (T) -> (T?, string?)): Result<T>
```

## `core.quest.claims`

[Source](../src/core/quest/claims.luau)

```luau
export type Invitation = {
	userId: number,
	priorId: string,
	leaderUserId: number?,
	expectedRevision: number,
	recoveryWindowSec: number,
	realmId: string?,
	entryLevel: number?,
	roleId: string?,
}
export type ReplacementIdentity = { userId: number, priorId: string, leaderUserId: number }
export type Member = {
	userId: number,
	characterId: string,
}
export type Record = {
	schemaVersion: number,
	runId: string,
	packageId: string,
	placeId: number,
	accessCode: string,
	privateServerId: string,
	partyId: string,
	leaderUserId: number,
	request: Raw,
	rows: Raw,
	members: { Member },
	createdAtSec: number,
	expiresAtSec: number,
	stateRevision: number,
	runState: Raw?,
	replacementInvitation: Raw?,
	status: "reserved" | "active" | "closed",
	claimedByJobId: string?,
	claimedAtSec: number?,
}
export type Target = {
	placeId: number,
	accessCode: string,
	privateServerId: string,
	runId: string,
}
export type Transform = (unknown) -> Record?
export type Config = {
	recordTtlSec: number,
	claimLeaseSec: number,
	carrierContract: string,
	memberCount: number,
	maxText: number,
	retryDelaysSec: { number },
}
function System.claims(config: Config)
	runKey = function Core.runKey(runId: string): string
	userKey = function Core.userKey(userId: number): string
	serverKey = function Core.serverKey(privateServerId: string): string
	isReservedServer = function Core.isReservedServer(privateServerId: unknown, privateServerOwnerId: unknown): boolean
	retryDelaysSec = function Core.retryDelaysSec(): { number }
	readRecord = function Core.readRecord(value: unknown): Record?
	validRecord = function Core.validRecord(value: unknown): boolean
	newRecord = function Core.newRecord(input: unknown, nowSec: number): (Record?, string?)
	readReplacementIdentity = function Core.readReplacementIdentity(value: unknown): ReplacementIdentity?
	createTransform = function Core.createTransform(record: Record): Transform
	claimTransform = function Core.claimTransform(privateServerId: string, jobId: string, nowSec: number): Transform
	renewTransform = function Core.renewTransform(runId: string, jobId: string, nowSec: number): Transform
	closeTransform = function Core.closeTransform(runId: string): Transform
	writeThroughTransform = function Core.writeThroughTransform(runId: string, runStateValue: unknown, jobId: string, nowSec: number): Transform
	inviteReplacementTransform = function Core.inviteReplacementTransform(invitationValue: unknown, jobId: string, nowSec: number): Transform
	replaceRosterTransform = function Core.replaceRosterTransform(
			runId: string,
			rawPlan: unknown,
			rawRows: unknown,
			jobId: string,
			nowSec: number
		): Transform
	rejoinTarget = function Core.rejoinTarget(record: unknown, userId: number, nowSec: number): (Target?, string?)
	teleportData = function Core.teleportData<T>(carriers: { [number]: T }): { contract: string, carriers: { [string]: T } }
	carrierFor = function Core.carrierFor(teleportData: unknown, userId: number): unknown
```

## `core.quest.counter`

[Source](../src/core/quest/counter.luau)

```luau
export type Band = {
	questId: string,
	minLevel: number,
}
export type Counts = {
	eligible: number,
	completed: number,
}
export type Config = { markerPrefix: string, completedStatus: string, labelFormat: string }
function System.counter(config: Config)
	questIdFromMarkerName = function QuestCompletionCounter.questIdFromMarkerName(markerName: string): string?
	count = function QuestCompletionCounter.count(
			bands: { Band }?,
			statusByQuestId: { [string]: string },
			level: number
		): Counts?
	label = function QuestCompletionCounter.label(counts: Counts?): string
```

## `core.quest.index`

[Source](../src/core/quest/index.luau)

```luau
export type Config = { catalog: Objectives.Catalog, quests: { Objectives.Quest } }
export type TargetBinding = { questId: string, objectiveId: string, targetId: string }
function System.index(config: Config)
	objectiveBindings = function objectiveBindings(): { Objectives.Binding }
	bindingsForEvent = function bindingsForEvent(event: Objectives.Event): { Objectives.Binding }
	byTarget = function byTarget(event: string, field: string): { [string]: { TargetBinding } }
```

## `core.quest`

[Source](../src/core/quest/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.quest.ClaimsInvitation` = `core.quest.claims.Invitation`
- `core.quest.ClaimsReplacementIdentity` = `core.quest.claims.ReplacementIdentity`
- `core.quest.ClaimsMember` = `core.quest.claims.Member`
- `core.quest.ClaimsRecord` = `core.quest.claims.Record`
- `core.quest.ClaimsTarget` = `core.quest.claims.Target`
- `core.quest.ClaimsTransform` = `core.quest.claims.Transform`
- `core.quest.ClaimsConfig` = `core.quest.claims.Config`
- `core.quest.CounterBand` = `core.quest.counter.Band`
- `core.quest.CounterCounts` = `core.quest.counter.Counts`
- `core.quest.CounterConfig` = `core.quest.counter.Config`
- `core.quest.IndexConfig` = `core.quest.index.Config`
- `core.quest.IndexTargetBinding` = `core.quest.index.TargetBinding`
- `core.quest.JournalQuestProgress` = `core.quest.journal.QuestProgress`
- `core.quest.JournalRecord` = `core.quest.journal.Record`
- `core.quest.JournalConfig` = `core.quest.journal.Config`
- `core.quest.JournalAPI` = `core.quest.journal.API`
- `core.quest.LifecycleObjective` = `core.quest.lifecycle.Objective`
- `core.quest.LifecycleBinding` = `core.quest.lifecycle.Binding`
- `core.quest.LifecycleEvent` = `core.quest.lifecycle.Event`
- `core.quest.LifecycleQuest` = `core.quest.lifecycle.Quest`
- `core.quest.LifecycleProblem` = `core.quest.lifecycle.Problem`
- `core.quest.LifecycleConfig` = `core.quest.lifecycle.Config`
- `core.quest.MarkersQuestStatus` = `core.quest.markers.QuestStatus`
- `core.quest.MarkersMarkerState` = `core.quest.markers.MarkerState`
- `core.quest.MarkersQuestEntry` = `core.quest.markers.QuestEntry`
- `core.quest.MarkersConfig` = `core.quest.markers.Config`
- `core.quest.ObjectivesTargets` = `core.quest.objectives.Targets`
- `core.quest.ObjectivesKindSpec` = `core.quest.objectives.KindSpec`
- `core.quest.ObjectivesObjective` = `core.quest.objectives.Objective`
- `core.quest.ObjectivesQuest` = `core.quest.objectives.Quest`
- `core.quest.ObjectivesEvent` = `core.quest.objectives.Event`
- `core.quest.ObjectivesBinding` = `core.quest.objectives.Binding`
- `core.quest.ObjectivesProblem` = `core.quest.objectives.Problem`
- `core.quest.ObjectivesEventContract` = `core.quest.objectives.EventContract`
- `core.quest.ObjectivesAliases` = `core.quest.objectives.Aliases`
- `core.quest.ObjectivesConfig` = `core.quest.objectives.Config`
- `core.quest.ObjectivesRoomProgress` = `core.quest.objectives.RoomProgress`
- `core.quest.ObjectivesPlacement` = `core.quest.objectives.Placement`
- `core.quest.ObjectivesRoomStep` = `core.quest.objectives.RoomStep`
- `core.quest.ObjectivesRunProjection` = `core.quest.objectives.RunProjection`
- `core.quest.ObjectivesCatalog` = `core.quest.objectives.Catalog`
- `core.quest.ProgressQuestProgress` = `core.quest.progress.QuestProgress`
- `core.quest.ProgressRule` = `core.quest.progress.Rule`
- `core.quest.ProgressBranch` = `core.quest.progress.Branch`
- `core.quest.ProgressStatuses` = `core.quest.progress.Statuses`
- `core.quest.ProgressObjectiveView` = `core.quest.progress.ObjectiveView`
- `core.quest.ProgressQuestView` = `core.quest.progress.QuestView<O>`
- `core.quest.ProgressActorView` = `core.quest.progress.ActorView`
- `core.quest.ProgressContentView` = `core.quest.progress.ContentView<Q>`
- `core.quest.ProgressConfig` = `core.quest.progress.Config<C, A, Q, O>`
- `core.quest.ProgressAPI` = `core.quest.progress.API<C, A, Q, O>`
- `core.quest.RunPackage` = `core.quest.run.Package`
- `core.quest.RunRunStatus` = `core.quest.run.RunStatus`
- `core.quest.RunMember` = `core.quest.run.Member`
- `core.quest.RunRunState` = `core.quest.run.RunState`
- `core.quest.RunStartEvent` = `core.quest.run.StartEvent`
- `core.quest.RunCompletePhaseEvent` = `core.quest.run.CompletePhaseEvent`
- `core.quest.RunMemberEvent` = `core.quest.run.MemberEvent`
- `core.quest.RunWipeEvent` = `core.quest.run.WipeEvent`
- `core.quest.RunEvent` = `core.quest.run.Event`
- `core.quest.RunRecovery` = `core.quest.run.Recovery`
- `core.quest.RunTransitionApplied` = `core.quest.run.TransitionApplied`
- `core.quest.RunTransitionRejected` = `core.quest.run.TransitionRejected`
- `core.quest.RunTransitionResult` = `core.quest.run.TransitionResult`
- `core.quest.RunCore` = `core.quest.run.Core`
- `core.quest.RunConfig` = `core.quest.run.Config<P>`
- `core.quest.RunTracker` = `core.quest.run.Tracker`
- `core.quest.RunWaveReading` = `core.quest.run.WaveReading`
- `core.quest.RunWaveRoom` = `core.quest.run.WaveRoom`
- `core.quest.RunWaveConfig` = `core.quest.run.WaveConfig<I, R, S>`
- `core.quest.RunDecision` = `core.quest.run.Decision`
- `core.quest.RunHealth` = `core.quest.run.Health`
- `core.quest.RunReinforcement` = `core.quest.run.Reinforcement`
- `core.quest.RunRepopulation` = `core.quest.run.Repopulation`
- `core.quest.RunRetreat` = `core.quest.run.Retreat`
- `core.quest.RunCycleConfig` = `core.quest.run.CycleConfig`

```luau
export type API = {
	read claims: typeof(Claims),
	read counter: typeof(Counter),
	read index: typeof(Index),
	read journal: typeof(Journal),
	read lifecycle: typeof(Lifecycle),
	read markers: typeof(Markers),
	read objectives: typeof(Objectives),
	read progress: typeof(Progress),
	read run: typeof(Run),
}
claims = require("./quest/claims")
counter = require("./quest/counter")
index = require("./quest/index")
journal = require("./quest/journal")
lifecycle = require("./quest/lifecycle")
markers = require("./quest/markers")
objectives = require("./quest/objectives")
progress = require("./quest/progress")
run = require("./quest/run")
```

## `core.quest.journal`

[Source](../src/core/quest/journal.luau)

```luau
export type QuestProgress = { status: string, step: number, counts: { [string]: number }? }
export type Record = {
	version: number,
	zoneId: string,
	characterId: string,
	quests: { [string]: QuestProgress },
	semanticEventIds: { [string]: boolean },
}
export type Config = {
	read version: number,
	read maxIdLength: number,
	read maxCharacterIdLength: number,
	read maxEventIdLength: number,
	read maxEvents: number,
	read maxQuests: number,
	read maxCounts: number,
	read maxStep: number,
	read maxCount: number,
	read eventPrefix: string,
	read statuses: { [string]: boolean },
	read claimableStatuses: { [string]: boolean },
	read receiptStatus: string,
	read eventIdAllowed: (string) -> boolean,
}
export type API = {
	read CURRENT_VERSION: number,
	read STATUSES: { [string]: boolean },
	read MAX_EVENT_ID_LENGTH: number,
	read MAX_EVENTS: number,
	read create: (unknown, unknown, unknown, unknown?) -> (Record?, string?),
	read decode: (unknown) -> (Record?, string?),
	read copyQuests: (unknown) -> ({ [string]: QuestProgress }?, string?),
	read copySemanticEventIds: (unknown) -> ({ [string]: boolean }?, string?),
	read storageQuests: (unknown) -> ({ [string]: QuestProgress }?, string?),
	read fromStorageQuests: (
		unknown,
		unknown,
		unknown,
		{ [string]: boolean }?,
		((string, QuestProgress) -> { [string]: number }?)?
	) -> (Record?, string?),
	read key: (string, string) -> string,
}
function journal(config: Config): API
```

## `core.quest.lifecycle`

[Source](../src/core/quest/lifecycle.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.quest.lifecycle.Objective` = `core.quest.objectives.Objective`
- `core.quest.lifecycle.Binding` = `core.quest.objectives.Binding`
- `core.quest.lifecycle.Event` = `core.quest.objectives.Event`
- `core.quest.lifecycle.Quest` = `core.quest.objectives.Quest`
- `core.quest.lifecycle.Problem` = `core.quest.objectives.Problem`

```luau
export type Config = {
	catalog: Objectives.Catalog,
	targetFields: { string },
	eventField: string,
	targetsField: string,
	bespokeFields: { string },
	stillnessKinds: { [string]: boolean },
}
function System.lifecycle(config: Config)
	projectObjective = function projectObjective(value: unknown): Objective?
	validateObjective = function validateObjective(value: unknown): { Problem }
	bindingForObjective = function bindingForObjective(questId: string, value: unknown): Binding?
	catalog = catalog
```

## `core.quest.markers`

[Source](../src/core/quest/markers.luau)

```luau
export type QuestStatus = string
export type MarkerState = "turnIn" | "available" | "inProgress" | "notCurrentlyAcceptable"
export type QuestEntry = {
	status: QuestStatus,
	available: boolean,
}
export type Config = {
	aliases: { [string]: string },
	completedStatus: string,
	inProgressStatus: string,
	unstartedStatus: string,
}
function System.markers(config: Config)
	stateForEntry = function stateForEntry(entry: QuestEntry): MarkerState?
	stateForGiver = function stateForGiver(entries: { QuestEntry }): MarkerState?
	isActionable = function isActionable(state: MarkerState?): boolean
	shownState = function shownState(state: MarkerState?, occluded: boolean, visibleAtDistance: boolean): MarkerState?
	colorForState = function colorForState<T>(
			palette: {
				questTurnIn: T,
				questAvailable: T,
				questInProgress: T,
				questLocked: T,
			},
			state: MarkerState?
		): T
```

## `core.quest.objectives`

[Source](../src/core/quest/objectives.luau)

```luau
export type Targets = { [string]: string }
export type KindSpec = {
	event: string,
	required: { string },
	optional: { string }?,
	targetIdField: string?,
}
export type Objective = {
	id: string,
	kind: string,
	event: string?,
	targetId: string?,
	targets: Targets,
}
export type Quest = { id: string, objectives: { Objective } }
export type Event = {
	kind: string,
	questId: string?,
	objectiveId: string?,
	targets: Targets,
}
export type Binding = {
	questId: string,
	objectiveId: string,
	objectiveKind: string,
	event: string,
	targets: Targets,
}
export type Problem = { kind: string, field: string, detail: string }
export type EventContract = { kind: string, required: { string }, allowed: { [string]: boolean } }
export type Aliases = { [string]: { [string]: { [string]: { [string]: boolean } } } }
export type Config = {
	order: { string },
	kinds: { [string]: KindSpec },
	aliases: Aliases?,
}
export type Catalog = {
	read kinds: () -> { string },
	read events: () -> { string },
	read known: (kind: string) -> boolean,
	read contract: (event: string) -> EventContract?,
	read eventOf: (objective: Objective) -> string?,
	read targetsOf: (objective: Objective) -> Targets,
	read validate: (objective: Objective) -> { Problem },
	read binding: (questId: string, objective: Objective) -> Binding?,
	read bindings: (quest: Quest) -> { Binding },
	read matches: (event: Event, binding: Binding) -> boolean,
	read bindingsFor: (quests: { Quest }, event: Event) -> { Binding },
}
export type RoomProgress = { characterId: string, cycleId: string, cleared: { [string]: boolean } }
export type Placement = { id: string, boss: boolean?, room: number, packId: string? }
export type RoomStep =
	{ kind: "return" }
	| { kind: "room", index: number, name: string, cleared: number, total: number }
	| { kind: "boss" }
export type RunProjection = { runId: string | false | nil, status: string?, phaseIndex: number? }
function Objectives.absorbDefeats(cleared: { [string]: boolean }, dead: { [string]: boolean })
function Objectives.catalog(config: Config): Catalog
function Objectives.nextRoom(
	rooms: { read [number]: { read id: string } },
	placements: { read [number]: Placement },
	defeated: { [string]: boolean },
	order: { string },
	roomName: (string) -> string
): RoomStep
	kind = "boss"
function Objectives.projectedRoom(projection: RunProjection?): (number?, boolean)
function Objectives.resumeRooms(previous: RoomProgress?, characterId: string, cycleId: string): { [string]: boolean }
```

## `core.quest.progress`

[Source](../src/core/quest/progress.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.quest.progress.QuestProgress` = `core.quest.journal.QuestProgress`

```luau
export type Rule = { classId: string?, minLevel: number?, ordered: boolean? }
export type Branch = { groupId: string, armId: string }
export type Statuses = {
	inProgress: string,
	completed: string,
	turnedIn: string,
	replayInProgress: string,
	replayCompleted: string,
	replayTurnedIn: string,
}
export type ObjectiveView = { read id: string, read mobId: string?, read target: number? }
export type QuestView<O> = {
	read id: string,
	read objectives: { O },
	read realm: unknown,
	read prereqQuestIds: { string }?,
	read prereqAnyQuestIds: { string }?,
	read exclusiveQuestGroupId: unknown,
	read exclusiveQuestArmId: unknown,
}
export type ActorView = {
	read quests: { [string]: QuestProgress }?,
	read classId: string?,
	read level: number?,
	read realm: unknown,
}
export type ContentView<Q> = {
	read quests: { Q }?,
	read questRules: { [string]: Rule }?,
	read exclusiveQuestBranches: { [string]: Branch }?,
	read exclusiveQuestGroups: { [string]: { [string]: boolean } }?,
}
export type Config<C, A, Q, O> = {
	read content: (C) -> ContentView<Q>,
	read quest: (Q) -> QuestView<O>,
	read objective: (O) -> ObjectiveView,
	read actor: (A) -> ActorView,
	read canonicalRealm: (unknown) -> boolean,
	read statuses: Statuses,
}
export type API<C, A, Q, O> = {
	read questRows: (C?) -> { Q },
	read questById: (C?, string) -> Q?,
	read objectiveIndexForMob: (Q, string) -> number?,
	read questForMob: (C?, string) -> (Q?, number),
	read questForObjective: (C?, string) -> Q?,
	read objectiveTarget: (O) -> number,
	read progressFor: (A, string) -> QuestProgress?,
	read seededQuests: ({ [string]: string }?) -> { [string]: QuestProgress }?,
	read questInProgress: (string?) -> boolean,
	read isReplayStatus: (string?) -> boolean,
	read actorIsReplaying: (A) -> boolean,
	read completedQuestStatus: (string?) -> string,
	read questRule: (C?, string) -> Rule?,
	read allowedClass: (C?, Q, A) -> boolean,
	read allowedLevel: (C?, Q, A) -> boolean,
	read canonicalRealm: (unknown) -> boolean,
	read allowedRealm: (Q, A) -> boolean,
	read isOrdered: (C?, string) -> boolean,
	read objectiveComplete: (QuestProgress, O) -> boolean,
	read completedCount: (Q, QuestProgress) -> number,
	read prereqsMet: (Q, A) -> boolean,
	read allowedExclusiveBranch: (C?, Q, A) -> boolean,
	read canAcceptQuest: (C?, A?, Q?) -> boolean,
	read completedPrefix: (Q, QuestProgress) -> number,
	read reconcileOrdered: (C?, A) -> (),
	read claimableObjective: (C?, Q, QuestProgress, string?) -> O?,
	read EMPTY_QUESTS: { Q },
	read NO_QUESTS: { [string]: QuestProgress },
}
function progress<C, A, Q, O>(config: Config<C, A, Q, O>): API<C, A, Q, O>
	questRows = function Quest.questRows(content: C?): { Q }
	questById = function Quest.questById(content: C?, questId: string): Q?
	objectiveIndexForMob = function Quest.objectiveIndexForMob(quest: Q, mobId: string): number?
	questForMob = function Quest.questForMob(content: C?, mobId: string): (Q?, number)
	questForObjective = function Quest.questForObjective(content: C?, objectiveId: string): Q?
	objectiveTarget = function Quest.objectiveTarget(objective: O): number
	progressFor = function Quest.progressFor(actor: A, questId: string): QuestProgress?
	seededQuests = function Quest.seededQuests(questStatus: { [string]: string }?): { [string]: QuestProgress }?
	questInProgress = function Quest.questInProgress(status: string?): boolean
	isReplayStatus = function Quest.isReplayStatus(status: string?): boolean
	actorIsReplaying = function Quest.actorIsReplaying(actor: A): boolean
	completedQuestStatus = function Quest.completedQuestStatus(status: string?): string
	questRule = function Quest.questRule(content: C?, questId: string): Rule?
	allowedClass = function Quest.allowedClass(content: C?, quest: Q, actor: A): boolean
	allowedLevel = function Quest.allowedLevel(content: C?, quest: Q, actor: A): boolean
	canonicalRealm = function Quest.canonicalRealm(realm: unknown): boolean
	allowedRealm = function Quest.allowedRealm(quest: Q, actor: A): boolean
	isOrdered = function Quest.isOrdered(content: C?, questId: string): boolean
	objectiveComplete = function Quest.objectiveComplete(progress: QuestProgress, objective: O): boolean
	completedCount = function Quest.completedCount(quest: Q, progress: QuestProgress): number
	prereqsMet = function Quest.prereqsMet(quest: Q, actor: A): boolean
	allowedExclusiveBranch = function Quest.allowedExclusiveBranch(content: C?, quest: Q, actor: A): boolean
	canAcceptQuest = function Quest.canAcceptQuest(content: C?, actor: A?, quest: Q?): boolean
	completedPrefix = function Quest.completedPrefix(quest: Q, progress: QuestProgress): number
	reconcileOrdered = function Quest.reconcileOrdered(content: C?, actor: A)
	claimableObjective = function Quest.claimableObjective(content: C?, quest: Q, progress: QuestProgress, objectiveId: string?): O?
```

## `core.quest.run`

[Source](../src/core/quest/run.luau)

```luau
export type Package = {
	id: string,
	entryId: string,
	returnId: string,
	recoveryWindowSec: number,
	group: { minPlayers: number, maxPlayers: number },
	phases: { { id: string, kind: string, contentId: string } },
}
export type RunStatus = "active" | "completed"
export type Member = {
	id: string,
	connected: boolean,
	disconnectedAtSec: number?,
	departed: boolean,
}
export type RunState = {
	schemaVersion: number,
	expeditionId: string,
	runId: string,
	revision: number,
	startedAtSec: number,
	lastClockSec: number,
	status: RunStatus,
	phaseIndex: number,
	checkpointId: string?,
	attempt: number,
	leaderId: string,
	members: { Member },
	receipts: { [string]: string },
}
export type StartEvent = {
	kind: "start",
	eventId: string,
	runId: string,
	leaderId: string,
	memberIds: { string },
}
export type CompletePhaseEvent = {
	kind: "complete_phase",
	eventId: string,
	expectedRevision: number,
	phaseId: string,
}
export type MemberEvent = {
	kind: "disconnect" | "reconnect" | "leader_departure" | "depart" | "replace",
	replacementId: string?,
	eventId: string,
	expectedRevision: number,
	memberId: string,
}
export type WipeEvent = {
	kind: "wipe",
	eventId: string,
	expectedRevision: number,
	memberIds: { string },
}
export type Event = StartEvent | CompletePhaseEvent | MemberEvent | WipeEvent
export type Recovery = {
	kind: "wipe" | "reconnect" | "leader_departure",
	returnAnchorId: string,
	memberIds: { string },
}
export type TransitionApplied = {
	ok: true,
	state: RunState,
	replayed: boolean,
	recovery: Recovery?,
}
export type TransitionRejected = {
	ok: false,
	state: RunState?,
	reason: string,
}
export type TransitionResult = TransitionApplied | TransitionRejected
export type Core = {
	transition: (unknown, unknown, unknown, unknown) -> TransitionResult,
	projectRunState: (unknown, unknown) -> RunState?,
	Reason: { [string]: string },
}
export type Config<P> = {
	readPackage: (unknown) -> P?,
	describe: (P) -> Package,
	validCheckpoint: (P, RunState) -> boolean,
	wipePhase: (P, RunState) -> number,
	replacementAllowed: (P, RunState) -> boolean,
	maxMembers: number,
}
export type Tracker = {
	runId: string,
	attempt: number,
	phaseIndex: number,
	waveIndex: number,
	addsSpawned: boolean,
	spawned: { [string]: string },
	defeated: { [string]: boolean },
	pending: { [string]: boolean },
	calledSequences: { [string]: number },
}
export type WaveReading = {
	read hp: number,
	read maxHp: number,
	read resolvedAbilitySequence: number?,
	read resolvedReinforcementCount: number?,
}
export type WaveRoom = {
	read kind: string,
	read position: Horizontal,
	read waves: { read [number]: { read [number]: { read placementId: string } } },
	read adds: { read atHealthFraction: number }?,
}
export type WaveConfig<I, R, S> = {
	room: (I, number) -> R?,
	describe: (R) -> WaveRoom,
	wave: (R, Tracker, number) -> { S },
	adds: (R, Tracker) -> { S },
	call: (R, Tracker, string, number, number) -> S?,
	ids: (S) -> (string, string),
	isCall: (string) -> boolean,
	isCallerSpawn: (string, string) -> boolean,
	perCast: number,
	liveCap: number,
	checkpointRadius: number,
}
export type Decision =
	{ kind: "wait" }
	| { kind: "spawn_wave", waveIndex: number }
	| { kind: "spawn_adds" }
	| { kind: "room_cleared" }
export type Health = { hp: number, maxHp: number }
export type Reinforcement = { hp: number, resolvedAbilitySequence: number?, resolvedReinforcementCount: number? }
export type Repopulation = { dueAt: number?, phase: string?, warnedAt: number? }
export type Retreat = { position: Point, radius: number }
export type CycleConfig = {
	warningSeconds: number,
	perCast: number,
	liveCap: number,
	pocketRadius: number,
	heightTolerance: number,
}
function System.encounters<I, R, S>(config: WaveConfig<I, R, S>)
	waveSpawns = function encounters.waveSpawns(integration: I, tracker: Tracker, index: number): (Tracker, { S })
	addSpawns = function encounters.addSpawns(integration: I, tracker: Tracker): (Tracker, { S })
	calledSpawns = function encounters.calledSpawns(integration: I, tracker: Tracker, readings: Readings): (Tracker, { S })
	observe = function encounters.observe(integration: I, tracker: Tracker, readings: Readings): (Tracker, Decision)
	reachedCheckpoint = function encounters.reachedCheckpoint(
			integration: I,
			index: number,
			positions: { read [number]: Horizontal }
		): boolean
	enterRoom = function encounters.enterRoom(integration: I, runId: string, attempt: number, index: number): (Tracker, { S })
	advance = function encounters.advance(
			integration: I,
			tracker: Tracker,
			readMob: (string) -> WaveReading?,
			positions: (string) -> { read [number]: Horizontal },
			spawn: ({ S }) -> (),
			track: (Tracker) -> ()
		): boolean
function System.newTracker(runId: string, attempt: number, phaseIndex: number): Tracker
function System.run<P>(config: Config<P>): Core
function System.sharedCycle(config: CycleConfig)
	respawnAt = function cycle.respawnAt(defeatedAt: number, isBoss: boolean, bossSeconds: number, trashSeconds: number): number
	callDue = function cycle.callDue(alreadyCalled: boolean, mob: Health?, fraction: number): boolean
	rollCount = function cycle.rollCount(sequence: number, mob: Reinforcement, living: number, liveCap: number?): (number, number)
	repopulation = function cycle.repopulation<T>(
			row: T & Repopulation,
			now: number,
			occupied: boolean,
			delayCap: number?
		): (T & Repopulation, boolean)
	occupiedRetreat = function cycle.occupiedRetreat(placement: { position: Point }, room: Retreat?, positions: { Point }): boolean
	presenceActive = function cycle.presenceActive(lastActiveAt: number, now: number, idleSeconds: number): boolean
	moved = function cycle.moved(from: Point, to: Point, studs: number): boolean
```

## `core.social.allies`

[Source](../src/core/social/allies.luau)

```luau
export type QualificationKind = string
export type Entry = {
	allyUserId: number,
	qualificationKind: QualificationKind,
	qualificationReceiptId: string,
	lastQualifiedAtSec: number,
	expiresAtSec: number,
}
export type State = {
	schemaVersion: number,
	userId: number,
	revision: number,
	lastClockSec: number,
	policyRevision: number,
	entries: { Entry },
	receipts: { [string]: string },
}
export type Policy = PolicyFlags & {
	blockedUserIds: { number },
	optedOutUserIds: { number },
	moderationDeniedUserIds: { number },
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
}
export type QualifyEvent = {
	kind: "qualify",
	eventId: string,
	expectedRevision: number,
	allyUserId: number,
	qualificationKind: QualificationKind,
	qualificationReceiptId: string,
}
export type ReconcileEvent = {
	kind: "reconcile",
	eventId: string,
	expectedRevision: number,
	allyUserId: nil,
	qualificationKind: nil,
	qualificationReceiptId: nil,
}
export type Event = QualifyEvent | ReconcileEvent
export type Authority = { validate: (string, QualificationKind, number, number, number) -> unknown }
export type Config = {
	retentionSec: number,
	maxAllies: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxFingerprint: number,
	qualificationKinds: { [string]: boolean },
}
function System.allies(config: Config)
	emptyState = function RecentAlliesCore.emptyState(userId: unknown): State?
	projectState = function RecentAlliesCore.projectState(value: unknown): State?
	projectPrivate = function RecentAlliesCore.projectPrivate(
			value: unknown,
			policyValue: unknown,
			requesterUserId: unknown,
			nowSecValue: unknown
		): { Entry }?
	transition = function RecentAlliesCore.transition(
			previousStateValue: unknown,
			eventValue: unknown,
			nowSecValue: unknown,
			policyValue: unknown,
			qualificationAuthority: Authority?
		): Result
```

## `core.social.chronicle`

[Source](../src/core/social/chronicle.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.social.chronicle.ActiveStatus` = `core.internal.chronicle-read.ActiveStatus`
- `core.social.chronicle.TerminalStatus` = `core.internal.chronicle-read.TerminalStatus`
- `core.social.chronicle.Definition` = `core.internal.chronicle-read.Definition`
- `core.social.chronicle.ActiveVow` = `core.internal.chronicle-read.ActiveVow`
- `core.social.chronicle.Deed` = `core.internal.chronicle-read.Deed`
- `core.social.chronicle.State` = `core.internal.chronicle-read.State`
- `core.social.chronicle.Applied` = `core.internal.chronicle-read.Applied`
- `core.social.chronicle.Rejected` = `core.internal.chronicle-read.Rejected`
- `core.social.chronicle.Result` = `core.internal.chronicle-read.Result`
- `core.social.chronicle.AccessPolicy` = `core.internal.chronicle-read.AccessPolicy`
- `core.social.chronicle.ContributionAuthority` = `core.internal.chronicle-read.ContributionAuthority`
- `core.social.chronicle.Event` = `core.internal.chronicle-read.Event`
- `core.social.chronicle.Config` = `core.internal.chronicle-read.Config`

```luau
function System.chronicle(config: Config)
	emptyState = function VowChronicleCore.emptyState(characterId: unknown): State?
	projectState = function VowChronicleCore.projectState(value: unknown, definitionsValue: unknown): State?
	projectChronicle = function VowChronicleCore.projectChronicle(
			value: unknown,
			definitionsValue: unknown,
			requesterCharacterId: unknown
		): { Deed }?
	transition = function VowChronicleCore.transition(
			previousStateValue: unknown,
			definitionsValue: unknown,
			eventValue: unknown,
			nowSecValue: unknown,
			accessPolicy: AccessPolicy?,
			contributionAuthority: ContributionAuthority?
		): Result
```

## `core.social.fellowship`

[Source](../src/core/social/fellowship.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.social.fellowship.Member` = `core.internal.fellowship-read.Member`
- `core.social.fellowship.Invite` = `core.internal.fellowship-read.Invite`
- `core.social.fellowship.Creed` = `core.internal.fellowship-read.Creed`
- `core.social.fellowship.CreedDraft` = `core.internal.fellowship-read.CreedDraft`
- `core.social.fellowship.FormationRequest` = `core.internal.fellowship-read.FormationRequest`
- `core.social.fellowship.Event` = `core.internal.fellowship-read.Event`
- `core.social.fellowship.EventDraft` = `core.internal.fellowship-read.EventDraft`
- `core.social.fellowship.Audit` = `core.internal.fellowship-read.Audit`
- `core.social.fellowship.State` = `core.internal.fellowship-read.State`
- `core.social.fellowship.FoundRequest` = `core.internal.fellowship-read.FoundRequest`
- `core.social.fellowship.Result` = `core.internal.fellowship-read.Result`
- `core.social.fellowship.Config` = `core.internal.fellowship-read.Config`

```luau
function System.fellowship(config: Config)
	validCreed = function FellowshipCore.validCreed(pursuits: unknown, pace: unknown, welcome: unknown): Creed?
	create = function FellowshipCore.create(request: unknown, nowSec: unknown): Result
	createFromFormation = function FellowshipCore.createFromFormation(request: unknown, nowSec: unknown): Result
	projectState = function FellowshipCore.projectState(value: unknown): State?
	transition = function FellowshipCore.transition(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result
```

## `core.social.formation`

[Source](../src/core/social/formation.luau)

```luau
export type Founder = { userId: number, name: string }
export type State = {
	schemaVersion: number,
	formationId: string,
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	initiatorId: number,
	expiresAtSec: number,
	founders: { Founder },
	invited: { number },
	feeCopper: number,
	feeState: string,
	phase: string,
	revision: number,
	lastClockSec: number,
	receipts: { [string]: string },
	receiptOrder: { string },
}
export type EventDraft = {
	kind: string,
	eventId: string?,
	expectedRevision: number?,
	actorUserId: number?,
	targetUserId: number?,
	targetRealmId: string?,
	actorRealmId: string?,
	actorName: string?,
}
export type Event = EventDraft & { eventId: string, expectedRevision: number }
export type StartRequest = {
	formationId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	initiatorId: number,
	initiatorName: string,
}
export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string? }
export type Config = {
	requiredFounders: number,
	fee: number,
	formationTtlSec: number,
	maxReceipts: number,
	maxTime: number,
	maxNameLength: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	fellowshipPrefix: string,
	maxFormationId: number,
	maxId: number,
	maxRevision: number,
	maxFingerprint: number,
}
function System.formation(config: Config)
	start = function FellowshipFormationCore.start(request: unknown, nowSec: unknown): Result
	projectState = function FellowshipFormationCore.projectState(value: unknown): State?
	transition = function FellowshipFormationCore.transition(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result
```

## `core.social.group`

[Source](../src/core/social/group.luau)

```luau
export type Relations = {
	readAtSec: number,
	memberUserId: number,
	moderationEligible: boolean,
	blockedUserIds: { number },
	moderationDeniedUserIds: { number },
	optedOutUserIds: { number },
}
export type Admission = {
	members: { Relations },
	subject: Relations?,
}
export type Ticket = {
	userId: number,
	departedAtSec: number,
	expiresAtSec: number,
}
export type State = {
	schemaVersion: number,
	groupId: string,
	revision: number,
	lastClockSec: number,
	relationsReadAtSec: number,
	tickets: { Ticket },
	receipts: { [string]: string },
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	recoveredUserId: number?,
}
export type Decision = {
	ok: boolean,
	reason: string?,
}
export type Request = { groupId: string, inviterUserId: number, candidateUserId: number }
export type Authority = { validate: (string, string, number, number, number) -> unknown }
export type MemberEvent = { kind: "depart" | "recover", eventId: string, expectedRevision: number, userId: number }
export type ReconcileEvent = { kind: "reconcile", eventId: string, expectedRevision: number, userId: nil }
export type Event = MemberEvent | ReconcileEvent
export type Config = {
	recoveryTtlSec: number,
	relationsMaxAgeSec: number,
	maxTickets: number,
	maxRoster: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxFingerprint: number,
}
function System.group(config: Config)
	emptyState = function GroupCore.emptyState(groupId: unknown): State?
	projectState = function GroupCore.projectState(value: unknown): State?
	projectRelations = function GroupCore.projectRelations(value: unknown, nowSecValue: unknown): Relations?
	admit = function GroupCore.admit(
			admissionValue: unknown,
			requestValue: unknown,
			nowSecValue: unknown,
			groupAuthority: Authority?
		): Decision
	visibleRoster = function GroupCore.visibleRoster(relationsValue: unknown, rosterValue: unknown, nowSecValue: unknown): { number }?
	transition = function GroupCore.transition(
			previousStateValue: unknown,
			eventValue: unknown,
			nowSecValue: unknown,
			admissionValue: unknown,
			groupAuthority: Authority?
		): Result
function System.subjectAllows(own: Relations, candidateUserId: number, memberUserIds: { number }): Decision
```

## `core.social.guildbank`

[Source](../src/core/social/guildbank.luau)

```luau
export type Receipt = { receiptId: string, ownerId: number, materialId: string, count: number, issuedAtSec: number }
export type Operation = { fingerprint: string, atSec: number, actorId: number, keepUntilSec: number }
export type Entry = { atSec: number, actorId: number, kind: string, materialId: string, count: number }
export type Withdrawal = { actorId: number, atSec: number, count: number }
export type Command = {
	kind: string,
	opId: string,
	actorId: number,
	role: string,
	materialId: string,
	count: number,
	receiptIds: { string },
	memberIds: { number },
}
export type State = {
	schemaVersion: number,
	fellowshipId: string,
	stock: { [string]: number },
	receipts: { Receipt },
	withdrawals: { Withdrawal },
	log: { Entry },
	operations: { [string]: Operation },
	operationOrder: { string },
	lastClockSec: number,
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}
export type Config = {
	maxKinds: number,
	maxStack: number,
	maxReceipts: number,
	maxReceiptsPerOwner: number,
	maxLog: number,
	maxWithdrawals: number,
	daySec: number,
	memberDailyWithdrawal: number,
	healRetentionSec: number,
	receiptTtlSec: number,
	maxOperations: number,
	maxOperationsPerActor: number,
	maxId: number,
	maxTime: number,
	maxMembers: number,
	roles: { [string]: boolean },
	privilegedRoles: { [string]: boolean },
}
function System.guildbank(config: Config)
	emptyState = function GuildBankCore.emptyState(fellowshipId: unknown): State?
	projectState = function GuildBankCore.projectState(value: unknown): State?
	knowsOperation = function GuildBankCore.knowsOperation(value: unknown, opId: unknown): boolean
	receiptsFor = function GuildBankCore.receiptsFor(value: unknown, ownerId: unknown): { Receipt }?
	apply = function GuildBankCore.apply(previous: unknown, commandValue: unknown, nowSecValue: unknown): Result
```

## `core.social.guildhome`

[Source](../src/core/social/guildhome.luau)

```luau
export type Slot = { id: string, hubId: string, realmId: string, label: string }
export type Config = { maxIdLength: number, maxLabelLength: number, maxSlots: number, realms: { [string]: boolean } }
function Homes.guildhome(config: Config)
	slots = function Core.slots(catalog: unknown): { Slot }?
	slotFor = function Core.slotFor(catalog: unknown, realmId: unknown): Slot?
```

## `core.social.guildledger`

[Source](../src/core/social/guildledger.luau)

```luau
export type Pending = { fellowshipId: string, materialId: string, count: number, startedAtSec: number }
export type Ledger = {
	schemaVersion: number,
	pending: { [string]: Pending },
	unacked: { [string]: string },
}
export type Limits = { maxItemCount: number, maxInventoryEntries: number }
export type Receipt = { receiptId: string, ownerId: number, materialId: string, count: number, issuedAtSec: number? }
export type ProfileInput = { inventory: unknown, guildBank: unknown }
export type Config<T> = {
	readProfile: (T) -> ProfileInput,
	writeProfile: (T, Vault.Inventory?, Ledger) -> T,
	maxUnacked: number,
	withdrawRoom: number,
	maxPending: number,
	maxId: number,
	maxCount: number,
	maxTime: number,
	healRetentionSec: number,
}
function System.guildledger<T>(config: Config<T>)
	emptyLedger = function GuildBankLedgerCore.emptyLedger(): Ledger
	projectLedger = function GuildBankLedgerCore.projectLedger(value: unknown): Ledger?
	beginDeposit = function GuildBankLedgerCore.beginDeposit(
			profile: T,
			opId: string,
			fellowshipId: string,
			materialId: string,
			count: number,
			nowSec: number,
			limits: Limits
		): (T?, string?)
	settle = function GuildBankLedgerCore.settle(profile: T, opId: string): (T?, string?)
	refund = function GuildBankLedgerCore.refund(profile: T, opId: string, limits: Limits): (T?, string?)
	claim = function GuildBankLedgerCore.claim(
			profile: T,
			receipt: unknown,
			ownerId: number,
			fellowshipId: string,
			limits: Limits
		): (T?, string?)
	acked = function GuildBankLedgerCore.acked(profile: T, receiptIds: { string }): (T?, string?)
	claimed = function GuildBankLedgerCore.claimed(profile: T, receiptId: string): boolean
	canWithdraw = function GuildBankLedgerCore.canWithdraw(profile: T): boolean
```

## `core.social`

[Source](../src/core/social/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.social.AlliesQualificationKind` = `core.social.allies.QualificationKind`
- `core.social.AlliesEntry` = `core.social.allies.Entry`
- `core.social.AlliesState` = `core.social.allies.State`
- `core.social.AlliesPolicy` = `core.social.allies.Policy`
- `core.social.AlliesResult` = `core.social.allies.Result`
- `core.social.AlliesQualifyEvent` = `core.social.allies.QualifyEvent`
- `core.social.AlliesReconcileEvent` = `core.social.allies.ReconcileEvent`
- `core.social.AlliesEvent` = `core.social.allies.Event`
- `core.social.AlliesAuthority` = `core.social.allies.Authority`
- `core.social.AlliesConfig` = `core.social.allies.Config`
- `core.social.ChronicleActiveStatus` = `core.social.chronicle.ActiveStatus`
- `core.social.ChronicleTerminalStatus` = `core.social.chronicle.TerminalStatus`
- `core.social.ChronicleDefinition` = `core.social.chronicle.Definition`
- `core.social.ChronicleActiveVow` = `core.social.chronicle.ActiveVow`
- `core.social.ChronicleDeed` = `core.social.chronicle.Deed`
- `core.social.ChronicleState` = `core.social.chronicle.State`
- `core.social.ChronicleApplied` = `core.social.chronicle.Applied`
- `core.social.ChronicleRejected` = `core.social.chronicle.Rejected`
- `core.social.ChronicleResult` = `core.social.chronicle.Result`
- `core.social.ChronicleAccessPolicy` = `core.social.chronicle.AccessPolicy`
- `core.social.ChronicleContributionAuthority` = `core.social.chronicle.ContributionAuthority`
- `core.social.ChronicleEvent` = `core.social.chronicle.Event`
- `core.social.ChronicleConfig` = `core.social.chronicle.Config`
- `core.social.FellowshipMember` = `core.social.fellowship.Member`
- `core.social.FellowshipInvite` = `core.social.fellowship.Invite`
- `core.social.FellowshipCreed` = `core.social.fellowship.Creed`
- `core.social.FellowshipCreedDraft` = `core.social.fellowship.CreedDraft`
- `core.social.FellowshipFormationRequest` = `core.social.fellowship.FormationRequest`
- `core.social.FellowshipEvent` = `core.social.fellowship.Event`
- `core.social.FellowshipEventDraft` = `core.social.fellowship.EventDraft`
- `core.social.FellowshipAudit` = `core.social.fellowship.Audit`
- `core.social.FellowshipState` = `core.social.fellowship.State`
- `core.social.FellowshipFoundRequest` = `core.social.fellowship.FoundRequest`
- `core.social.FellowshipResult` = `core.social.fellowship.Result`
- `core.social.FellowshipConfig` = `core.social.fellowship.Config`
- `core.social.FormationFounder` = `core.social.formation.Founder`
- `core.social.FormationState` = `core.social.formation.State`
- `core.social.FormationEventDraft` = `core.social.formation.EventDraft`
- `core.social.FormationEvent` = `core.social.formation.Event`
- `core.social.FormationStartRequest` = `core.social.formation.StartRequest`
- `core.social.FormationResult` = `core.social.formation.Result`
- `core.social.FormationConfig` = `core.social.formation.Config`
- `core.social.GroupRelations` = `core.social.group.Relations`
- `core.social.GroupAdmission` = `core.social.group.Admission`
- `core.social.GroupTicket` = `core.social.group.Ticket`
- `core.social.GroupState` = `core.social.group.State`
- `core.social.GroupResult` = `core.social.group.Result`
- `core.social.GroupDecision` = `core.social.group.Decision`
- `core.social.GroupRequest` = `core.social.group.Request`
- `core.social.GroupAuthority` = `core.social.group.Authority`
- `core.social.GroupMemberEvent` = `core.social.group.MemberEvent`
- `core.social.GroupReconcileEvent` = `core.social.group.ReconcileEvent`
- `core.social.GroupEvent` = `core.social.group.Event`
- `core.social.GroupConfig` = `core.social.group.Config`
- `core.social.GuildbankReceipt` = `core.social.guildbank.Receipt`
- `core.social.GuildbankOperation` = `core.social.guildbank.Operation`
- `core.social.GuildbankEntry` = `core.social.guildbank.Entry`
- `core.social.GuildbankWithdrawal` = `core.social.guildbank.Withdrawal`
- `core.social.GuildbankCommand` = `core.social.guildbank.Command`
- `core.social.GuildbankState` = `core.social.guildbank.State`
- `core.social.GuildbankResult` = `core.social.guildbank.Result`
- `core.social.GuildbankConfig` = `core.social.guildbank.Config`
- `core.social.GuildhomeSlot` = `core.social.guildhome.Slot`
- `core.social.GuildhomeConfig` = `core.social.guildhome.Config`
- `core.social.GuildledgerPending` = `core.social.guildledger.Pending`
- `core.social.GuildledgerLedger` = `core.social.guildledger.Ledger`
- `core.social.GuildledgerLimits` = `core.social.guildledger.Limits`
- `core.social.GuildledgerReceipt` = `core.social.guildledger.Receipt`
- `core.social.GuildledgerProfileInput` = `core.social.guildledger.ProfileInput`
- `core.social.GuildledgerConfig` = `core.social.guildledger.Config<T>`
- `core.social.MembershipLootMode` = `core.social.membership.LootMode`
- `core.social.MembershipMember` = `core.social.membership.Member`
- `core.social.MembershipInvite` = `core.social.membership.Invite`
- `core.social.MembershipLeaderTransfer` = `core.social.membership.LeaderTransfer`
- `core.social.MembershipState` = `core.social.membership.State`
- `core.social.MembershipResult` = `core.social.membership.Result`
- `core.social.MembershipConfig` = `core.social.membership.Config`
- `core.social.MembershipCore` = `core.social.membership.Core`
- `core.social.NotesNote` = `core.social.notes.Note`
- `core.social.NotesState` = `core.social.notes.State`
- `core.social.NotesResult` = `core.social.notes.Result`
- `core.social.NotesPhrase` = `core.social.notes.Phrase`
- `core.social.NotesCatalog` = `core.social.notes.Catalog`
- `core.social.NotesDelivery` = `core.social.notes.Delivery`
- `core.social.NotesConfig` = `core.social.notes.Config`
- `core.social.ProfileFellowshipIdentity` = `core.social.profile.FellowshipIdentity`
- `core.social.ProfileState` = `core.social.profile.State`
- `core.social.ProfileConfig` = `core.social.profile.Config`
- `core.social.RallyRow` = `core.social.rally.Row`
- `core.social.RallyConfig` = `core.social.rally.Config`
- `core.social.RosterMember` = `core.social.roster.Member`
- `core.social.RosterParty` = `core.social.roster.Party`
- `core.social.RosterActor` = `core.social.roster.Actor`
- `core.social.RosterRuntime` = `core.social.roster.Runtime<S>`
- `core.social.RosterResult` = `core.social.roster.Result<S, A>`
- `core.social.RosterConfig` = `core.social.roster.Config<S, A>`
- `core.social.RosterPoint` = `core.social.roster.Point`
- `core.social.RosterPresence` = `core.social.roster.Presence`
- `core.social.RosterRewardParty` = `core.social.roster.RewardParty`
- `core.social.RosterXpEvent` = `core.social.roster.XpEvent`
- `core.social.RosterContributionEvent` = `core.social.roster.ContributionEvent<K>`
- `core.social.RosterShare` = `core.social.roster.Share`
- `core.social.RosterContribution` = `core.social.roster.Contribution<K>`
- `core.social.RosterSharingConfig` = `core.social.roster.SharingConfig<K>`
- `core.social.RosterSharing` = `core.social.roster.Sharing<K>`
- `core.social.WarbandParty` = `core.social.warband.Party`
- `core.social.WarbandUnit` = `core.social.warband.Unit`
- `core.social.WarbandInvite` = `core.social.warband.Invite`
- `core.social.WarbandTransfer` = `core.social.warband.Transfer`
- `core.social.WarbandOrder` = `core.social.warband.Order`
- `core.social.WarbandState` = `core.social.warband.State`
- `core.social.WarbandEvent` = `core.social.warband.Event`
- `core.social.WarbandParties` = `core.social.warband.Parties`
- `core.social.WarbandResult` = `core.social.warband.Result`
- `core.social.WarbandConfig` = `core.social.warband.Config`

```luau
export type API = {
	read allies: typeof(Allies),
	read chronicle: typeof(Chronicle),
	read fellowship: typeof(Fellowship),
	read formation: typeof(Formation),
	read group: typeof(Group),
	read guildbank: typeof(Guildbank),
	read guildhome: typeof(Guildhome),
	read guildledger: typeof(Guildledger),
	read membership: typeof(Membership),
	read notes: typeof(Notes),
	read profile: typeof(Profile),
	read rally: typeof(Rally),
	read roster: typeof(Roster),
	read warband: typeof(Warband),
}
allies = require("./social/allies")
chronicle = require("./social/chronicle")
fellowship = require("./social/fellowship")
formation = require("./social/formation")
group = require("./social/group")
guildbank = require("./social/guildbank")
guildhome = require("./social/guildhome")
guildledger = require("./social/guildledger")
membership = require("./social/membership")
notes = require("./social/notes")
profile = require("./social/profile")
rally = require("./social/rally")
roster = require("./social/roster")
warband = require("./social/warband")
```

## `core.social.membership`

[Source](../src/core/social/membership.luau)

```luau
export type LootMode = "round_robin" | "need_greed"
export type Member = {
	accountId: string,
	characterId: string?,
	joinedAt: number,
	absentSince: number?,
}
export type Invite = {
	accountId: string,
	invitedBy: string,
	at: number,
}
export type LeaderTransfer = { accountId: string, by: string, at: number }
export type State = {
	partyId: string,
	realmId: string,
	leaderId: string,
	leaderTransfer: LeaderTransfer?,
	members: { Member },
	invites: { Invite },
	lootMode: LootMode,
	lootCursor: string?,
	createdAt: number,
	lastAt: number,
	disbandedAt: number?,
}
export type Result = {
	state: State,
	replayed: boolean,
}
export type Config = {
	maxMembers: number,
	minimumPartyMembers: number,
	disconnectGraceSec: number,
	leaderSuccessionSec: number,
	leaderTransferTtlSec: number,
	inviteTtlSec: number,
	maxText: number,
	maxAt: number,
	realms: { [string]: boolean },
	defaultLootMode: LootMode,
}
export type Core = {
	read projectState: (unknown) -> (State?, string?),
	read open: (unknown) -> (Result?, string?),
	read invite: (unknown, unknown) -> (Result?, string?),
	read accept: (unknown, unknown) -> (Result?, string?),
	read decline: (unknown, unknown) -> (Result?, string?),
	read leave: (unknown, unknown) -> (Result?, string?),
	read kick: (unknown, unknown) -> (Result?, string?),
	read transferLeader: (unknown, unknown) -> (Result?, string?),
	read acceptLeaderTransfer: (unknown, unknown) -> (Result?, string?),
	read disband: (unknown, unknown) -> (Result?, string?),
	read setLootMode: (unknown, unknown) -> (Result?, string?),
	read markAbsent: (unknown, unknown) -> (Result?, string?),
	read markPresent: (unknown, unknown) -> (Result?, string?),
	read sweep: (unknown, unknown) -> (Result?, string?),
}
function System.membership(config: Config)
	projectState = function PartyCore.projectState(value: unknown): (State?, string?)
	open = function PartyCore.open(requestValue: unknown): (Result?, string?)
	invite = function PartyCore.invite(stateValue: unknown, requestValue: unknown): (Result?, string?)
	accept = function PartyCore.accept(stateValue: unknown, requestValue: unknown): (Result?, string?)
	decline = function PartyCore.decline(stateValue: unknown, requestValue: unknown): (Result?, string?)
	leave = function PartyCore.leave(stateValue: unknown, requestValue: unknown): (Result?, string?)
	kick = function PartyCore.kick(stateValue: unknown, requestValue: unknown): (Result?, string?)
	transferLeader = function PartyCore.transferLeader(stateValue: unknown, requestValue: unknown): (Result?, string?)
	acceptLeaderTransfer = function PartyCore.acceptLeaderTransfer(stateValue: unknown, requestValue: unknown): (Result?, string?)
	disband = function PartyCore.disband(stateValue: unknown, requestValue: unknown): (Result?, string?)
	setLootMode = function PartyCore.setLootMode(stateValue: unknown, requestValue: unknown): (Result?, string?)
	markAbsent = function PartyCore.markAbsent(stateValue: unknown, requestValue: unknown): (Result?, string?)
	markPresent = function PartyCore.markPresent(stateValue: unknown, requestValue: unknown): (Result?, string?)
	sweep = function PartyCore.sweep(stateValue: unknown, requestValue: unknown): (Result?, string?)
```

## `core.social.notes`

[Source](../src/core/social/notes.luau)

```luau
export type Note = {
	id: string,
	fromUserId: number,
	fromName: string,
	phraseId: string,
	sentAtSec: number,
	read: boolean,
}
export type State = {
	schemaVersion: number,
	ownerUserId: number,
	notes: { Note },
	receiptOrder: { string },
}
export type Result = { ok: boolean, state: State?, changed: boolean, reason: string? }
export type Phrase = { id: string, text: string }
export type Catalog = { label: string, phrases: { Phrase } }
export type Delivery = { noteId: string, fromUserId: number, fromName: string, phraseId: string }
export type Config = {
	maxNotes: number,
	maxNameLength: number,
	maxIdLength: number,
	maxPhraseIdLength: number,
	maxPhraseTextLength: number,
	maxReceipts: number,
	maxPhrases: number,
	noteTtlSec: number,
	maxTime: number,
	presetLabel: string,
}
function System.notes(config: Config)
	emptyState = function PhraseNoteCore.emptyState(ownerUserId: unknown): State?
	projectState = function PhraseNoteCore.projectState(value: unknown): State?
	phrases = function PhraseNoteCore.phrases(catalog: unknown): { Phrase }?
	deliver = function PhraseNoteCore.deliver(previous: unknown, request: unknown, nowSecValue: unknown): Result
	markRead = function PhraseNoteCore.markRead(previous: unknown, noteId: unknown): Result
	live = function PhraseNoteCore.live(notes: { Note }, nowSec: number): { Note }
```

## `core.social.profile`

[Source](../src/core/social/profile.luau)

```luau
export type FellowshipIdentity = {
	fellowshipId: string,
	nameId: string,
	realmId: string,
	memberUserId: number,
	lastKnownStewardUserId: number,
	observedRevision: number,
}
export type State =
	{ fellowship: FellowshipIdentity | false, recentAllies: Allies.State, vowChronicle: Chronicle.State }
export type Config = {
	maxId: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	definitions: { Chronicle.Definition },
	emptyAllies: (unknown) -> Allies.State?,
	projectAllies: (unknown) -> Allies.State?,
	emptyChronicle: (unknown) -> Chronicle.State?,
	projectChronicle: (unknown, unknown) -> Chronicle.State?,
}
function Profiles.profile(config: Config)
	default = function(userId: unknown, characterId: unknown): State?
	project = function(value: unknown, userId: unknown, characterId: unknown): State?
```

## `core.social.rally`

[Source](../src/core/social/rally.luau)

```luau
export type Row = {
	objectiveId: string,
	objectiveKind: string,
	titleId: string,
	landmarkId: string,
	zoneId: string,
	realmId: string,
	expiresAtSec: number,
}
export type Config = {
	maxRows: number,
	maxTime: number,
	maxId: number,
	kinds: { [string]: boolean },
	titles: { [string]: boolean },
	landmarks: { [string]: boolean },
	realms: { [string]: boolean },
	sharedRealm: string,
}
function Boards.rally(config: Config)
	project = function(source: unknown, zone: unknown, realm: unknown, now: unknown): { Row }?
```

## `core.social.roster`

[Source](../src/core/social/roster.luau)

```luau
export type Member = { accountId: string, characterId: string? }
export type Party = { partyId: string, realmId: string, disbandedAt: number?, members: { Member } }
export type Actor = { id: string, characterId: string?, realm: string?, partyId: string? }
export type Runtime<S> = { state: S, tick: number }
export type Result<S, A> = { parties: { [string]: Runtime<S> }, actors: { [string]: A } }
export type Config<S, A> = {
	project: (unknown) -> S?,
	party: (S) -> Party,
	lootCursor: (S) -> string?,
	withLootCursor: (S, string?) -> S,
	actor: (A) -> Actor,
	withParty: (A, string?) -> A,
	subject: (string) -> string,
}
export type Point = { read x: number, read y: number, read z: number }
export type Presence = { [string]: Point }
export type RewardParty = {
	read realmId: string,
	read disbandedAt: number?,
	read members: { read [number]: { read accountId: string, read absentSince: number? } },
}
export type XpEvent = { eventId: string, at: number, origin: Point, amount: number, groupBonus: number? }
export type ContributionEvent<K> = { eventId: string, at: number, origin: Point, kind: K, units: number }
export type Share = { read accountId: string, read amount: number }
export type Contribution<K> = {
	read eventId: string,
	read kind: K,
	read accountId: string,
	read realmId: string,
	read units: number,
	read at: number,
}
export type SharingConfig<K> = {
	read projectParty: (unknown) -> (RewardParty?, string?),
	read contributionKind: (string) -> (K & string)?,
	read eventIdFor: (eventId: string, accountId: string) -> string,
	read radius: number,
	read maxCoordinate: number,
	read maxText: number,
	read maxAt: number,
	read maxAmount: number,
	read maxUnits: number,
}
export type Sharing<K> = {
	read projectPresence: (unknown) -> (Presence?, string?),
	read eligible: (party: unknown, origin: unknown, presence: unknown) -> ({ string }?, string?),
	read shareXp: (party: unknown, event: unknown, presence: unknown) -> ({ Share }?, string?),
	read splitContribution: (party: unknown, event: unknown, presence: unknown) -> ({ Contribution<K> }?, string?),
}
function System.roster<S, A>(config: Config<S, A>)
	reduce = function reduce(
			parties: { [string]: Runtime<S> },
			actors: { [string]: A },
			raw: unknown,
			tick: number
		): Result<S, A>?
	subject = config.subject
function System.sharing<K>(config: SharingConfig<K>): Sharing<K>
	projectPresence = function projectPresence(value: unknown): (Presence?, string?)
	eligible = function eligible(partyValue: unknown, origin: unknown, presence: unknown): ({ string }?, string?)
	shareXp = function shareXp(party: unknown, value: unknown, presence: unknown): ({ Share }?, string?)
	splitContribution = function splitContribution(party: unknown, value: unknown, presence: unknown): ({ Contribution<K> }?, string?)
```

## `core.social.shape`

[Source](../src/core/social/shape.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.social.shape.Raw` = `core.internal.shape.Raw`

```luau
function Shape.array<T>(value: unknown, project: (unknown) -> T?): { T }?
function Shape.boolean(value: unknown): boolean?
function Shape.dense(value: unknown, maximum: number): number?
function Shape.denseLength(value: unknown): number?
function Shape.exact(value: unknown, fields: { [string]: boolean }): boolean
freezeDeep = Value.freezeDeep
function Shape.freezeDeepWithKeys<T>(value: T): T
function Shape.map<K, V>(value: unknown, keyOf: (unknown) -> K?, valueOf: (unknown) -> V?): { [K]: V }?
function Shape.number(value: unknown): number?
function Shape.onlyFields(value: unknown, fields: { [string]: boolean }): boolean
function Shape.opaque(value: unknown, maximum: number): boolean
raw = Value.raw
function Shape.string(value: unknown): string?
function Shape.whole(value: unknown, minimum: number, maximum: number): boolean
```

## `core.social.warband`

[Source](../src/core/social/warband.luau)

```luau
export type Party = {
	realmId: string,
	leaderId: string,
	characterId: string,
	connected: boolean,
	absentSinceSec: number?,
	closed: boolean?,
}
export type Unit = { partyId: string, joinedAtSec: number, membershipRevision: number }
export type Invite = { byPartyId: string, expiresAtSec: number }
export type Transfer = { partyId: string, expiresAtSec: number }
export type Order = { kind: string, objectiveId: string, byPartyId: string, byActorId: string?, atSec: number }
export type State = {
	schemaVersion: number,
	warbandId: string,
	realmId: string,
	revision: number,
	lastClockSec: number,
	units: { Unit },
	commanderPartyId: string?,
	commanderAbsentSinceSec: number?,
	assistants: { string },
	invites: { [string]: Invite },
	transfer: Transfer?,
	order: Order?,
	rallyObjectiveId: string?,
	targetObjectiveId: string?,
	rallyByActorId: string?,
	targetByActorId: string?,
}
export type Event = {
	kind: string,
	actorPartyId: string,
	actorId: string,
	expectedRevision: number,
	targetPartyId: string?,
	membershipRevision: number?,
	orderKind: string?,
	objectiveId: string?,
}
export type Parties = { [string]: Party }
export type Result = { ok: boolean, state: State?, reason: string? }
export type Config = {
	maxParties: number,
	inviteSeconds: number,
	transferSeconds: number,
	successionSeconds: number,
	orders: { [string]: boolean },
	realms: { [string]: boolean },
	maxId: number,
	maxInteger: number,
	maxAssistants: number,
}
function System.warband(config: Config)
	project = function Core.project<T>(value: T): T?
	found = function Core.found(
			warbandId: string,
			partyId: string,
			party: Party,
			membershipRevision: number,
			now: number
		): Result
	transition = function Core.transition(previous: State, event: Event, parties: Parties, now: number): Result
	read = function Core.read(value: unknown): State?
```

## `core.stats`

[Source](../src/core/stats/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.stats.SheetValues` = `core.stats.sheet.Values`
- `core.stats.SheetEquipment` = `core.stats.sheet.Equipment`
- `core.stats.SheetContribution` = `core.stats.sheet.Contribution`
- `core.stats.SheetResolver` = `core.stats.sheet.Resolver`
- `core.stats.SheetTerm` = `core.stats.sheet.Term`
- `core.stats.SheetFormula` = `core.stats.sheet.Formula`
- `core.stats.SheetTier` = `core.stats.sheet.Tier`
- `core.stats.SheetHealth` = `core.stats.sheet.Health`
- `core.stats.SheetArmor` = `core.stats.sheet.Armor`
- `core.stats.SheetChanceInputs` = `core.stats.sheet.ChanceInputs`
- `core.stats.SheetConfig` = `core.stats.sheet.Config`
- `core.stats.SheetSheet` = `core.stats.sheet.Sheet`
- `core.stats.SheetRules` = `core.stats.sheet.Rules`

```luau
export type API = {
	read sheet: typeof(Sheet),
}
sheet = require("./stats/sheet")
```

## `core.stats.sheet`

[Source](../src/core/stats/sheet.luau)

```luau
export type Values = { [string]: number }
export type Equipment = { [string]: string }
export type Contribution = { slot: string, stats: unknown }
export type Resolver = (itemId: string) -> unknown
export type Term = { stat: string?, input: string?, per: number?, scale: number? }
export type Formula = { base: number?, terms: { Term }, mean: boolean?, scale: number?, cap: number? }
export type Tier = { levels: number, soft: Values?, hard: Values?, overSoft: number }
export type Health = { base: number, perLevel: number, stat: string? }
export type Armor = { stat: string, constant: number }
export type ChanceInputs = { [string]: Values? }
export type Config = {
	keys: { string },
	slotAccepts: (slot: string, category: string) -> boolean,
	tier: Tier,
	health: Health,
	armor: Armor,
	values: { [string]: Formula }?,
	chances: { [string]: Formula }?,
	base: ((level: number, subject: unknown) -> Values)?,
	effects: ((level: number, subject: unknown) -> Values)?,
	chanceInputs: ((subject: unknown, effective: Values, resolve: Resolver) -> ChanceInputs)?,
}
export type Sheet = {
	level: number,
	base: Values,
	gear: Values,
	effects: Values,
	total: Values,
	effective: Values,
	maxHealth: number,
	mitigation: number,
	chances: Values,
}
export type Rules = {
	read keys: { string },
	read level: (raw: unknown) -> number,
	read tierOf: (level: number) -> number,
	read zero: () -> Values,
	read sum: (left: Values, right: Values) -> Values,
	read aggregate: (equipment: Equipment?, resolve: (itemId: string) -> Contribution?) -> Values,
	read fromDefinitions: (equipment: Equipment?, resolve: Resolver) -> Values,
	read effective: (total: Values, level: number) -> Values,
	read maxHealth: (level: number, amount: number) -> number,
	read mitigation: (armor: number) -> number,
	read mitigate: (damage: number, armor: number) -> number,
	read value: (name: string, effective: Values, inputs: Values?) -> number,
	read chances: (effective: Values, subject: unknown, resolve: Resolver) -> Values,
	read forSubject: (subject: unknown, resolve: Resolver) -> Sheet,
}
function System.rules(config: Config): Rules
```

## `core.threat.contribution`

[Source](../src/core/threat/contribution.luau)

```luau
export type Point = { x: number, y: number?, z: number }
export type DungeonAdmission = { dungeonId: string, cycleId: string, characterId: string }
export type Relation = "self" | "ally" | "enemy"
export type Observation = {
	kind: string,
	sourceActorId: string,
	targetActorId: string,
	targetRelation: Relation,
	contested: boolean,
	targetEligible: boolean,
	attemptedAmount: number,
	effectiveAmount: number,
	eligibleAmountCap: number,
}
export type Credit = {
	category: string,
	amount: number,
	sourceActorId: string,
	targetActorId: string,
}
export type ActorContribution = {
	activeSec: number,
	firstActionSec: number?,
	lastActionSec: number?,
	interruptSec: number?,
	lastSeenSec: number?,
}
export type EndActor = {
	characterId: string,
	pos: { x: number, y: number?, z: number },
	distance: number,
	alive: boolean,
	defeatedAtSec: number?,
	dungeonAdmission: DungeonAdmission?,
}
export type Encounter = {
	startedAtSec: number,
	endedAtSec: number?,
	actors: { [string]: ActorContribution },
	endActors: { [string]: EndActor }?,
}
export type Participant = {
	hp: number,
	pos: Point,
	characterId: string?,
	defeatedAtSec: number?,
	dungeonAdmission: DungeonAdmission?,
}
export type Config = {
	read categories: { read [string]: string },
	read eligibleRelation: (Observation) -> boolean,
	read participationRadius: number,
	read inactiveSeconds: number,
	read recentDefeatSeconds: number,
	read rewardRadius: number,
	read shortEncounterSeconds: number,
	read actionSpanSeconds: number,
	read interruptActiveSeconds: number,
	read interruptKind: string,
}
function System.create(config: Config)
	asParticipant = function CombatContribution.asParticipant(actor: Participant): Participant
	record = function CombatContribution.record(encounter: Encounter?, actorId: string, kind: string, nowSec: number): Encounter
	observe = function CombatContribution.observe<Actor>(
			encounter: Encounter?,
			actors: { [string]: Actor },
			participant: (Actor) -> Participant,
			center: Point,
			nowSec: number,
			dt: number
		): Encounter?
	finish = function CombatContribution.finish<Actor>(
			encounter: Encounter?,
			nowSec: number,
			actors: { [string]: Actor },
			participant: (Actor) -> Participant,
			center: Point
		): Encounter?
	eligibleAtEnd = function CombatContribution.eligibleAtEnd(encounter: Encounter?, actorId: string, characterId: string): boolean
	eligible = function CombatContribution.eligible(
			encounter: Encounter?,
			actorId: string,
			distance: number,
			aliveOrRecent: boolean
		): boolean
```

## `core.threat`

[Source](../src/core/threat/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.threat.ContributionPoint` = `core.threat.contribution.Point`
- `core.threat.ContributionDungeonAdmission` = `core.threat.contribution.DungeonAdmission`
- `core.threat.ContributionRelation` = `core.threat.contribution.Relation`
- `core.threat.ContributionObservation` = `core.threat.contribution.Observation`
- `core.threat.ContributionCredit` = `core.threat.contribution.Credit`
- `core.threat.ContributionActorContribution` = `core.threat.contribution.ActorContribution`
- `core.threat.ContributionEndActor` = `core.threat.contribution.EndActor`
- `core.threat.ContributionEncounter` = `core.threat.contribution.Encounter`
- `core.threat.ContributionParticipant` = `core.threat.contribution.Participant`
- `core.threat.ContributionConfig` = `core.threat.contribution.Config`
- `core.threat.TableConfig` = `core.threat.table.Config`
- `core.threat.TableState` = `core.threat.table.State`
- `core.threat.TableCandidate` = `core.threat.table.Candidate`
- `core.threat.TablePruned` = `core.threat.table.Pruned`

```luau
export type API = {
	read contribution: typeof(Contribution),
	read table: typeof(Table),
}
contribution = require("./threat/contribution")
table = require("./threat/table")
```

## `core.threat.table`

[Source](../src/core/threat/table.luau)

```luau
export type Config = { meleeTakeover: number, rangedTakeover: number, tauntLead: number }
export type State = { threat: { [string]: number }, targetActorId: string }
export type Candidate = { alive: boolean, eligible: boolean, insideLeash: boolean }
export type Pruned = { removed: { string }, outsideLeash: { string }, wasEngaged: boolean }
function Threat.empty(): State
	threat = {}
	targetActorId = ""
function Threat.prune(state: State, candidates: { [string]: Candidate }): (State, Pruned)
	threat = kept
	targetActorId = bestActorId
	removed = removed
	outsideLeash = outsideLeash
	wasEngaged = state.targetActorId ~= "" or next(source) ~= nil
function Threat.remove(state: State, actorId: string): State
	threat = threat
	targetActorId = Threat.targetFor(threat)
function Threat.rules(config: Config)
	add = function add(state: State, actorId: string, amount: number, inMelee: boolean): (State, boolean)
	taunt = function taunt(state: State, actorId: string): State
function Threat.targetFor(threat: { [string]: number }): string
```

## `core.trade.exchange`

[Source](../src/core/trade/exchange.luau)

```luau
export type Stack = { itemId: string, count: number }
export type Offer = { coin: number, items: { Stack } }
export type Phase = "open" | "locked" | "confirmed" | "settled" | "cancelled"
export type State = {
	tradeId: string,
	expiresAt: number,
	players: { number },
	phase: Phase,
	revision: number,
	offers: { [number]: Offer },
	locks: { [number]: boolean },
	confirms: { [number]: boolean },
}
export type Config = {
	maxItems: number,
	maxCount: number,
	maxCoin: number,
	maxUserId: number,
	maxRevision: number,
	idLimit: number,
}
function Trade.exchange(config: Config)
	offer = function Core.offer(value: unknown): Offer?
	empty = function Core.empty(tradeId: string, firstUserId: number, secondUserId: number): State?
	step = function Core.step(state: State, actorId: number, commandValue: unknown): (State?, string?)
	settled = function Core.settled(state: State): State?
```

## `core.trade`

[Source](../src/core/trade/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.trade.ExchangeStack` = `core.trade.exchange.Stack`
- `core.trade.ExchangeOffer` = `core.trade.exchange.Offer`
- `core.trade.ExchangePhase` = `core.trade.exchange.Phase`
- `core.trade.ExchangeState` = `core.trade.exchange.State`
- `core.trade.ExchangeConfig` = `core.trade.exchange.Config`
- `core.trade.ReceiptRecord` = `core.trade.receipt.Record<K>`
- `core.trade.ReceiptProjected` = `core.trade.receipt.Projected`
- `core.trade.ReceiptWire` = `core.trade.receipt.Wire`
- `core.trade.ReceiptPointer` = `core.trade.receipt.Pointer`
- `core.trade.ReceiptConfig` = `core.trade.receipt.Config`

```luau
export type API = {
	read exchange: typeof(Exchange),
	read receipt: typeof(Receipt),
}
exchange = require("./trade/exchange")
receipt = require("./trade/receipt")
```

## `core.trade.receipt`

[Source](../src/core/trade/receipt.luau)

```luau
export type Record<K> = {
	tradeId: string,
	players: { number },
	offers: { [K]: Exchange.Offer },
	characters: { [K]: string },
	revision: number,
	expiresAt: number,
	phase: "prepared" | "committed" | "resolved" | "cancelled",
	grants: { [K]: boolean? },
}
export type Projected = Record<number>
export type Wire = Record<string>
export type Pointer = { tradeId: string, receipt: Wire }
export type Config = {
	offer: (unknown) -> Exchange.Offer?,
	tradeIdLimit: number,
	characterIdLimit: number,
	maxUserId: number,
	maxRevision: number,
	maxTimestamp: number,
	maxPointers: number,
}
function Receipts.receipts(config: Config)
	project = function Receipt.project(value: unknown): Projected?
	wire = function Receipt.wire(raw: unknown): Wire?
	pointers = function Receipt.pointers(value: unknown): { [string]: Pointer }?
```

## `core.vendors.exchange`

[Source](../src/core/vendors/exchange.luau)

```luau
export type Inventory = { [string]: number }
export type Account = { gold: number, inventory: Inventory }
export type Ware = { itemId: string, price: number, stock: number? }
export type Vendor = { id: string, npcId: string, wares: { Ware } }
export type Decision = {
	ok: boolean,
	reason: string?,
	itemId: string?,
	quantity: number?,
	price: number?,
	gold: number?,
	action: string?,
}
export type Receipt = { id: number, itemId: string, quantity: number, unitPrice: number, expiresAt: number }
export type State = {
	stock: { [string]: { [string]: number } },
	buyback: { [string]: { Receipt } },
	nextReceipt: number,
}
export type Config = {
	maxQuantity: number,
	maxStack: number,
	exists: (string) -> boolean,
	sellValue: (string) -> number?,
	add: (Inventory, string, number) -> Inventory,
	remove: (Inventory, string, number) -> (Inventory, boolean),
	canCarry: (Inventory, Inventory, string?) -> boolean,
	buybackLimit: number,
	buybackSeconds: number,
}
function Exchange.empty(): State
function Exchange.vendor(config: Config)
	validateVendor = function validateVendor(value: unknown): (boolean, string?)
	buy = function buy(
			account: Account,
			vendor: Vendor,
			itemId: unknown,
			quantity: unknown,
			bag: string?
		): (Account, Decision)
	sell = function sell(account: Account, vendor: Vendor, itemId: unknown, quantity: unknown): (Account, Decision)
	buyStock = function buyStock(
			state: State,
			account: Account,
			vendor: Vendor,
			itemId: unknown,
			quantity: unknown,
			bag: string?
		): (State, Account, Decision)
	sellBack = function sellBack(
			state: State,
			account: Account,
			vendor: Vendor,
			sender: string,
			itemId: unknown,
			quantity: unknown,
			now: number
		): (State, Account, Decision)
	buyBack = function buyBack(
			state: State,
			account: Account,
			sender: string,
			receiptId: number,
			quantity: unknown,
			bag: string?,
			now: number
		): (State, Account, Decision)
```

## `core.vendors`

[Source](../src/core/vendors/init.luau)

Types declared in another module, as `alias` = `declaration`:

- `core.vendors.ExchangeInventory` = `core.vendors.exchange.Inventory`
- `core.vendors.ExchangeAccount` = `core.vendors.exchange.Account`
- `core.vendors.ExchangeWare` = `core.vendors.exchange.Ware`
- `core.vendors.ExchangeVendor` = `core.vendors.exchange.Vendor`
- `core.vendors.ExchangeDecision` = `core.vendors.exchange.Decision`
- `core.vendors.ExchangeReceipt` = `core.vendors.exchange.Receipt`
- `core.vendors.ExchangeState` = `core.vendors.exchange.State`
- `core.vendors.ExchangeConfig` = `core.vendors.exchange.Config`

```luau
export type API = {
	read exchange: typeof(Exchange),
}
exchange = require("./vendors/exchange")
```

## `kernel.codec`

[Source](../src/kernel/codec.luau)

```luau
export type Decoder<T> = (unknown) -> (T?, string?)
export type Record<T> = { read copy: Decoder<T>, read equal: (T, T) -> boolean }
export type Versioned<T> = {
	read version: number,
	read fields: { [string]: boolean },
	read required: boolean?,
	read migrate: ((unknown) -> unknown)?,
	read decode: (Value.Raw) -> (T?, string?),
}
export type RequireField = <V>(V?, string) -> V
export type Limits = {
	read maxEntries: number,
	read maxDepth: number,
	read maxString: number,
	read maxKey: number,
	read maxBytes: number,
}
export type API = {
	read project: typeof(project),
	read versioned: typeof(versioned),
	read copyData: typeof(copyData),
	read equalData: typeof(equalData),
	read storable: typeof(storable),
}
function copyData(value: unknown): Result.Result<unknown>
function equalData(left: unknown, right: unknown): boolean
function project<T>(value: unknown, invalidRecord: string, build: (Value.Raw, RequireField) -> T): (T?, string?)
function storable(limits: Limits): (unknown) -> Result.Result<unknown>
function versioned<T>(config: Versioned<T>): Decoder<T>
```

## `kernel.event-log`

[Source](../src/kernel/event-log.luau)

```luau
export type State<E> = { events: { E } }
export type Projection<E, P> = { state: State<E>, value: P }
export type Change<E, P> = { state: State<E>, value: P, replayed: boolean }
export type Config<E, P> = {
	maxEvents: number?,
	maxId: number,
	duplicateIds: ("deduplicate" | "refuse")?,
	projectRecord: ((unknown) -> unknown)?,
	decode: Codec.Decoder<E>,
	identity: (E) -> string,
	equal: (E, E) -> boolean,
	seed: () -> P,
	apply: (P, E, { read [number]: E }) -> (P?, string?),
}
function create<E, P>(config: Config<E, P>)
	append = function append(state: State<E>, raw: unknown): Result.Result<Change<E, P>>
	project = function project(raw: unknown): Result.Result<Projection<E, P>>
	replay = function replay(raw: unknown): Result.Result<Projection<E, P>>
	snapshot = function snapshot(state: State<E>): Result.Result<State<E>>
```

## `kernel.lease`

[Source](../src/kernel/lease.luau)

```luau
export type Ownership = {
	revision: number,
	sessionId: string?,
	acquisitionId: string?,
	expiresAt: number,
}
export type State = Ownership & { fence: number? }
export type Grant = { read state: State, read kind: "acquired" | "owned" | "renewed" | "released" }
export type Liveness = "alive" | "dead" | "unknown"
export type Acquire = {
	read sessionId: string,
	read acquisitionId: string,
	read now: number,
	read ttl: number,
	read liveness: Liveness?,
}
export type Expected = { read sessionId: string, read acquisitionId: string, read revision: number }
export type Renewal = Expected & { read now: number, read ttl: number }
export type Config = {
	read maxRevision: number,
	read maxTime: number,
	read sessionIdLimit: number,
	read acquisitionIdLimit: number,
	read integerTime: boolean,
	read fenced: boolean?,
}
export type Service = {
	read copy: (unknown) -> Result.Result<State>,
	read acquire: (unknown, Acquire) -> Result.Result<Grant>,
	read renew: (unknown, Renewal) -> Result.Result<Grant>,
	read release: (unknown, Expected) -> Result.Result<Grant>,
}
export type API = { read configure: typeof(configure), read withState: typeof(withState) }
function configure(config: Config): Service
function withState<T>(record: T & Ownership, state: State): T & Ownership
```

## `kernel.result`

[Source](../src/kernel/result.luau)

```luau
export type Success<T> = { read ok: true, read value: T }
export type Failure = { read ok: false, read reason: string, read detail: string? }
export type Result<T> = Success<T> | Failure
export type API = {
	read ok: typeof(ok),
	read fail: typeof(fail),
	read reason: typeof(reason),
	read unwrap: typeof(unwrap),
}
function fail(reason: string, detail: string?): Failure
	ok = false
	reason = function reason<T>(result: Result<T>): string?
	detail = detail
function ok<T>(value: T): Success<T>
	ok = true
	value = value
function reason<T>(result: Result<T>): string?
function unwrap<T>(result: Result<T>): T
```

## `kernel.schema-validator`

[Source](../src/kernel/schema-validator.luau)

```luau
export type Kind =
	"missing"
	| "unknown"
	| "type"
	| "empty"
	| "bounds"
	| "choice"
	| "pattern"
	| "duplicate"
	| "reference"
	| "rule"
export type Problem = { read kind: Kind, read path: string, read detail: string }
export type Report = { read ok: boolean, read problems: { Problem } }
export type Known = { read [string]: { read [string]: boolean } }
export type Context = { read problems: { Problem }, read known: Known }
export type Schema = {
	read optional: boolean,
	read check: (value: unknown, path: string, context: Context) -> (),
}
export type Text = { read max: number?, read pattern: string?, read allowEmpty: boolean? }
export type Number = { read min: number?, read above: number?, read max: number?, read whole: boolean? }
export type List = {
	read min: number?,
	read max: number?,
	read unique: boolean?,
	read uniqueBy: { string }?,
}
export type Map = { read key: Schema?, read min: number?, read max: number? }
export type Rule = (row: Value.Raw, report: (field: string, detail: string) -> ()) -> ()
export type Record = { read open: boolean?, read rule: Rule? }
export type Catalog = { read row: Schema, read key: string? }
export type API = {
	read text: typeof(text),
	read number: typeof(number),
	read flag: typeof(flag),
	read choice: typeof(choice),
	read reference: typeof(reference),
	read optional: typeof(optional),
	read list: typeof(list),
	read map: typeof(map),
	read record: typeof(record),
	read validate: typeof(validate),
	read validateCatalogs: typeof(validateCatalogs),
	read describe: typeof(describe),
}
function choice(values: { string }): Schema
function describe(report: Report): string
function flag(): Schema
function list(item: Schema, options: List?): Schema
function map(item: Schema, options: Map?): Schema
function number(options: Number?): Schema
function optional(schema: Schema): Schema
function record(fields: { [string]: Schema }, options: Record?): Schema
function reference(catalog: string): Schema
function text(options: Text?): Schema
function validate(schema: Schema, value: unknown, known: Known?): Report
function validateCatalogs(
	catalogs: { read [string]: Catalog },
	content: { read [string]: unknown },
	external: Known?
): Report
```

## `kernel.store`

[Source](../src/kernel/store.luau)

Types declared in another module, as `alias` = `declaration`:

- `kernel.store.Codec` = `kernel.codec.Record<T>`

```luau
export type Readback = unknown
export type Transform = (unknown) -> unknown
export type Reader = { read read: (string) -> Result.Result<Readback> }
export type Writer = { read update: (string, Transform) -> Result.Result<Readback> }
export type Port = Reader & Writer
export type Change = (current: unknown, now: number) -> (unknown, string?)
export type Transactor = (key: string, change: Change) -> Result.Result<Readback>
export type API = {
	read compareAndSwap: typeof(compareAndSwap),
	read committed: typeof(committed),
	read confirm: typeof(confirm),
	read transactor: typeof(transactor),
}
function committed<T>(readback: Readback, expected: T, codec: Codec<T>): Result.Result<T>
function compareAndSwap<T>(found: boolean, expected: T, desired: T, codec: Codec<T>): Transform
function confirm(reader: Reader, key: string, expected: Result.Result<unknown>): Result.Result<Readback>
function transactor(writer: Writer, clock: (() -> number)?): Transactor
```

## `kernel.value`

[Source](../src/kernel/value.luau)

```luau
export type Raw = { [unknown]: unknown }
export type MetatableProbe = typeof(setmetatable({}, {}))
export type API = {
	read raw: typeof(Value.raw),
	read record: typeof(Value.record),
	read finite: typeof(Value.finite),
	read nonempty: typeof(Value.nonempty),
	read whole: typeof(Value.whole),
	read opaque: typeof(Value.opaque),
	read identifier: typeof(Value.identifier),
	read dense: typeof(Value.dense),
	read freezeDeep: typeof(Value.freezeDeep),
	read hasMetatable: typeof(Value.hasMetatable),
}
function Value.dense(value: unknown, maximum: number, plain: boolean?): { unknown }?
function Value.finite(value: unknown): boolean
function Value.freezeDeep<T>(value: T): T
function Value.hasMetatable(value: unknown): boolean
function Value.identifier(value: unknown, limit: number): string?
function Value.nonempty(value: unknown): boolean
function Value.opaque(value: unknown, limit: number): string?
function Value.raw(value: unknown): Raw?
function Value.record(value: unknown, fields: { [string]: boolean }, required: boolean?, plain: boolean?): Raw?
function Value.whole(value: unknown, low: number, high: number): number?
```

## `roblox.bank`

[Source](../src/roblox/bank.luau)

```luau
export type Result = {
	read ok: boolean,
	read pending: boolean?,
	read reason: string?,
	read outcome: string?,
	read bank: Bank.State?,
}
export type Subject = { read UserId: number }
export type Point = { read x: number, read y: number, read z: number }
export type Location = { read placeId: string | number, read position: Point }
export type Banker = { read id: string, read placeId: string | number, read position: Point, read enabled: boolean }
export type Dependencies<P, C, S> = {
	profiles: S,
	contextFor: (number) -> C?,
	playerFor: (number) -> Subject?,
	positionFor: (number) -> Location?,
	bankerFor: (string) -> Banker?,
	canBank: (number, P, string, string) -> boolean,
	clock: () -> number,
	identity: ((Subject) -> number?)?,
}
export type Handle = { read intent: (Subject, unknown) -> Result, read forget: (number) -> () }
export type Site = { read id: string, read label: string, read placeId: string | number }
export type Item = { read label: string, read category: string }
export type ItemRow = { itemId: string, label: string, category: string, carried: number, stored: number }
export type Reply = { ok: boolean, reason: string?, kind: string, count: number, label: string? }
export type View = {
	bankerId: string,
	bankerLabel: string,
	available: boolean,
	items: { ItemRow },
	slotsUsed: number,
	slotCap: number,
	requestId: string,
	pending: Bank.Request | false,
	reply: Reply | false,
}
export type HubDependencies<P, C, S> = {
	read profiles: S,
	read contextFor: (number) -> C?,
	read playerFor: (number) -> Subject?,
	read positionFor: (number) -> Location?,
	read banker: () -> Site?,
	read bankerPositionFor: (string) -> Point?,
	read itemFor: (string) -> Item?,
	read bankable: ((string) -> boolean)?,
	read carried: (P) -> { [string]: number },
	read owns: (P, C) -> boolean,
	read sameSession: (C, C) -> boolean,
	read slotCap: number,
	read clock: () -> number,
	read newRequestId: () -> string,
	read identity: ((Subject) -> number?)?,
}
export type Hub = {
	read projection: (number) -> View?,
	read intent: (Subject, unknown) -> Result,
	read forget: (number) -> (),
}
export type Core<P> = {
	read request: (unknown) -> Bank.Request?,
	read project: (unknown) -> Bank.State?,
	read sameRequest: (Bank.Request, Bank.Request) -> boolean,
	read apply: (P, unknown) -> (P?, string?),
}
export type Config<P, C, S> = {
	read core: Core<P>,
	read read: (S, C) -> P?,
	read commit: (S, C, string, (P) -> (P?, string?)) -> Transfer.Result,
	read bank: (P) -> unknown,
	read transactionId: (number, string) -> string,
	read maxUserId: number,
	read maxReach: number,
	read rateWindowSec: number,
	read rateLimit: number,
}
export type Host<P, C, S> = {
	read create: (Dependencies<P, C, S>) -> (Handle?, string?),
	read hub: (HubDependencies<P, C, S>) -> (Hub?, string?),
	read reachable: (Location?, Banker?) -> boolean,
	read MAX_REACH: number,
	read RATE_LIMIT: number,
}
function configure<P, C, S>(config: Config<P, C, S>): Host<P, C, S>
	create = function BankService.create(raw: Deps): (Handle?, string?)
	hub = function BankService.hub(deps: HubDependencies<P, C, S>): (Hub?, string?)
```

## `roblox.camera`

[Source](../src/roblox/camera.luau)

```luau
export type Spring = { position: number, velocity: number }
export type Obstruction = {
	anchored: boolean,
	transparency: number,
	collidable: boolean,
	structural: boolean,
	actor: boolean,
	effect: boolean,
}
export type Tuning = {
	MIN_ZOOM: number,
	MAX_ZOOM: number,
	CLASSIC_MIN_ZOOM: number,
	CLASSIC_MAX_ZOOM: number,
	SHOULDER_RIGHT: number,
	SHOULDER_UP: number,
	BASE_FOV: number,
	MAX_FOV_WIDEN: number,
	SPRINT_SPEED_RATIO: number,
	STRUCTURE_ALPHA: number,
	OBSTRUCTION_OMEGA: number,
	OBSTRUCTION_PADDING: number,
	SPRINT_LEAD: number,
	SPRINT_SPAN: number,
}
export type Subject = { right: number, up: number, forward: number, radius: number }
ENCOUNTER_FALLBACK = 165
ENCOUNTER_YAWS = table.freeze({ 45, 75, 30 })
function Module.chooseFit<T>(pitches: { number }, yaws: { number }, observe: (number, number) -> (T, number, number)): T?
function Module.create(tuning: Tuning)
	zoomLimits = function Camera.zoomLimits(classic: boolean): (number, number)
	isCameraStructure = function Camera.isCameraStructure(part: Obstruction): boolean
	smoothObstruction = function Camera.smoothObstruction(previous: number, limit: number, dt: number): number
	obstructedDistance = function Camera.obstructedDistance(distance: number, hitDistance: number?): number
	newSpring = function Camera.newSpring(position: number): Spring
	springStep = function Camera.springStep(spring: Spring, target: number, omega: number, dt: number): Spring
	shoulderOffset = function Camera.shoulderOffset(blend: number): (number, number)
	sprintWiden = function Camera.sprintWiden(speed: number, walkSpeed: number, autoRun: boolean): number
	fovTarget = function Camera.fovTarget(widen: number): number
	yields = function Camera.yields(cameraIsCustom: boolean, scriptedStateActive: boolean, classic: boolean): boolean
function Module.encounterYaws(side: number, preferred: { number }?, fallback: (number | false)?): { number }
function Module.fitDistance(subjects: { Subject }, aspect: number, verticalFov: number, coverage: number): number
```

## `roblox.character-admission`

[Source](../src/roblox/character-admission.luau)

```luau
export type Subject = { read Character: unknown, read UserId: number, read Name: string? }
export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type ProfileFacts = { read userId: number, read characterId: string, read version: number }
export type CharacterOutcome<F> = {
	read ok: boolean,
	read reason: string?,
	read profile: F?,
	read lease: { read revision: number }?,
	read context: Context?,
	read releaseReason: string?,
}
export type Route = {
	read userId: number,
	read characterId: string,
	read destinationId: string,
	read routeId: string,
	read fence: number,
	read sourcePlaceId: number?,
}
export type Snapshot = {
	read userId: number,
	read characterId: string,
	read destinationId: string?,
	read routeId: string,
	read fence: number,
}
export type Runtime<P> = {
	read phase: "character_admission_started",
	read dispose: () -> boolean,
	read cleanup: (P, boolean?) -> boolean,
	read isAdmitted: (P) -> boolean,
	read previewDeparture: (P) -> { read userId: number, read characterId: string, read fence: number }?,
	read prepareReturn: (P) -> (Snapshot?, Snapshot?),
	read recover: (P, unknown) -> boolean,
}
export type Refused = { read phase: "character_admission_refused", read reason: string? }
export type Dependencies<P, F> = NativePorts<P & Subject, F>
export type NativePorts<P, F> = {
	zoneKey: string,
	placeId: number,
	localScenarioCapability: boolean?,
	sessionId: string,
	timing: {
		clock: () -> number,
		publish: (P, string) -> (),
		storePrefix: string?,
		observe: (((Stores.Observation) -> ()) -> () -> ())?,
	}?,
	stage: ((P, string) -> ())?,
	routing: { projectPolicy: index<Routing.API, "projectPolicy">, accept: index<Routing.API, "accept"> },
	routingContent: { binding: unknown, budget: unknown, handoff: unknown, refusals: unknown, unroutedChannels: unknown },
	catalog: { destinations: unknown },
	reclaim: { attempts: number, seconds: number, wait: (number) -> () }?,
	clear: (P) -> boolean,
	preflight: (P) -> boolean,
	refuse: (P, string) -> boolean,
	clock: () -> number,
	identity: ((P) -> unknown)?,
	acquisitionId: (number, number) -> string,
	waitLeaseRenewal: (() -> ())?,
	scheduleLeaseRenewal: ((number, () -> ()) -> ())?,
	character: {
		admit: (unknown) -> CharacterOutcome<F>,
		release: (number, string, string, string, number) -> { read ok: boolean, read reason: string? },
		renew: ((string, string, string, number) -> LeaseRepository.Outcome)?,
	},
	fence: (unknown) -> { read ok: boolean },
	profile: { load: (Context?) -> F?, unload: (Context?) -> boolean, level: (Context?) -> number? },
	session: { bind: (P, Context?) -> (boolean, string?), release: (P, Context?) -> boolean },
	actor: { admitPlayer: (P, F) -> (boolean, string?), removePlayer: (P) -> boolean },
	body: { admitPlayer: (P, string) -> (boolean, string?), removePlayer: (P) -> boolean },
	movement: { admitPlayer: (P) -> (boolean, string?), removePlayer: (P) -> boolean },
	players: {
		present: (P) -> boolean,
		getJoinData: (P) -> unknown,
		getPlayers: () -> { P },
		connectRemoving: ((P) -> boolean) -> () -> (),
		connectAdded: ((P) -> ()) -> () -> (),
	},
	route: { arrive: (unknown, unknown) -> Route? },
	roster: {
		owns: (number, string) -> (boolean, unknown),
		markDeparted: (number, string, string, unknown) -> (boolean, unknown),
		markLevel: (number, string, number) -> boolean,
		markPlayed: (number, string, number) -> boolean,
	},
	warAdmission: {
		depart: (Route, boolean) -> boolean,
		authority: () -> boolean,
		reconnect: (number) -> Route?,
		claim: (Route) -> (boolean, string?),
		restoreDeparture: (Route) -> (boolean, string?),
		refusalCodes: { [string]: boolean },
	}?,
	receipt: (
		P,
		{ read userId: number, read characterId: string, read profileVersion: number, read zoneKey: string }
	) -> (boolean, string?),
}
export type Config<F> = {
	read profileFacts: (F) -> ProfileFacts,
	read projectProfile: (Subject, F, string?) -> (),
	read sameIdentity: (unknown, unknown) -> boolean,
	read leaseFailure: () -> (),
	read idLimit: number,
	read timingRecordLimit: number,
	read timingOperationLimit: number,
	read timingReasonLimit: number,
	read reclaimReason: string,
	read actorRetryReasons: { [string]: boolean },
	read cleanupSeconds: number,
	read retrySeconds: number,
	read renewSeconds: number,
	read leaseSeconds: number,
}
export type API = { read start: typeof(start) }
function start<P, F>(config: Config<F>, deps: Dependencies<P, F>): Runtime<P & Subject> | Refused
```

## `roblox.character-creation`

[Source](../src/roblox/character-creation.luau)

```luau
export type StoreOutcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Store = {
	read getUncachedOutcome: ((string) -> StoreOutcome)?,
	read updateOutcome: (string, (unknown) -> unknown) -> StoreOutcome,
}
export type Amend = (unknown) -> (unknown, string?)
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read amendAccount: (unknown, Amend) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read renewAccountLease: (unknown, unknown, unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type Ledger<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type RepositoryDependencies = {
	read accounts: Store,
	read names: Store,
	read leases: Store,
	read accountKeyFor: (number) -> string?,
	read nameKeyFor: (string) -> string?,
	read leaseKeyFor: (number) -> string?,
}
export type Choice = {
	read displayName: string,
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Created = Choice & { read characterId: string }
export type Catalog<S> = {
	read name: ((string) -> string?)?,
	read offered: (Choice) -> boolean,
	read present: (Created) -> S?,
}
export type Refused = { read ok: false, read error: string, read selection: nil? }
export type Accepted<S> = { read ok: true, read error: nil?, read selection: S }
export type Outcome<S> = Refused | Accepted<S>
export type Authority<S> = {
	read submit: (unknown, unknown) -> Outcome<S>,
	read lookup: (unknown, unknown) -> Outcome<S>,
}
export type AuthorityDependencies<E> = {
	read repository: Ledger<E>,
	read now: () -> number,
	read identity: () -> (string, string),
	read approveName: (number, string) -> (boolean, string?),
}
export type AccountKernel<E> = {
	read MAX_REVISION: number,
	read validate: (unknown) -> Account.Account<E>?,
	read validateStored: (unknown) -> Account.Account<E>?,
	read equal: (unknown, unknown) -> boolean,
	read equalStored: (unknown, unknown) -> boolean,
	read empty: (unknown) -> Account.Account<E>?,
	read transition: (unknown, unknown) -> (Account.Account<E>?, string?),
	read clearTerminal: (unknown) -> (Account.Account<E>?, string?),
	read receiptFor: (unknown, unknown) -> Account.CreationReceipt?,
}
export type Config<E, S> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read catalog: Catalog<S>?,
	read accountLeaseSeconds: number?,
	read revive: ((unknown) -> unknown)?,
	read upgrade: ((Account.Account<E>) -> unknown)?,
	read preserve: ((Account.Account<E>, Account.Account<E>) -> unknown)?,
}
export type Family<E, S> = {
	read ACCOUNT_LEASE_SECONDS: number,
	read repository: (RepositoryDependencies) -> (Repository<E>?, string?),
	read authority: (AuthorityDependencies<E>) -> (Authority<S>?, string?),
}
export type API = { read create: typeof(create) }
function create<E, S>(config: Config<E, S>): Family<E, S>
```

## `roblox.character-deletion`

[Source](../src/roblox/character-deletion.luau)

```luau
export type Tombstone = {
	read schemaVersion: number,
	read userId: number,
	read characterId: string,
	read deletedAtUnix: number,
	read operationId: string,
	read fingerprint: string,
	read fence: number,
	read character: Character,
	read profile: Seed,
	read receipt: Receipt,
}
export type Ledger = {
	read schemaVersion: number,
	read userId: number,
	read revision: number,
	read tombstones: { Tombstone },
}
export type Recent = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read level: number,
	read deletedAtUnix: number,
	read restorableUntilUnix: number,
	read daysRemaining: number,
}
export type Reconciled = { read ok: boolean, read action: string, read reason: string, read lease: unknown }
export type LedgerResult = { read ok: boolean, read reason: string, read ledger: Ledger? }
export type RecentResult = { read ok: boolean, read reason: string, read entries: { Recent }? }
export type TombstoneResult = { read ok: boolean, read reason: string, read tombstone: Tombstone? }
export type Persistence = {
	read retireCharacter: (unknown) -> CharacterLeaseStore.Outcome,
	read restoreCharacter: (unknown) -> CharacterLeaseStore.Outcome,
	read reconcile: (unknown, unknown) -> Reconciled,
	read entombCharacter: (unknown, unknown) -> LedgerResult,
	read recentlyDeleted: (unknown) -> RecentResult,
	read tombstoneFor: (unknown, unknown) -> TombstoneResult,
	read exhumeCharacter: (unknown, unknown) -> TombstoneResult,
}
export type PersistenceDependencies = {
	read store: Store.Port,
	read leaseKeyFor: (string) -> string,
	read tombstoneKeyFor: (number) -> string,
	read clock: () -> number,
}
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type AuthorityDependencies<E> = {
	read repository: Repository<E>,
	read persistence: Persistence,
	read now: () -> number,
	read identity: () -> string,
}
export type Deleted = { read deleted: true, read characterId: string, read name: string }
export type Restored = { read restored: true, read characterId: string, read name: string }
export type SubmitAccepted = { read ok: true, read error: nil, read deletion: Deleted }
export type SubmitRefused = { read ok: false, read error: string, read deletion: nil }
export type SubmitResult = SubmitAccepted | SubmitRefused
export type RestoreAccepted = { read ok: true, read error: nil, read restoration: Restored }
export type RestoreRefused = { read ok: false, read error: string, read restoration: nil }
export type RestoreResult = RestoreAccepted | RestoreRefused
export type ListAccepted = { read ok: true, read error: nil, read entries: { Recent } }
export type ListRefused = { read ok: false, read error: string, read entries: nil }
export type ListResult = ListAccepted | ListRefused
export type Authority = {
	read submit: (unknown, unknown) -> SubmitResult,
	read restore: (unknown, unknown) -> RestoreResult,
	read recentlyDeleted: (unknown) -> ListResult,
}
export type AccountKernel<E> = {
	read SCHEMA_VERSION: number,
	read MAX_REVISION: number,
	read validate: (unknown) -> Account.Account<E>?,
	read validateStored: (unknown) -> Account.Account<E>?,
	read equalStored: (unknown, unknown) -> boolean,
	read transitionDeletion: (unknown, unknown) -> (Account.Account<E>?, string?),
	read clearDeletionTerminal: (unknown) -> (Account.Account<E>?, string?),
}
export type Config<E> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read lease: CharacterLease.API,
	read leases: CharacterLeaseStore.API,
	read retirement: Retirement.API,
	read retentionSeconds: number?,
	read ledgerLimit: number?,
	read accountLeaseSeconds: number?,
	read sealed: ((string) -> boolean)?,
}
export type Family<E> = {
	read SCHEMA_VERSION: number,
	read RETENTION_SECONDS: number,
	read LEDGER_LIMIT: number,
	read tombstone: (unknown) -> Tombstone?,
	read emptyLedger: (unknown) -> Ledger?,
	read ledger: (unknown) -> Ledger?,
	read restorable: (Tombstone, unknown) -> boolean,
	read purged: (unknown, unknown) -> (Ledger?, boolean),
	read entombed: (unknown, unknown, unknown) -> (Ledger?, string?),
	read exhumed: (unknown, unknown, unknown) -> (Tombstone?, Ledger?, string?),
	read recently: (unknown, unknown) -> { Recent },
	read witnessFor: (unknown, unknown, unknown) -> (Witness?, string?),
	read viewFor: (unknown, unknown, unknown) -> (Retirement.View?, string?),
	read persistence: (PersistenceDependencies) -> (Persistence?, string?),
	read authority: (AuthorityDependencies<E>) -> (Authority?, string?),
}
export type API = { read create: typeof(create) }
function create<E>(config: Config<E>): Family<E>
```

## `roblox.character-profile-admission`

[Source](../src/roblox/character-profile-admission.luau)

```luau
export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Lease = {
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read revision: number,
}
export type Invalid = { reason: string, field: string? }
export type Outcome<F> = {
	read ok: boolean,
	read reason: string?,
	read profile: F?,
	read lease: Lease?,
	read context: Context?,
	read releaseReason: string?,
	read profileInvalid: Invalid?,
}
export type Request = {
	read userId: number,
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read account: unknown,
}
export type Carrier = { read userId: number, read characterId: string }
export type Released = { read ok: boolean, read reason: string? }
export type Admit<F> = (unknown, ((string) -> ())?) -> Outcome<F>
export type AccountKernel<E> = { read validate: (unknown) -> Account.Account<E>? }
export type Seeding<F> = {
	read offered: (Seed) -> boolean,
	read project: (F, Seed) -> F?,
	read matches: (unknown, Seed) -> boolean,
}
export type Profiles<F> = {
	read key: (string) -> string?,
	read context: (Context?) -> Context?,
	read normalize: (unknown, Context?, number) -> (F?, string?, Invalid?),
	read blank: (Context?, number) -> (F?, string?),
}
export type Ports<F> = {
	read loadAccount: (number) -> unknown,
	read acquireLease: (number, string, string, string) -> unknown,
	read releaseLease: (number, string, string, string, number) -> unknown,
	read readProfile: (Context) -> unknown,
	read createProfile: (Context, F) -> unknown,
	read clock: () -> number,
	read profiles: Profiles<F>,
}
export type StoreDependencies<F> = {
	read loadAccount: (number) -> unknown,
	read store: Atomic.Port,
	read leaseKey: (string) -> string,
	read profiles: Profiles<F>,
	read liveHolder: (unknown, number) -> string?,
	read clock: () -> number,
}
export type LeaseBinding = {
	read acquire: (string, string, string, number, number) -> LeaseStore.Outcome,
	read renew: (string, string, string, number) -> LeaseStore.Outcome,
	read release: (string, string, string, number) -> LeaseStore.Outcome,
}
export type Binding<F> = {
	read admit: Admit<F>,
	read release: (number, string, string, string, number) -> Released,
	read fence: (unknown) -> Released,
	read lease: LeaseBinding,
}
export type Config<E, F> = {
	read account: AccountKernel<E>,
	read seed: Seeding<F>,
	read leases: LeaseStore.API,
	read leaseSeconds: number,
}
export type Family<F> = {
	read LEASE_SECONDS: number,
	read validateRequest: (unknown) -> Request?,
	read carrier: (unknown, unknown) -> (Carrier?, string?),
	read admitter: (Ports<F>) -> Admit<F>,
	read binding: (StoreDependencies<F>) -> Binding<F>,
}
export type API = { read create: typeof(create) }
function create<E, F>(config: Config<E, F>): Family<F>
	LEASE_SECONDS = leaseSeconds
	validateRequest = function validRequest(raw: unknown): Request?
	carrier = function carrier(rawAccount: unknown, storedProfile: unknown): (Carrier?, string?)
	admitter = function admitter(ports: Ports<F>): Admit<F>
	binding = function binding(deps: StoreDependencies<F>): Binding<F>
```

## `roblox.chat`

[Source](../src/roblox/chat.luau)

```luau
export type DirectQuery = (number, { number }) -> { number }
function Chat.directAllowed(query: DirectQuery, requester: number, target: number): boolean
function Chat.permission(
	query: () -> boolean,
	waitFor: (number) -> (),
	studio: boolean,
	userId: number,
	attempts: number,
	retry: number
): string
function Chat.removeForeign<Channel>(
	children: { Channel },
	nameOf: (Channel) -> string,
	isChannel: (Channel) -> boolean,
	keep: (string) -> boolean,
	destroy: (Channel) -> ()
): { string }
function Chat.seat<Channel>(
	channels: { Channel },
	userId: number,
	nameOf: (Channel) -> string,
	addUser: (Channel, number) -> boolean
): { string }
```

## `roblox.consumables`

[Source](../src/roblox/consumables.luau)

```luau
export type Actor = Consumables.ActorView & { read characterId: string? }
export type Snapshot = { actor: Actor?, mobs: { read [string]: Consumables.Mob }?, now: number }
export type Status = { cue: string, hpRemaining: number, manaRemaining: number, hpGained: number?, manaGained: number? }
export type CommitResult = { read ok: boolean, read outcome: string, read reason: string? }
export type Rules = {
	read item: (unknown) -> Consumables.Item?,
	read begin: (
		Consumables.State?,
		Consumables.ActorView,
		{ read [string]: Consumables.Mob }?,
		unknown,
		unknown,
		unknown
	) -> (Consumables.State?, string?),
}
export type Dependencies<P, C, B> = {
	core: Rules,
	present: (P) -> boolean,
	contextFor: (P) -> C?,
	characterFor: (P) -> B?,
	snapshotFor: (P) -> Snapshot?,
	characterIdFor: (C) -> string,
	alive: (P) -> boolean,
	stationary: (P) -> boolean,
	profilePresent: (C) -> boolean,
	recorded: (C, string) -> boolean,
	commit: (P, C, B, string, string) -> CommitResult,
	receipt: () -> string,
	begin: (P, string, number) -> boolean,
	cancel: ((P) -> ())?,
	unavailableCue: string,
	idleCue: string,
	movementToleranceSquared: number,
}
export type Handle<P> = {
	read use: (P, unknown, unknown) -> (boolean, string),
	read status: (P) -> Status,
	read enforce: (P) -> (),
	read forget: (P) -> (),
}
export type UseRequest = { kind: "use", itemId: string, order: number } | { kind: "refused" }
function Service.create<P, C, B>(deps: Dependencies<P, C, B>): Handle<P>
	use = function use(player: P, rawItemId: unknown, rawOrder: unknown): (boolean, string)
	status = function status(player: P): Status
	enforce = function enforce(player: P)
	forget = function(player)
function Service.decodeUseRequest(item: (unknown) -> Consumables.Item?, itemId: unknown, order: unknown): UseRequest
	kind = "use"
	itemId = itemId
	order = order
```

## `roblox.contact-markers`

[Source](../src/roblox/contact-markers.luau)

```luau
export type Host<C, T> = {
	stamp: (C) -> (string?, number?),
	listen: (C, (T) -> ()) -> () -> (),
	marker: (T, () -> ()) -> () -> (),
	admit: (C, T, string, number) -> boolean,
}
function Module.create<C, T>(host: Host<C, T>)
	watch = function Contacts.watch(character: C): () -> ()
	onContact = function Contacts.onContact(character: C, id: string, at: number, present: () -> (), confirmed: boolean?): () -> ()
	confirmed = function Contacts.confirmed(character: C, id: string, at: number?): boolean
	retrigger = function Contacts.retrigger(character: C, track: T, id: string?, at: number?)
```

## `roblox.conversation-camera`

[Source](../src/roblox/conversation-camera.luau)

```luau
export type Point = { x: number, y: number, z: number }
export type Rect = { x: number, y: number, width: number, height: number }
export type View = { eye: Point, look: Point }
export type State = { key: string?, released: boolean, blend: Dynamics.Spring }
export type Tuning = {
	gap: number,
	minimumSpace: number,
	omega: number,
	minimumDistance: number,
	coverage: number,
	eyeLift: number,
	angles: { number },
	touchThresholdSquared: number,
	stickThresholdSquared: number,
}
function Module.create(
	Action: {
		read newSpring: (number) -> Dynamics.Spring,
		read springStep: (Dynamics.Spring, number, number, number) -> Dynamics.Spring,
	},
	tuning: Tuning
)
	new = function Core.new(): State
	step = function Core.step(
			state: State,
			key: string?,
			available: boolean,
			override: boolean,
			dt: number,
			departed: boolean?
		): State
	space = function Core.space(safe: Rect, card: Rect): Rect?
	views = function Core.views(
			focus: Point,
			toward: Point,
			width: number,
			height: number,
			fov: number,
			region: Rect,
			radius: number?
		): { View }
	choose = function Core.choose(views: { View }, clear: (View) -> boolean): View?
	cameraGesture = function Core.cameraGesture(kind: string, x: number, y: number, rotating: boolean, processed: boolean): boolean
```

## `roblox.cue-mixer`

[Source](../src/roblox/cue-mixer.luau)

```luau
export type MixSpec = { family: string, maxVoices: number, minIntervalSec: number, voiceSec: number }
export type DuckSpec = { bedGain: number, voiceBedGain: number, families: { string } }
export type CueSource = {
	specFor: (cueId: string) -> MixSpec?,
	duck: () -> DuckSpec,
}
export type Mixer = {
	read admit: (self: Mixer, cueId: string) -> boolean,
	read gate: (self: Mixer, cueId: string) -> boolean,
	read activeVoices: (self: Mixer, family: string) -> number,
	read duckGain: (self: Mixer) -> number,
	read setVoiceActive: (self: Mixer, active: boolean) -> (),
}
function SoundCueMix.new(catalog: CueSource, clock: () -> number): Mixer
```

## `roblox.cue-playback`

[Source](../src/roblox/cue-playback.luau)

```luau
export type VoiceProps = {
	SoundId: string,
	Volume: number,
	PlaybackSpeed: number?,
	RollOffMinDistance: number?,
	RollOffMaxDistance: number?,
}
export type PlaySpec = {
	soundId: string,
	volume: number,
	playbackSpeed: number?,
	spatial: boolean,
	rollOffMinDistance: number,
	rollOffMaxDistance: number,
	voiceSec: number,
}
export type Source = { specFor: (string) -> PlaySpec? }
export type Deps<N, V> = {
	mountVoice: (string, VoiceProps, N) -> (() -> (), V),
	play: (V) -> (),
	schedule: (number, () -> ()) -> (),
	home: N,
	admit: (string) -> boolean,
	catalog: Source,
	tailSec: number,
}
function Playback.animator(host: { clock: () -> number, connect: (() -> ()) -> () -> () })
function Playback.make<N, V>(deps: Deps<N, V>): (cueId: string, at: N?) -> boolean
```

## `roblox.data-store`

[Source](../src/roblox/data-store.luau)

```luau
export type RetryPolicy = { attempts: number, baseDelay: number, maxDelay: number }
function DataStore.firstKey(maxPages: number, first: () -> string?, advance: () -> boolean): string?
function DataStore.hashMaps<S, M>(resolve: ("MemoryStoreService") -> S & { read GetHashMap: (S, string) -> M }): (string) -> M
function DataStore.retryPolicy(policy: RetryPolicy)
	delay = function delay(attempt: number, jitter: number): number
	run = function run<T>(op: () -> (boolean, T), sleep: (number) -> (), jitter: () -> number): (boolean, T)
```

## `roblox.equipment-queue`

[Source](../src/roblox/equipment-queue.luau)

```luau
export type Deps<P, C> = {
	spawn: (() -> ()) -> (),
	active: () -> boolean,
	current: (P, C) -> boolean,
	perform: (P, C, () -> boolean) -> (),
	warn: (string) -> (),
}
export type Queue<P, C> = {
	read request: (P, C) -> (),
	read invalidate: (P) -> (),
	read forget: (P) -> (),
	read generation: (P) -> number?,
	read running: (P) -> boolean,
	read dispose: () -> (),
}
function EquipmentApplyQueue.create<P, C>(deps: Deps<P, C>): Queue<P, C>
	request = function queue.request(player: P, character: C)
	invalidate = function queue.invalidate(player: P)
	forget = function queue.forget(player: P)
	generation = function queue.generation(player: P): number?
	running = function queue.running(player: P): boolean
	dispose = function queue.dispose()
```

## `roblox.equipment-rig`

[Source](../src/roblox/equipment-rig.luau)

```luau
export type Ownership<O, C> = {
	read current: () -> O?,
	read create: () -> O,
	read run: <T...>(O, () -> T...) -> T...,
	read dispose: (O) -> (),
	read checkpoint: (O) -> C,
	read rollback: (O, C) -> (),
}
export type MeshCache<K, V> = {
	read peek: (K) -> V?,
	read get: (K) -> V?,
}
export type Failure<A> = { application: A, reason: string }
export type BatchState<P, O> = { accessoryOwners: { [P]: O } }
export type BatchHost<A, P, O> = {
	read slot: (A) -> string,
	read pieceSlot: (P) -> string?,
	read permitted: (A) -> string?,
	read createOwner: () -> O,
	read run: <T...>(O, () -> T...) -> T...,
	read dispose: (O) -> (),
	read make: (A) -> ({ P }?, string?),
	read attach: (A, P) -> string?,
	read assertCurrent: () -> (),
	read refused: (A, string) -> (),
}
function applyBatch<A, P, O>(
	host: BatchHost<A, P, O>,
	state: BatchState<P, O>,
	applications: { A },
	reused: { [A]: boolean },
	reusedPieces: { [P]: boolean },
	previous: { P },
	retiredOwners: { [O]: boolean },
	retiredPieces: { [P]: boolean }
): ({ A }, { Failure<A> })
function lifetime<O, C, N>(ownership: Ownership<O, C>, adopt: (N) -> (), report: (string) -> ())
	withOwner = function withOwner<T...>(build: () -> T...): T...
	attempt = function attempt<T...>(build: () -> T...): T...
	assertCurrent = function assertCurrent(fence: (() -> boolean)?)
	afterExternal = function afterExternal(fence: (() -> boolean)?, ok: boolean, value: N)
	stale = stale
	disposeLoose = function()
function meshCache<K, V>(cache: MeshCache<K, V>, ceiling: number)
	resolve = function resolve(key: K, step: () -> (), clock: () -> number): V
	refuse = function(key: K)
	isRefused = function(key: K): boolean
	isInFlight = function(key: K): boolean
	refusedCount = function(): number
	reset = function()
```

## `roblox.guild-bank`

[Source](../src/roblox/guild-bank.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.guild-bank.Bank` = `roblox.social-records.Ledger<string, BankTypes.State, BankTypes.Receipt>`
- `roblox.guild-bank.BankResult` = `roblox.social-records.Settled<BankTypes.State, BankTypes.Receipt>`

```luau
export type Material = { read id: string, read label: string }
export type MaterialRow = { read materialId: string, read label: string, read held: number, read stock: number }
export type LogRow = { read kind: string, read actorId: number, read materialId: string, read count: number }
export type Projection = {
	read available: boolean,
	read role: "member" | "steward",
	read dailyLimit: number,
	read materials: { MaterialRow },
	read log: { LogRow },
}
export type ProfileAccess<P> = { read read: () -> P?, read update: ((P) -> P) -> (), read save: () -> boolean }
export type Membership = { fellowshipId: string, role: "member" | "steward", memberIds: { number } }
export type Dependencies<P> = {
	bank: Bank,
	materials: { Material },
	profileFor: (number) -> ProfileAccess<P>?,
	membershipFor: (number, boolean) -> (Membership?, string?),
	clock: () -> number,
	newOpId: () -> string,
}
export type Outcome = { ok: boolean, reason: string?, pending: boolean }
export type Handle = {
	read join: (number) -> Outcome,
	read deposit: (number, unknown, unknown) -> Outcome,
	read withdraw: (number, unknown, unknown) -> Outcome,
	read projection: (number) -> Projection | false,
	read refresh: (number) -> Outcome,
	read forget: (number) -> (),
}
export type ProfileLedger<P> = {
	read projectLedger: (unknown) -> LedgerTypes.Ledger?,
	read beginDeposit: (P, string, string, string, number, number, LedgerTypes.Limits) -> (P?, string?),
	read settle: (P, string) -> (P?, string?),
	read refund: (P, string, LedgerTypes.Limits) -> (P?, string?),
	read claim: (P, unknown, number, string, LedgerTypes.Limits) -> (P?, string?),
	read acked: (P, { string }) -> (P?, string?),
	read claimed: (P, string) -> boolean,
	read canWithdraw: (P) -> boolean,
}
export type Config<P> = {
	read ledger: ProfileLedger<P>,
	read copy: (P) -> P,
	read profileLedger: (P) -> unknown,
	read inventory: (P) -> { [string]: number },
	read capacity: (P?) -> number,
	read receiptsFor: (unknown, unknown) -> { BankTypes.Receipt }?,
	read maxItemCount: number,
	read maxMove: number,
	read joinRetrySec: number,
	read healRetentionSec: number,
	read receiptTtlSec: number,
	read memberDailyWithdrawal: number,
	read logRows: number,
}
export type API<P> = { read mount: (Dependencies<P>) -> (Handle?, string?) }
export type BankCore = {
	read emptyState: (unknown) -> BankTypes.State?,
	read projectState: (unknown) -> BankTypes.State?,
	read apply: (unknown, unknown, unknown) -> BankTypes.Result,
}
export type LedgerDependencies = {
	read store: Records.Store,
	read keyFor: (string) -> string,
	read clock: () -> number,
}
function bankLedger(core: BankCore, deps: LedgerDependencies): (Bank?, string?)
	store = deps.store
	keyFor = deps.keyFor
	clock = deps.clock
	core = {
				empty = function(fellowshipId: string): BankTypes.State?
					return core.emptyState(fellowshipId)
				end,
				project = core.projectState,
				apply = function(state: BankTypes.State, command: unknown, now: number): BankTypes.Result
					return core.apply(state, command, now)
				end,
				invalid = "bank_invalid",
			}
function configure<P>(config: Config<P>): API<P>
	mount = function GuildBankService.mount(deps: Dependencies<P>): (Handle?, string?)
```

## `roblox.hit-pause`

[Source](../src/roblox/hit-pause.luau)

```luau
export type HitClass = "light" | "heavy" | "finisher"
export type Durations = { read light: number, read heavy: number, read finisher: number }
export type Host<B, T> = {
	clock: () -> number,
	connect: (() -> ()) -> () -> (),
	tracks: (B) -> { T },
	speed: (T) -> number,
	adjust: (T, number) -> (),
	playing: (T) -> boolean,
}
export type Pause<B> = {
	read hit: (class: HitClass, bodies: { B }) -> number,
	read release: () -> (),
	read held: () -> number,
}
export type Rgb = { read r: number, read g: number, read b: number }
export type FlashStyle = { color: Rgb?, fill: number?, seconds: number?, linger: number? }
export type FlashHost<N, H> = {
	present: (N) -> boolean,
	mount: (N, Rgb, number) -> (H?, () -> ()),
	fade: (H, number) -> (),
	schedule: (number, () -> ()) -> (),
}
DEFAULT_DURATIONS = table.freeze({ light = 0.05, heavy = 0.095, finisher = 0.13 })
DEFAULT_FLASH = table.freeze({
	color = table.freeze({ r = 1, g = 1, b = 1 }),
	fill = 0.4,
	seconds = 0.09,
	linger = 0.02,
})
function HitPause.classify(heavy: boolean, finisher: boolean): HitClass
function HitPause.create<B, T>(host: Host<B, T>, durations: Durations?): Pause<B>
	hit = function hit(class: HitClass, bodies: { B }): number
	release = function release()
	held = function held(): number
function HitPause.flasher<N, H>(host: FlashHost<N, H>, style: FlashStyle?): (target: N) -> boolean
```

## `roblox.input-bindings`

[Source](../src/roblox/input-bindings.luau)

```luau
export type Action<C> = {
	id: string,
	context: C,
	keyboard: { string },
	gamepad: string?,
	chord: string?,
	release: boolean?,
	gamepadAlt: string?,
	touch: "thumbstick" | "button" | "screen",
	affordance: string,
}
function Module.create<C>(actions: { Action<C> }, labels: { [string]: string }, modifier: string)
	get = function Bindings.get(id: string): Action<C>
	keyboardNames = function Bindings.keyboardNames(id: string): { string }
	primaryKeyboard = function Bindings.primaryKeyboard(id: string): string
	gamepad = function Bindings.gamepad(id: string): string?
	matches = function Bindings.matches(id: string, name: string): boolean
	keyboardLabel = function Bindings.keyboardLabel(id: string): string
	gamepadLabel = function Bindings.gamepadLabel(id: string): string?
	matchesCode = function Bindings.matchesCode<K>(id: string, code: unknown, keys: { [string]: K }): boolean
	matchesInput = function Bindings.matchesInput<K>(id: string, code: unknown, keys: { [string]: K }, held: (string) -> boolean): boolean
	forContext = function Bindings.forContext(context: C): { Action<C> }
```

## `roblox.input-contexts`

[Source](../src/roblox/input-contexts.luau)

```luau
export type Template = { folder: string, name: string }
export type Surfaces = {
	template: (string, string) -> unknown?,
	existing: (string) -> unknown?,
	adopt: (unknown, string) -> unknown?,
}
export type Mounted = typeof(mounted("", {}, nil))
function Contexts.create<N, A>(host: {
	find: (N, string) -> N?,
	wait: (N, string, number) -> N?,
	clock: () -> number,
	isContext: (N) -> boolean,
	asAction: (N) -> A?,
	name: (N) -> string,
	minimumWait: number,
})
	action = function Input.action(context: N, name: string): A
	context = function Input.context(root: N, path: { string }, required: { string }, deadline: number): N
function Contexts.mount(plan: { Template }, raw: Surfaces?, phases: { mounted: string, refused: string }): Mounted
```

## `roblox.input-profile`

[Source](../src/roblox/input-profile.luau)

```luau
export type Device = "keyboard" | "gamepad" | "touch"
export type TouchAffordance = "thumbstick" | "button" | "screen"
export type Action = {
	id: string,
	keyboard: string,
	gamepad: string,
	touch: TouchAffordance,
}
export type Profile = {
	id: string,
	actions: { Action },
}
export type Session = typeof(session("", nil, nil, nil, nil))
function Module.create(profiles: { [string]: Profile }, phases: { mounted: string, refused: string })
	profile = function Input.profile(name: unknown): Profile?
	reach = function Input.reach(profile: unknown, device: unknown): { string }
	parity = function Input.parity(profile: unknown): boolean
	coverage = function Input.coverage(profile: unknown, hosts: unknown): boolean
	start = function Input.start(rawDependencies: Dependencies): Session
```

## `roblox.inventory`

[Source](../src/roblox/inventory.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.inventory.Inventory` = `core.inventory.stacks.Inventory`

```luau
export type RewardItem = { id: string, count: number }
export type Reader<R, P> = (R) -> P?
export type Service<S, R, P> = {
	read getItems: (Reader<R, P>, S) -> Inventory,
	read getCount: (Reader<R, P>, S, string) -> number,
	read hasItem: (Reader<R, P>, S, string, number?) -> boolean,
	read addItem: (S, string, number) -> boolean,
	read removeItem: (S, string, number) -> boolean,
	read commitRewardTransaction: (S, string, { RewardItem }, number, number?, string?) -> boolean,
}
export type Config<S, C, R, P> = {
	read context: (S) -> C?,
	read readable: (C) -> R,
	read peek: (R) -> P?,
	read update: (C, (P) -> P) -> (),
	read inventory: (P) -> Inventory,
	read withInventory: (P, Inventory) -> P,
	read capacity: (P) -> number,
	read exists: (string) -> boolean,
	read permanent: (string) -> boolean,
	read maxStack: number,
	read transactionIdLimit: number,
	read copyBag: (Inventory) -> Inventory,
	read validCount: (unknown) -> boolean,
	read addToBag: (Inventory, string, number) -> Inventory,
	read removeFromBag: (Inventory, string, number) -> (Inventory, boolean),
	read fits: (Inventory, Inventory, number) -> boolean,
	read recorded: (P, string) -> boolean,
	read reward: (P, string, Inventory, number, number, string?) -> P,
}
function create<S, C, R, P>(config: Config<S, C, R, P>): Service<S, R, P>
	getItems = function getItems(read: Reader<R, P>, subject: S): Inventory
	getCount = function getCount(read: Reader<R, P>, subject: S, id: string): number
	hasItem = function(read: Reader<R, P>, subject: S, id: string, count: number?): boolean
	addItem = function addItem(subject: S, id: string, count: number): boolean
	removeItem = function removeItem(subject: S, id: string, count: number): boolean
	commitRewardTransaction = function commitRewardTransaction(
			subject: S,
			id: string,
			items: { RewardItem },
			experience: number,
			gold: number?,
			season: string?
		): boolean
```

## `roblox.leased-record-session`

[Source](../src/roblox/leased-record-session.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.leased-record-session.Lease` = `core.identity.character-lease.Record`
- `roblox.leased-record-session.SessionState` = `core.persistence.profile-session.State`
- `roblox.leased-record-session.StoreOutcome` = `core.persistence.record-store.StoreOutcome`
- `roblox.leased-record-session.OutcomeStore` = `core.persistence.record-store.Store`

```luau
export type Dependencies = {
	store: OutcomeStore,
	leaseKeyFor: (string) -> string,
	zoneKeyFor: (string, string) -> string,
	leaseZoneFamily: { string }?,
	clock: () -> number,
}
export type Accepted<R> = {
	ok: true,
	reason: string?,
	releaseReason: string?,
	session: SessionState,
	lease: Lease,
	zoneSnapshot: Records.Accepted<R>,
}
export type Refused =
	{ ok: false, reason: string?, releaseReason: string?, session: nil, lease: nil, zoneSnapshot: nil }
export type Outcome<R> = Accepted<R> | Refused
export type SaveAccepted<R> = { ok: true, reason: string?, lease: Lease, zoneSnapshot: Records.Accepted<R> }
export type SaveRefused = { ok: false, reason: string?, lease: Lease?, zoneSnapshot: nil }
export type SaveOutcome<R> = SaveAccepted<R> | SaveRefused
export type SessionPort = {
	read openAcquired: (number, number) -> (SessionState?, string?),
	read dirty: (SessionState, number, string) -> Sessions.Outcome,
	read begin: (SessionState, number) -> Sessions.Outcome,
	read finish: (SessionState, number, boolean) -> Sessions.Outcome,
}
export type Config<R> = {
	read leaseRecord: LeaseRecords.API,
	read leaseStore: LeaseStores.API,
	read session: SessionPort,
	read records: Records.API<R>,
	read copyRecord: (unknown) -> (R?, string?),
	read withPayload: (R, unknown) -> (R?, string?),
	read characterId: (R) -> string,
	read leaseSeconds: number,
	read dirtyReason: string,
}
export type API<R> = {
	read acquireAndHydrate: (Dependencies, string, string, string, string) -> Outcome<R>,
	read savePayload: (Dependencies, SessionState, unknown, unknown, unknown) -> SaveOutcome<R>,
}
function configure<R>(config: Config<R>): API<R>
	acquireAndHydrate = function Coordinator.acquireAndHydrate(
			dependencies: Dependencies,
			zoneId: string,
			characterId: string,
			sessionId: string,
			acquisitionId: string
		): Outcome<R>
	savePayload = function Coordinator.savePayload(
			dependencies: Dependencies,
			session: SessionState,
			leaseRaw: unknown,
			zoneSnapshot: unknown,
			questsRaw: unknown
		): SaveOutcome<R>
```

## `roblox.mail`

[Source](../src/roblox/mail.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.mail.Context` = `roblox.profile-transfer.Identity`
- `roblox.mail.Envelope` = `core.mail.mailbox.Envelope`
- `roblox.mail.Pointer` = `core.mail.mailbox.Pointer`

```luau
export type Result = {
	ok: boolean,
	reason: string?,
	pending: boolean?,
	envelope: Envelope?,
	outcomes: { [string]: Result }?,
}
export type Outcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Effect<P> = (P) -> (P?, string?)
export type Dependencies<P, Surface> = {
	profiles: Surface,
	envelopes: {
		read getOutcome: (string) -> Outcome,
		read updateOutcome: (string, (Envelope?) -> Envelope?) -> Outcome,
	},
	contextFor: (number) -> Context?,
	identity: ((unknown) -> unknown)?,
	resolveRecipient: (number, unknown, number) -> unknown,
	tradeable: (number, P, string, number) -> boolean,
	allowed: (number, number) -> boolean,
	reserveInbox: (number, string, Envelope) -> (boolean, string?),
	releaseInbox: (number, string, Envelope) -> boolean,
	releaseRecipientInbox: ((number, string, Envelope) -> boolean)?,
	clock: () -> number,
	ttlSec: number,
	requireSessions: boolean?,
}
export type Service = {
	read send: (unknown, unknown) -> Result,
	read claim: (unknown, string) -> Result,
	read returnMail: (unknown, string) -> Result,
	read expire: (string) -> Result,
	read recover: (string, number?, Context?) -> Result,
	read admit: (number, { [string]: boolean }?) -> Result,
	read status: (unknown, string) -> Result,
}
export type Config<P, Surface> = {
	read identity: (unknown) -> unknown,
	read core: Mail.Mailbox<P>,
	read profileFor: (Surface, (number) -> Context?, number) -> (P?, Context?),
	read commit: (Surface, Context, string, Effect<P>) -> Transfer.Result,
	read update: (Surface, Context, (P) -> P) -> (),
	read characterId: (P) -> string?,
	read pointers: (P) -> { [string]: Pointer }?,
	read withPointers: (P, { [string]: Pointer }) -> P,
	read envelopeKey: (string) -> string,
	read transactionId: (string, string) -> string,
	read senderId: (string) -> number?,
	read maxUserId: number,
	read maxPointers: number,
	read maxTtlSec: number,
	read idLimit: number,
	read rateWindowSec: number,
	read rateLimit: number,
	read lettersPerLoad: number?,
}
export type Host<P, Surface> = {
	read create: (Dependencies<P, Surface>?) -> (Service?, string?),
	read hub: (HubDependencies<P, Surface>) -> (Hub?, string?),
	read inbox: (InboxDependencies) -> (Inbox?, string?),
	read RATE_LIMIT: number,
}
export type InboxList = { ok: boolean, entries: { [string]: Envelope }?, reason: string? }
export type Inbox = {
	read envelopes: {
		read getOutcome: (string) -> Outcome,
		read updateOutcome: (string, (Envelope?) -> Envelope?) -> Outcome,
	},
	read reserve: (number, string, Envelope) -> (boolean, string?),
	read release: (number, string, Envelope) -> boolean,
	read releaseRecipient: ((number, string, Envelope) -> boolean)?,
	read list: (number) -> InboxList,
}
export type InboxDependencies = {
	read store: Records.Store,
	read envelopeKey: (string) -> string,
	read indexKey: (number) -> string,
	read limit: number,
}
export type HubItem = { itemId: string, label: string, count: number }
export type HubRecipient = { userId: number, characterId: string, displayName: string }
export type HubRow = {
	id: string,
	senderId: number,
	recipientId: number,
	senderCharacterId: string?,
	recipientCharacterId: string?,
	senderName: string,
	recipientName: string,
	subject: string,
	daysLeft: number,
	phase: string,
	expiresAt: number,
	coin: number,
	items: { HubItem },
	incoming: boolean,
	canClaim: boolean,
	canReclaim: boolean,
	stored: boolean,
}
export type HubReply = {
	ok: boolean,
	pending: boolean?,
	reason: string?,
	action: unknown,
	envelope: Envelope?,
	outcomes: { [string]: Result }?,
}
export type HubInbox = {
	ok: boolean,
	pending: boolean?,
	reason: string?,
	rows: { HubRow }?,
	used: number?,
	remaining: number?,
	reply: HubReply?,
}
export type HubAccount = { read coin: number, read inventory: { [string]: number } }
export type HubDependencies<P, Surface> = {
	profiles: Surface,
	inbox: Inbox,
	contextFor: (number) -> Context?,
	identity: ((unknown) -> unknown)?,
	resolveRecipient: (number, unknown, number) -> unknown,
	tradeable: (number, P, string, number) -> boolean,
	allowed: (number, number) -> boolean,
	clock: () -> number,
	ttlSec: number,
	requireSessions: boolean?,
	playerFor: (number) -> unknown,
	account: (P) -> HubAccount,
	unboundCount: ((P, string) -> number)?,
	itemFor: (string) -> { read label: string }?,
	recipients: ((unknown, number) -> { HubRecipient }?)?,
	characterName: ((number, string) -> string?)?,
	newId: () -> string,
	returnWindowSec: number,
	unknownName: string?,
	coinSubject: string?,
}
export type HubView = {
	available: boolean,
	rows: { HubRow },
	used: number,
	remaining: number?,
	reply: HubReply | false,
	coin: number,
	items: { HubItem },
	requestId: string,
	maxEntries: number,
	recipients: { HubRecipient },
}
export type Hub = {
	read projection: (number) -> HubView?,
	read intent: (unknown, unknown) -> Result,
	read refresh: (number) -> HubInbox,
	read forget: (number) -> (),
}
function configure<P, Surface>(config: Config<P, Surface>): Host<P, Surface>
	create = function MailService.create(depsValue: Deps?): (Service?, string?)
	hub = function MailService.hub(depsValue: HubDependencies<P, Surface>): (Hub?, string?)
	inbox = function MailService.inbox(deps: InboxDependencies): (Inbox?, string?)
```

## `roblox.market-profile-wallet`

[Source](../src/roblox/market-profile-wallet.luau)

```luau
export type Inventory = { [string]: number }
export type Wallet =
	{ read read: () -> Wallets.State?, read write: (unknown) -> boolean, read room: (string) -> number }
export type Dependencies<P, I> = {
	userId: number,
	materials: { string },
	readProfile: () -> P?,
	updateProfile: ((P) -> P) -> (),
	saveProfile: () -> boolean,
	maxItemCount: number,
	maxInventoryEntries: number,
	items: I?,
}
export type Core = {
	read ledgerOf: (unknown) -> Wallets.Ledger?,
	read compose: (unknown, unknown, unknown, unknown) -> Wallets.State?,
	read projectState: (unknown) -> Wallets.State?,
}
export type Config<P, I> = {
	read wallet: Core,
	read items: I,
	read goods: (P, { string }, I) -> Inventory,
	read coin: (P) -> number,
	read inventory: (P) -> Inventory,
	read ledger: (P) -> unknown,
	read withAccount: (P, number, Inventory, Wallets.Ledger) -> P,
	read capacity: (P) -> number,
	read entries: (Inventory) -> number,
	read fits: (Inventory, Inventory, number) -> boolean,
	read unboundCount: (P, string) -> number,
}
export type Host<P, I> = {
	read create: (Dependencies<P, I>) -> (Wallet?, string?),
	read applyDelta: (P, Wallets.State, Wallets.State, number, number) -> (P?, string?),
}
function configure<P, I>(config: Config<P, I>): Host<P, I>
	applyDelta = function MarketProfileWallet.applyDelta(
			profile: Profile,
			base: State,
			nextState: State,
			maxItemCount: number,
			maxInventoryEntries: number
		): (Profile?, string?)
	create = function MarketProfileWallet.create(raw: Dependencies<P, I>): (Wallet?, string?)
```

## `roblox.market-settlement`

[Source](../src/roblox/market-settlement.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.market-settlement.BookResult` = `roblox.social-records.Settled<Book.State, Book.Receipt>`
- `roblox.market-settlement.LockerResult` = `roblox.social-records.Settled<Locker.State, Book.Receipt>`

```luau
export type BookService = {
	read read: (string, string) -> BookResult,
	read apply: (string, string, unknown) -> BookResult,
}
export type LockerService = {
	read read: (string, number) -> LockerResult,
	read apply: (string, number, unknown) -> LockerResult,
}
export type WalletAccess = {
	read read: () -> Wallet.State?,
	read write: (Wallet.State) -> boolean,
	read room: ((string) -> number)?,
}
export type Dependencies = {
	book: BookService,
	wallet: WalletAccess,
	clock: () -> number,
	newOpId: () -> string,
	lockers: LockerService?,
	characterId: string?,
}
export type Outcome = { ok: boolean, reason: string?, opId: string?, pending: boolean }
export type Service = {
	read consign: (string, string, number, number, string?) -> Outcome,
	read buy: (string, string, number, number, string?) -> Outcome,
	read cancel: (string, string, string) -> Outcome,
	read claimAll: (string, string) -> Outcome,
	read claimEvery: (string, { string }) -> Outcome,
	read heal: () -> Outcome,
}
export type WalletOps = {
	read beginConsign: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read beginBuy: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read refund: (unknown, unknown) -> Wallet.Result,
	read settleConsign: (unknown, unknown) -> Wallet.Result,
	read claim: (unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read heal: (unknown, unknown, unknown, unknown) -> Wallet.Result,
}
export type Relief = {
	read receipts: number,
	read owners: number,
	read unclaimed: number,
	read listings: number,
}
export type Config = {
	read wallet: WalletOps,
	read receiptsFor: (unknown, unknown, unknown?) -> { Book.Receipt }?,
	read healRetentionSec: number,
	read claimBatch: number?,
	read relief: Relief?,
}
export type Host = { read create: (Dependencies?) -> (Service?, string?) }
export type BookCore = {
	read emptyState: (unknown, unknown, unknown) -> Book.State?,
	read projectState: (unknown) -> Book.State?,
	read apply: (unknown, unknown, unknown) -> Book.Result,
}
export type LedgerDependencies = {
	read store: Records.Store,
	read keyFor: (string, string) -> string,
	read clock: () -> number,
}
export type LockerCore = {
	read emptyState: (unknown, unknown) -> Locker.State?,
	read projectState: (unknown) -> Locker.State?,
	read apply: (unknown, unknown) -> Locker.Result,
}
export type LockerDependencies = {
	read store: Records.Store,
	read keyFor: (string, number) -> string,
	read clock: () -> number,
}
function bookLedger(core: BookCore, deps: LedgerDependencies): (BookService?, string?)
function configure(config: Config): Host
	create = function MarketSettlement.create(raw: Dependencies?): (Service?, string?)
function lockerLedger(core: LockerCore, deps: LockerDependencies): (LockerService?, string?)
```

## `roblox.market`

[Source](../src/roblox/market.luau)

```luau
export type Wallet = {
	read read: () -> Wallets.State?,
	read write: (Wallets.State) -> boolean,
	read room: (string) -> number,
}
export type Item<R> = {
	read id: string,
	read name: string,
	read rarity: R,
	read slot: string?,
	read levelReq: number?,
	read weaponFamily: string?,
	read armorFamily: string?,
	read classReq: { string }?,
	read sellValue: number?,
}
export type Items<R> = { read get: (string) -> Item<R>? }
export type Material = { id: string, label: string, npcFloor: number, npcCeiling: number }
export type Catalog = {
	materials: { Material },
	maxQuantity: number,
	maxUnitPrice: number,
	maxItemQuantity: number?,
	maxItemUnitPrice: number?,
	visibleListings: number,
	searchLimit: number,
}
export type ItemRow<R> = {
	read listingId: string?,
	read bookId: string,
	read itemId: string,
	read name: string,
	read slot: string?,
	read levelReq: number?,
	read rarity: R,
	read family: string?,
	read count: number,
	read unitPrice: number,
	read own: boolean,
	read expiresAtSec: number,
}
export type ItemPage<R> = {
	read ok: boolean,
	read reason: string?,
	read rows: { ItemRow<R> },
	read total: number,
	read page: number,
}
export type ListableItem<R> = {
	read itemId: string,
	read name: string,
	read slot: string?,
	read levelReq: number?,
	read rarity: R,
	read count: number,
	read suggestedPrice: number,
}
export type Projection = {
	read available: boolean,
	read realmId: string | false,
	read feeBps: number,
	read materials: { MaterialProjection },
	read coin: number?,
	read maxQuantity: number?,
	read maxUnitPrice: number?,
	read search: SearchProjection?,
}
export type Dependencies<R> = {
	read book: BookService,
	read catalog: Catalog,
	read walletFor: (number) -> Wallet?,
	read realmFor: (number) -> string?,
	read characterFor: ((number) -> string?)?,
	read clock: () -> number,
	read newOpId: () -> string,
	read tradingAllowed: (number) -> boolean,
	read items: Items<R>?,
	read lockers: LockerService?,
}
export type Service<R> = {
	read join: (number) -> Outcome,
	read list: (number, unknown, unknown, unknown) -> Outcome,
	read buy: (number, unknown, unknown, unknown) -> Outcome,
	read cancel: (number, unknown, unknown) -> Outcome,
	read refresh: (number) -> Outcome,
	read npcSell: (number, unknown, unknown) -> Outcome,
	read npcBuy: (number, unknown, unknown) -> Outcome,
	read listItem: (number, unknown, unknown, unknown) -> Outcome,
	read buyItem: (number, unknown, unknown, unknown) -> Outcome,
	read searchItems: (number, unknown) -> ItemPage<R>,
	read listable: (number) -> { ListableItem<R> },
	read search: (number, unknown, unknown) -> Outcome,
	read projection: (number) -> Projection,
	read forget: (number) -> (),
}
export type ItemFilters = {
	read page: number?,
	read ceilingUnitPrice: number?,
	read minLevel: number?,
	read maxLevel: number?,
	read bookId: string?,
	read itemId: string?,
	read own: boolean?,
	read slot: string?,
	read rarity: string?,
	read family: string?,
	read classId: string?,
}
export type GoodsOps = {
	read bookIds: () -> { string },
	read isCategoryBook: (unknown) -> boolean,
	read bookFor: (unknown) -> (string?, string?),
}
export type Config<R> = {
	read items: Items<R>,
	read goods: GoodsOps,
	read matchesItem: (Item<R>, ItemFilters) -> boolean,
	read settlement: SettlementHost.Host,
	read search: (unknown, unknown, unknown) -> { Books.Listing }?,
	read npcTrade: (unknown, unknown, unknown, unknown, unknown) -> Wallets.Result,
	read feeBps: number,
	read joinRetrySec: number,
	read maxActiveListings: number,
	read maxCatalogUnitPrice: number,
	read maxSearchLimit: number,
	read maxSearchPrice: number,
}
export type Host<R> = { read mount: (Dependencies<R>) -> (Service<R>?, string?), read MAX_ACTIVE_LISTINGS: number }
function configure<R>(config: Config<R>): Host<R>
	mount = function MarketService.mount(raw: Dependencies<R>): (Service<R>?, string?)
```

## `roblox.messaging`

[Source](../src/roblox/messaging.luau)

```luau
export type Host<T> = {
	available: () -> boolean,
	spawn: (() -> ()) -> (),
	publish: (string, T) -> (),
	subscribe: (string, (unknown) -> ()) -> () -> (),
	warn: (string, string) -> (),
}
function Messaging.bind<T>(host: Host<T>, topic: string, decode: (unknown) -> T?)
	publish = function publish(payload: T)
	subscribe = function subscribe(onNotice: (T) -> ()): (() -> ())
function Messaging.native<S, C>(resolve: (
	"MessagingService"
) -> S & {
	read PublishAsync: (S, string, unknown) -> (),
	read SubscribeAsync: (S, string, (unknown) -> ()) -> C & { read Disconnect: (C) -> () },
})
	publish = function publish(topic: string, payload: unknown)
	subscribe = function subscribe(topic: string, receive: (unknown) -> ()): () -> ()
```

## `roblox.movement-intake`

[Source](../src/roblox/movement-intake.luau)

```luau
export type Point = { x: number, z: number }
export type State = {
	hp: number,
	facing: Point?,
	movement: Point?,
	movementEpoch: number?,
	movementSequence: number?,
}
export type Observation = { x: number, z: number, hp: number }
export type Normalized = { sequence: number, intent: Point, strafe: boolean?, epoch: number? }
export type Ack = { epoch: number, sequence: number, intent: Point, acceptedCount: number }
export type Dependencies<P, B> = {
	clock: () -> number,
	registerClose: (() -> ()) -> () -> (),
	remote: {
		connect: ((boolean, P, unknown) -> ()) -> () -> (),
		acknowledge: (P, Ack) -> (),
	},
	step: { connect: (() -> ()) -> () -> () },
	players: {
		validatePlayer: (P) -> boolean,
		isPresent: (P) -> boolean,
		identity: (P) -> number,
		currentBody: (P) -> B?,
	},
	normalize: (unknown) -> Normalized?,
	control: {
		apply: (B, Point, Point?) -> boolean,
		restore: (B, number, number) -> boolean,
	},
	snapshot: {
		state: (P) -> State?,
		reset: (P, number) -> (),
		move: (P, Point, boolean, number, number) -> boolean,
		observe: (B) -> Observation?,
		setPlayerSnapshot: (P, number, number, number, boolean?) -> boolean,
		travelRevision: (B) -> number,
	},
	mark: (string, string?) -> (),
}
export type StopResult = { read phase: string }
export type Started<P> = {
	read phase: "movement_authority_started",
	read admitPlayer: (P) -> boolean,
	read removePlayer: (P) -> boolean,
	read stop: () -> StopResult,
	read dispose: () -> StopResult,
}
export type Refused = { read phase: "movement_authority_refused", read reason: string }
function MovementIntake.start<P, B>(dependencies: Dependencies<P, B>): Started<P> | Refused
```

## `roblox.movement-sender`

[Source](../src/roblox/movement-sender.luau)

```luau
export type Planar = { read x: number, read z: number }
export type Refused = { read phase: "movement_sender_refused", read reason: string }
export type Stopped = { read phase: "movement_sender_stopped" | "movement_sender_stop_failed" }
export type Started = {
	read phase: "movement_sender_started",
	read activate: (unknown) -> boolean,
	read revoke: (unknown) -> boolean,
	read sample: (unknown) -> boolean,
	read stop: () -> Stopped,
	read dispose: () -> Stopped,
}
export type StartResult = Started | Refused
export type Payload = { read intent: Planar, read sequence: number, read sentAt: number, read epoch: number? }
export type Connection = { read Disconnect: ((Connection) -> ())? }
export type Subscription = Connection | (() -> ())
export type Dependencies = {
	clock: () -> number,
	remote: { send: (Payload) -> boolean, connect: ((unknown) -> ()) -> Subscription },
	heartbeat: { connect: (() -> ()) -> Subscription },
	action: { connect: ((unknown) -> boolean) -> Subscription, setEnabled: (boolean) -> boolean },
	motion: { resendDecision: (Planar, Planar, Planar, Planar?, number, number, number, number) -> (Planar, boolean) },
	camera: { read: () -> unknown },
	mark: (string) -> (),
}
function MovementSender.start(dependencies: Dependencies): StartResult
```

## `roblox.nameplates`

[Source](../src/roblox/nameplates.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.nameplates.ScreenRect` = `roblox.screen-labels.ScreenRect`
- `roblox.nameplates.ScreenPlate` = `roblox.screen-labels.ScreenPlate`
- `roblox.nameplates.ScreenPlacement` = `roblox.screen-labels.ScreenPlacement`

```luau
export type DistanceView = { visible: boolean, transparency: number }
export type Meta = {
	read displayName: string,
	read tone: string,
	read displayLevel: number?,
	read secondaryLine: string?,
}
export type Layout = {
	widthPx: number,
	heightPx: number,
	nameHeightPx: number,
	nameTextSizePx: number,
	nameLines: number,
	secondaryTextSizePx: number,
	secondaryHeightPx: number,
	secondaryLine: string?,
}
export type Measure = (text: string, textSizePx: number, widthPx: number?) -> (number, number?)
export type ToneStyle = {
	widthPx: number,
	heightPx: number,
	nameTextSizePx: number,
	minimumTextHeightPx: number,
	maxDistance: number,
	showsHealth: boolean?,
	unfocusedRange: number?,
	unfocusedFadeStart: number?,
	returningRange: number?,
}
export type HealthBar = { heightPx: number, gapPx: number, textSizePx: number, levelWidthPx: number }
export type ModelConfig = {
	tones: { [string]: ToneStyle },
	healthBar: HealthBar,
	fallbackViewportWidthPx: number?,
	maxPlateWidthPx: number?,
	maxCuedPlateWidthPx: number?,
	maxPlateHeightPx: number?,
	maxNameTextSizePx: number?,
	reachMarginStuds: number?,
	decorate: ((meta: Meta) -> string?)?,
}
export type Model = {
	read maxVisibleDistance: number,
	read style: (tone: string) -> ToneStyle,
	read meta: (displayName: unknown, tone: unknown, displayLevel: unknown, secondaryLine: unknown) -> Meta?,
	read viewForDistance: (
		tone: string,
		distanceStuds: number,
		focused: boolean?,
		returning: boolean?
	) -> DistanceView,
	read beyondEveryRange: (distanceStuds: number) -> boolean,
	read shouldShowHealth: (tone: string, currentHp: number, maxHp: number, hasThreat: boolean) -> boolean,
	read nameplateHeightPx: (tone: string, showingHealth: boolean) -> number,
	read screenHeightPx: (layout: Layout, tone: string) -> number,
	read layoutFor: (meta: Meta, viewportWidthPx: number?, measure: Measure?, barLabel: string?) -> Layout,
}
export type Sight = { occluded: boolean }
export type SightCache = {
	read read: (id: string, probed: boolean, now: number, measure: () -> Sight) -> Sight,
	read prune: (seen: { [string]: boolean }) -> (),
	read size: () -> number,
}
export type PassGate = { read due: (now: number, key: { number }, forced: boolean) -> boolean }
export type Admission = { visibleAtDistance: boolean, occluded: boolean, focused: boolean }
export type ScreenConfig = {
	maximum: number,
	farDistance: number,
	farCount: number,
	focusPriority: number,
	defaultPriority: number,
}
export type Screen = {
	read placementForScreen: (
		plates: { ScreenPlate },
		hudReserves: { ScreenRect }?,
		topbarFloorY: number?,
		screenBounds: ScreenRect?
	) -> { [string]: ScreenPlacement },
}
MIN_LABEL_WIDTH_PX = 48
MIN_SAFE_LABEL_WIDTH_PX = 96
MOVING_INTERVAL_SECONDS = 1 / 30
NAME_HORIZONTAL_PADDING_PX = 24
SAFE_GUTTER_PX = 16
SIGHT_REFRESH_SECONDS = 0.25
STILL_INTERVAL_SECONDS = 0.1
function Nameplates.admitsToScreen(admission: Admission): boolean
function Nameplates.defaultMeasure(text: string, textSizePx: number): number
function Nameplates.fade(distanceStuds: number, fadeStart: number, cutoff: number): DistanceView
	visible = true
	transparency = math.clamp(progress * FADE_EDGE_TRANSPARENCY, 0, FADE_EDGE_TRANSPARENCY)
function Nameplates.labelWidthPx(text: string, textSizePx: number, measure: Measure?): number
function Nameplates.maxLabelWidthFor(viewportWidthPx: number): number
function Nameplates.model(config: ModelConfig): Model
function Nameplates.passGate(movingInterval: number?, stillInterval: number?): PassGate
	due = function(now: number, key: { number }, forced: boolean): boolean
function Nameplates.roleLineTopPx(nameTextSizePx: number, nameLines: number): number
function Nameplates.sameDistanceView(left: DistanceView?, right: DistanceView?): boolean
function Nameplates.screen(config: ScreenConfig): Screen
function Nameplates.secondaryTextSizeFor(nameTextSizePx: number): number
function Nameplates.sightCache(refreshSeconds: number?): SightCache
```

## `roblox.npc-motion`

[Source](../src/roblox/npc-motion.luau)

```luau
export type Planar = { x: number, z: number }
export type Point = { x: number, y: number?, z: number }
export type Observed = { position: Planar, facing: Planar }
export type Projection = { position: Planar, facing: Planar, planarSpeed: number }
export type Changes = { transform: boolean, planarSpeed: boolean }
function Motion.distance(a: Point, b: Point): number
function Motion.movement(epsilon: number)
	insideLeash = function Movement.insideLeash(origin: Point?, radius: number?, point: Point): boolean
	moveToward = function Movement.moveToward(pos: Point, target: Point, maxDistance: number): Point
function Motion.projection(tuning: { epsilon: number, facingEpsilon: number, minimumDt: number })
	anchoredSurfaceY = function anchoredSurfaceY(anchorY: number, hitY: number?): number
	groundedPivotY = function groundedPivotY(
			terrainY: number,
			hipHeight: number,
			rootHalfHeight: number,
			rootToPivotY: number
		): number
	plan = function plan(
			previous: Projection?,
			observed: Observed,
			position: Planar,
			target: Planar?,
			dt: number
		): (Projection, Changes)
```

## `roblox.party-run`

[Source](../src/roblox/party-run.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.party-run.RunState` = `core.quest.run.RunState`
- `roblox.party-run.TransitionResult` = `core.quest.run.TransitionResult`

```luau
export type Refused = { ok: false, reason: string }
export type Rejected<S> = { ok: false, reason: string, state: S? }
export type Refusal = { ok: false, reason: string, state: unknown }
export type Applied<V> = { ok: true, value: V, replayed: boolean }
export type Identity = {
	read requestId: string,
	read runId: string,
	read leaderId: string,
	read fingerprint: string,
	read memberIds: { string },
}
export type Plan<A> = {
	state: RunState,
	acceptance: A,
	expectedRevision: number,
}
export type Planned<A> = {
	ok: true,
	state: RunState,
	acceptance: A,
	expectedRevision: number,
}
export type Retired = { ok: true, replayed: boolean }
export type Steps<A, M> = {
	read accept: (unknown) -> Applied<A> | Refusal,
	read enter: (string, string, number) -> TransitionResult,
	read transition: (string, unknown, number) -> TransitionResult,
	read replacementPlan: (string, string, M, number) -> Planned<A> | Rejected<RunState>,
	read beginReplacement: (Plan<A>) -> boolean,
	read endReplacement: (string) -> (),
	read commitReplacement: (Plan<A>) -> { ok: true, state: RunState } | Rejected<RunState>,
	read runState: (string) -> RunState?,
	read retire: (string, number) -> Retired | Rejected<RunState>,
}
export type Ledger<A, M> = Steps<A, M> & {
	read acceptance: (string) -> A?,
	read restore: (unknown, unknown) -> Applied<RunState> | Refusal,
}
export type LedgerConfig<A, M> = {
	read core: Run.Core,
	read package: unknown,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read admit: (unknown) -> (A?, string?),
	read identity: (A) -> Identity,
	read memberId: (M) -> string,
	read substitute: (A, string, M, string) -> (A?, string?),
}
export type PartyMember = {
	userId: number,
	displayName: string,
	present: boolean,
}
export type Party = {
	read partyId: string,
	read leaderUserId: number,
	read members: { PartyMember },
}
export type PartyProjection = { party: Party | false | nil }
export type Run<Rd, X> = {
	runId: string,
	partyId: string,
	readiness: Rd,
	rejoinable: { [number]: boolean },
	closed: boolean,
	extension: X,
}
export type Admission<Rd> = {
	read ok: boolean,
	read reason: string?,
	read readiness: Rd?,
	read runId: string?,
	read request: unknown,
}
export type Replacement<M, Row> = { ok: true, member: M, row: Row } | Refused
export type ViewKind = "run" | "ready" | "refused"
export type View<Rd, Row, X> = {
	kind: ViewKind,
	userId: number,
	readiness: Rd,
	state: RunState?,
	run: Run<Rd, X>?,
	feedbackId: string?,
	reason: string?,
	seats: { Row }?,
	candidates: { PartyMember }?,
	replacementReady: boolean?,
	leaderUserId: number?,
}
export type Seat<Row> = {
	read user: (Row) -> number,
	read character: (Row) -> string?,
}
export type JourneyConfig<R, Row, Rd, P, X, A, M> = {
	read ledger: Steps<A, M>,
	read returnId: string,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read phaseIds: { string },
	read runPrefix: string,
	read party: (number) -> PartyProjection,
	read recordFor: (number) -> R?,
	read seat: Seat<Row>,
	read members: (Rd) -> { Row },
	read readiness: ({ Row }, number) -> Rd,
	read readRows: (unknown) -> { Row }?,
	read admit: (number, PartyProjection, { [number]: R }, string, string, unknown?) -> Admission<Rd>,
	read replacement: (number, R) -> Replacement<M, Row>,
	read project: (View<Rd, Row, X>) -> P,
	read publish: (number, P) -> (),
	read recover: ({ string }, string, string) -> (),
	read clock: () -> number,
	read extension: () -> X,
	read replacementSafe: ((string) -> boolean)?,
	read commitReplacement: ((Run<Rd, X>, Plan<A>, { Row }, number, number) -> boolean)?,
	read beforeComplete: ((Run<Rd, X>, RunState, string, string) -> Refused?)?,
	read completed: ((Run<Rd, X>) -> ())?,
	read pending: ((Run<Rd, X>) -> boolean)?,
}
export type Started = { ok: true, runId: string, state: RunState }
export type StartResult = Refused | Started
export type ReplacementSeatResult<Rd, X> = Refused | { ok: true, run: Run<Rd, X>, state: RunState }
export type ReplacementResult = Refused | { ok: true, state: RunState }
export type MemberResult = TransitionResult | Refused | { ok: true, pending: true } | { ok: true, closed: true }
export type RestoreResult = Refused | { ok: true, replayed: boolean }
export type LeaveResult = Refused | { ok: true }
export type Journey<Rd, P, X> = {
	read readiness: (number, unknown?) -> P,
	read project: (Run<Rd, X>, number, string?) -> P,
	read start: (number, unknown?) -> StartResult,
	read replacementSeat: (number, number, string) -> ReplacementSeatResult<Rd, X>,
	read replace: (number, number, string) -> ReplacementResult,
	read observeWorldOutcome: (string, string, string) -> TransitionResult | Refused,
	read wipe: (number) -> MemberResult,
	read disconnect: (number) -> MemberResult,
	read reconnect: (number) -> MemberResult,
	read depart: (number) -> MemberResult,
	read expireLapsed: (string) -> (),
	read restore: (unknown) -> RestoreResult,
	read release: (string) -> boolean,
	read retireSettled: () -> number,
	read memberUserIds: (string) -> { number },
	read openRunIds: () -> { string },
	read runs: () -> { Run<Rd, X> },
	read leave: (number) -> LeaveResult,
	read verifyParty: (number) -> boolean,
	read activeUserIds: (string) -> { number },
	read runForUser: (number) -> Run<Rd, X>?,
	read stop: () -> (),
}
Reason = table.freeze({
	invalidConfiguration = "invalid_configuration",
	invalidRequest = "invalid_request",
	acceptanceConflict = "acceptance_conflict",
	runNotAccepted = "run_not_accepted",
	runNotEntered = "run_not_entered",
	replacementUnavailable = "replacement_unavailable",
	unknownMember = "unknown_member",
	replacementPending = "replacement_pending",
	revisionConflict = "revision_conflict",
	runNotSettled = "run_not_settled",
	clockInvalid = "clock_invalid",
	reconnectReserved = "reconnect_reserved",
	journeyDependenciesInvalid = "journey_dependencies_invalid",
	runAlreadyActive = "run_already_active",
	partyMemberRunActive = "party_member_run_active",
	leaderRequired = "leader_required",
	replacementCheckpointRequired = "replacement_checkpoint_required",
	replacementSeatReserved = "replacement_seat_reserved",
	replacementPartyRequired = "replacement_party_required",
	profileMissing = "profile_missing",
	replacementLeaseRefused = "replacement_lease_refused",
	runNotActive = "run_not_active",
	phaseConflict = "phase_conflict",
	memberMissing = "member_missing",
	restoreInvalid = "restore_invalid",
})
function journey<R, Row, Rd, P, X, A, M>(deps: JourneyConfig<R, Row, Rd, P, X, A, M>): (Journey<Rd, P, X>?, string?)
function ledger<A, M>(config: LedgerConfig<A, M>): (Ledger<A, M>?, string?)
```

## `roblox.party`

[Source](../src/roblox/party.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.party.StoreOutcome` = `kernel.result.Result<unknown>`
- `roblox.party.Store` = `kernel.store.Port`

```luau
export type Dependencies = {
	store: Store,
	keyForParty: (string) -> string,
	readMembership: (string) -> unknown,
}
export type PartyOutcome = {
	ok: boolean,
	reason: string?,
	replayed: boolean,
	found: boolean,
	party: CoreState?,
}
export type Service = {
	open: (request: unknown) -> PartyOutcome,
	invite: (request: unknown) -> PartyOutcome,
	accept: (request: unknown) -> PartyOutcome,
	decline: (request: unknown) -> PartyOutcome,
	leave: (request: unknown) -> PartyOutcome,
	kick: (request: unknown) -> PartyOutcome,
	transferLeader: (request: unknown) -> PartyOutcome,
	acceptLeaderTransfer: (request: unknown) -> PartyOutcome,
	disband: (request: unknown) -> PartyOutcome,
	setLootMode: (request: unknown) -> PartyOutcome,
	markAbsent: (request: unknown) -> PartyOutcome,
	markPresent: (request: unknown) -> PartyOutcome,
	sweep: (request: unknown) -> PartyOutcome,
	read: (partyId: unknown) -> PartyOutcome,
}
export type MountResult = {
	ok: boolean,
	service: Service?,
	reason: string?,
}
export type Config = { core: Membership.Core, schemaVersion: number, maxText: number }
function System.party(config: Config)
	mount = function PartyService.mount(dependencies: Dependencies?): MountResult
```

## `roblox.persistence.store`

[Source](../src/roblox/persistence/store.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.persistence.store.Port` = `kernel.store.Port`

```luau
export type Backend = {
	read getUncachedOutcome: ((string) -> Host.Outcome)?,
	read updateOutcome: (string, Store.Transform) -> Host.Outcome,
}
export type API = { read new: typeof(new) }
function new(host: Backend): Port
	read = function read(key: string): Result.Result<Store.Readback>
	update = function update(key: string, transform: Store.Transform): Result.Result<Store.Readback>
```

## `roblox.professions`

[Source](../src/roblox/professions.luau)

```luau
export type Fields = {
	inventory: { [string]: number },
	gold: number,
	read faction: string,
	read bagItem: string?,
	professions: State,
}
export type CommitResult = {
	ok: boolean,
	outcome: "committed" | "replayed" | "rejected" | "not_durable",
	reason: string?,
}
export type ProfilePort<C, F> = {
	read: (C) -> F?,
	updateProfile: (C, (F) -> F) -> (),
	removeGold: (C, number) -> boolean,
	addGold: (C, number) -> (),
	requestSave: ((C) -> ())?,
	saveProfile: ((C) -> boolean)?,
}
export type SkinTarget = { key: string, mobId: string, x: number, z: number }
export type World<P> = {
	node: (string) -> { kindId: string, x: number, z: number }?,
	sample: (P) -> Sample?,
	stations: (P) -> { [string]: boolean },
	trainerGroup: (P) -> string?,
	nearWater: (P) -> boolean,
	corpse: (P) -> SkinTarget?,
}
export type WorkKind = "gather" | "skin" | "craft"
export type GatherPayload = { nodeId: string, nodeKind: Types.NodeKind }
export type SkinPayload = { corpseKey: string, skinRow: Types.SkinRow }
export type CraftPayload = { recipeId: string }
export type WorkPayload = GatherPayload | SkinPayload | CraftPayload
export type WorkMetadata = { session: ActionSession, trackReceipt: string }
export type GatherEntry = WorkMetadata & { kind: "gather", payload: GatherPayload }
export type SkinEntry = WorkMetadata & { kind: "skin", payload: SkinPayload }
export type CraftEntry = WorkMetadata & { kind: "craft", payload: CraftPayload }
export type WorkEntry = GatherEntry | SkinEntry | CraftEntry
export type RecipeView = {
	id: string,
	name: string,
	profession: string,
	requiredSkill: number,
	color: string?,
	canCraft: boolean,
	reason: string?,
	source: Types.Source,
	station: string?,
	outputItemId: string,
	outputQuantity: number,
	reagents: { Types.Reagent },
}
export type RecipeItemView = { itemId: string, name: string, canLearn: boolean, reason: string? }
export type ProfessionView = {
	id: string,
	name: string,
	kind: Skills.Kind,
	skill: number,
	cap: number,
	recipes: { RecipeView },
	recipeItems: { RecipeItemView },
}
export type ProfessionLesson = {
	id: string,
	name: string,
	known: boolean,
	canLearn: boolean,
	reason: string?,
	cost: number,
}
export type RecipeLesson = {
	id: string,
	name: string,
	profession: string,
	status: string,
	cost: number,
	requiredSkill: number,
	preview: string,
}
export type SupplyView = { itemId: string, price: number, stock: number?, canBuy: boolean, reason: string? }
export type TrainerBook = {
	group: string,
	professions: { ProfessionLesson },
	recipes: { RecipeLesson },
	supplies: { SupplyView },
}
export type Book<X> = {
	professions: { ProfessionView },
	primaryFree: number,
	trainer: TrainerBook?,
	stations: { [string]: boolean },
	chapterProgress: X?,
	repair: { price: number, requestId: string, pending: boolean, canRepair: boolean }?,
}
export type ResultExtras = {
	yields: { Harvest.Yield }?,
	produced: { itemId: string, quantity: number }?,
	quality: string?,
	skillUp: boolean?,
	skill: number?,
	profession: string?,
	color: string?,
	chapterProgressAwarded: number?,
	nodeId: string?,
	recipeId: string?,
	itemId: string?,
	price: number?,
}
export type ResultMessage = ResultExtras & { kind: "result", action: string, ok: boolean, reason: string? }
export type Message<X> =
	ResultMessage
	| { kind: "book", book: Book<X>, open: boolean? }
	| { kind: "cast", action: WorkKind | "fish", key: string, duration: number, endsAt: number }
	| { kind: "bite" }
export type Handle<P> = {
	read handle: (P, unknown, unknown, unknown) -> (),
	read interrupt: (P, string) -> (),
	read step: () -> (),
	read forget: (P) -> (),
	read harvestedSlots: () -> { [string]: number },
}
export type CorePort = {
	read SKILL_CAP: number,
	read catalogue: { Profession },
	read normalize: (unknown) -> State,
	read profession: (unknown) -> Profession?,
	read skillOf: (State, string) -> number,
	read colorFor: (number, Types.Thresholds) -> string?,
	read primarySlotsFree: (State) -> number,
	read canLearn: (State, unknown) -> (boolean, string?),
	read learn: (State, unknown) -> (State?, string?),
	read unlearn: (State, unknown) -> (State?, string?),
	read learnRecipe: (State, unknown, "trainer" | "item") -> (State?, string?),
	read learnFromItem: (State, unknown) -> (State?, string?, Recipe?),
	read trainerRoster: (State, string) -> { { recipe: Recipe, status: string, cost: number } },
}
export type Policy<F, X> = {
	read core: CorePort,
	read crafting: {
		read plan: (State, unknown, { [string]: number }, { [string]: boolean }) -> Craft.Plan,
		read craft: (
			State,
			unknown,
			{ [string]: number },
			{ [string]: boolean },
			number,
			number?,
			number?
		) -> Craft.Outcome,
	},
	read fishing: {
		read idle: () -> Fish.Line,
		read cast: (Fish.Line, State, number, number) -> (Fish.Line?, string?),
		read observe: (Fish.Line, number) -> Fish.Line,
		read hook: (Fish.Line, number) -> (boolean, string),
		read reel: (State, string, () -> number) -> Fish.Catch,
	},
	read gather: {
		read harvestNode: (State, Types.NodeKind, () -> number) -> Harvest.Outcome,
		read skinCorpse: (State, Types.SkinRow, () -> number) -> Harvest.Outcome,
		read canAttempt: (State, string, Types.NodeKind | Types.SkinRow) -> (boolean, string?),
	},
	read session: {
		read begin: (Sessions.Kind, string, number, Sample) -> (ActionSession?, string?),
		read check: (ActionSession, Sample) -> (string, string?),
	},
	read nodes: {
		read available: ({ [string]: number }, string, number, number) -> boolean,
		read slotAt: (number, number) -> number,
		read kind: (unknown) -> Types.NodeKind?,
		read skinFor: (unknown) -> Types.SkinRow?,
		read GATHER_RANGE_STUDS: number,
		read CORPSE_RANGE_STUDS: number,
		read CRAFT_SEC: number,
	},
	read recipes: {
		read all: { Recipe },
		read get: (unknown) -> Recipe?,
		read forProfession: (string) -> { Recipe },
		read forRecipeItem: (unknown) -> Recipe?,
	},
	read trainers: {
		read LEARN_COST: number,
		read group: (unknown) -> { professions: { string }, supplies: { { itemId: string, price: number } } }?,
		read groupOfProfession: (string) -> string?,
		read supplyPrice: (string, string) -> number?,
	},
	read inventory: {
		read capacity: (string?) -> number,
		read entries: ({ [string]: number }) -> number,
		read addToBag: ({ [string]: number }, string, number) -> { [string]: number },
		read removeFromBag: ({ [string]: number }, string, number) -> ({ [string]: number }, boolean),
	},
	read maxStack: number,
	read maxIdLength: number,
	read vendorWindow: number,
	read repairGroup: string,
	read fishingTool: string,
	read fishingId: string,
	read skinningId: string,
	read itemName: (string) -> string,
	read recipeAllowed: (F, Recipe) -> boolean,
	read recordProgress: (F, string, string, string?) -> number,
	read progress: (F) -> X?,
	read repairQuote: (F) -> number,
	read repair: (F, number) -> (F?, string?),
	read earnQuestInputs: (
		State,
		{ [string]: number },
		{ [string]: { [string]: number } }
	) -> (State, { [string]: number }, boolean),
}
export type Deps<P, C, F, X> = {
	read questCounts: ((P) -> { [string]: { [string]: number } }?)?,
	read profiles: ProfilePort<C, F>,
	read context: (P) -> C?,
	read zoneId: string,
	read clock: () -> number,
	read rng: () -> number,
	read world: World<P>,
	read send: (P, Message<X>) -> (),
	read eventId: () -> string,
	read commit: (C, string, (F) -> (F?, string?)) -> CommitResult,
}
export type IntentPayload = { action: string, arg: string?, extra: string? }
function Service.decodeIntent(action: unknown, arg: unknown, extra: unknown): IntentPayload?
	action = action
	arg = arg
	extra = extra
function Service.new<P, C, F, X>(deps: Deps<P, C, F & Fields, X>, policy: Policy<F & Fields, X>): Handle<P>
	handle = function service.handle(player: P, action: unknown, arg: unknown, extra: unknown)
	interrupt = function service.interrupt(player: P, reason: string)
	step = function service.step()
	forget = function service.forget(player: P)
	harvestedSlots = function service.harvestedSlots(): { [string]: number }
```

## `roblox.profile-sessions`

[Source](../src/roblox/profile-sessions.luau)

```luau
export type Owner = {
	read own: (() -> ()) -> () -> (),
	read createChild: () -> Owner,
	read dispose: () -> (),
	read size: () -> number,
}
export type Outcome = { ok: boolean, reason: string?, expiresAt: number? }
export type Dependencies<C, P> = {
	clock: () -> number,
	schedule: (number, () -> ()) -> () -> (),
	spawn: ((() -> ()) -> () -> ())?,
	wait: (() -> ())?,
	report: ("write" | "drain" | "held", string, string?) -> (),
	renewalDelay: number,
	retryDelay: number,
	drainBudget: number,
	jitter: () -> number,
	jitterFraction: number,
	keyFor: (C) -> string,
	same: (C, C) -> boolean,
	write: (P, C, number, () -> boolean, boolean, number) -> Outcome,
}
function Sessions.new<C, P>(owner: Owner, deps: Dependencies<C, P>)
	admit = function admit(context: C, leaseExpiresAt: number, profile: () -> P?, onReleased: () -> ())
	save = function save(context: C): Outcome
	requestSave = function requestSave(context: C): boolean
	unload = function unload(context: C): Outcome
	drain = function drain(): { [string]: Outcome }
	isAdmitted = function isAdmitted(context: C): boolean
	ownedTaskCount = function ownedTaskCount(context: C): number
	dispose = function dispose()
```

## `roblox.profile-transaction`

[Source](../src/roblox/profile-transaction.luau)

```luau
export type Outcome = "committed" | "rolled_back" | "ambiguous" | "rejected"
export type Restoration = "not_applied" | "restored" | "superseded" | "failed"
export type Result = { outcome: Outcome, restoration: Restoration, reason: string?, saveReason: string? }
export type SessionPort<C> = { read isAdmitted: (C) -> boolean, read save: (C) -> Sessions.Outcome }
export type Dependencies<C, P> = {
	sessions: SessionPort<C>,
	keyFor: (C) -> string,
	live: (C) -> P?,
	replace: (C, P, P) -> boolean,
	readback: (C) -> (P?, string?),
	copy: (P) -> P,
	equal: (P, P) -> boolean,
	verify: (P, P) -> boolean,
}
function new<C, P>(deps: Dependencies<C, P>)
	commit = function commit(context: C, change: (P) -> (P?, string?)): Result
	finalize = function finalize(context: C, previous: P, expected: P): Result
```

## `roblox.profile-transfer`

[Source](../src/roblox/profile-transfer.luau)

```luau
export type Identity = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Outcome = "committed" | "replayed" | "rejected" | "not_durable"
export type Result = {
	ok: boolean,
	outcome: Outcome,
	reason: string?,
}
export type Reader<P> = {
	read profile: (Identity) -> Readable<P?>?,
}
function exclusive<K, T, F>(busy: { [K]: boolean }, key: K, refused: F, body: () -> T): T | F
function profileFor<P>(reader: Reader<P>, contextFor: (number) -> Identity?, userId: number): (P?, Identity?)
function sameSession(left: Identity?, right: Identity?): boolean
function settle(
	contextFor: (number) -> Identity?,
	userId: number,
	context: Identity,
	strict: boolean,
	run: () -> Result
): Result
```

## `roblox.quest-durability`

[Source](../src/roblox/quest-durability.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.quest-durability.Lease` = `core.identity.character-lease.Record`
- `roblox.quest-durability.SessionState` = `core.persistence.profile-session.State`
- `roblox.quest-durability.QuestRecord` = `core.quest.journal.Record`
- `roblox.quest-durability.OutcomeStore` = `kernel.store.Port`

```luau
export type Quests = { [string]: Journal.QuestProgress }
export type SessionDependencies = {
	store: OutcomeStore,
	leaseKeyFor: (string) -> string,
	zoneKeyFor: (string, string) -> string,
	leaseZoneFamily: { string }?,
	clock: () -> number,
}
export type Deps = SessionDependencies & {
	schedule: (number, () -> ()) -> (),
	scheduleLeaseRenewal: ((number, () -> ()) -> ())?,
	saveDelaySeconds: number?,
}
export type Acquired<Z> = { ok: true, reason: string?, session: SessionState, lease: Lease, zoneSnapshot: Z }
export type Refused = { ok: false, reason: string?, session: nil, lease: nil, zoneSnapshot: nil }
export type Acquisition<Z> = Acquired<Z> | Refused
export type Saved<Z> = { ok: true, reason: string?, lease: Lease, zoneSnapshot: Z }
export type SaveRefused = { ok: false, reason: string?, lease: Lease?, zoneSnapshot: nil }
export type SaveOutcome<Z> = Saved<Z> | SaveRefused
export type SessionPort<Z> = {
	read acquireAndHydrate: (SessionDependencies, string, string, string, string) -> Acquisition<Z>,
	read saveZoneQuests: (SessionDependencies, SessionState, Lease, Z, Quests) -> SaveOutcome<Z>,
}
export type SnapshotView = { read found: boolean, read revision: number, read quests: unknown }
export type LapseRecovery = { read reasons: { [string]: boolean }, read maxAttempts: number }
export type RepairProgress = (string, string, string, Journal.QuestProgress) -> { [string]: number }?
export type Config<Z> = {
	read journal: Journal.API,
	read copyLease: index<LeaseRecordTypes.API, "copy">,
	read renew: index<LeaseStore.API, "renew">,
	read release: index<LeaseStore.API, "release">,
	read session: SessionPort<Z>,
	read snapshot: (Z) -> SnapshotView,
	read leaseSeconds: number,
	read renewSeconds: number,
	read retrySeconds: number,
	read defaultSaveDelay: number,
	read maxConsecutiveSaveFailures: number,
	read fenceLossReasons: { [string]: boolean },
	read lapseRecovery: LapseRecovery?,
	read repairProgress: RepairProgress?,
}
export type AttachAccepted = {
	ok: true,
	reason: string?,
	found: boolean?,
	quests: Quests,
	semanticEventIds: { [string]: boolean },
	record: QuestRecord,
	repaired: { string }?,
}
export type AttachRefused = {
	ok: false,
	reason: string?,
	found: nil?,
	quests: nil?,
	semanticEventIds: nil?,
	record: nil?,
	repaired: nil?,
}
export type AttachOutcome = AttachAccepted | AttachRefused
export type Result = { ok: boolean, reason: string?, skipped: boolean? }
export type DirtyResult = { read ok: boolean, read reason: string? }
export type DirtyRefusal = { read index: number, read characterId: string?, read reason: string }
export type DirtyBatchResult = { read ok: boolean, read refused: { DirtyRefusal } }
export type Handle = {
	read attach: (string, string, string, string) -> AttachOutcome,
	read flush: (string) -> Result,
	read markDirty: (string, unknown) -> boolean,
	read markDirtyBatch: ({ unknown }) -> boolean,
	read admitDirty: (string, unknown) -> DirtyResult,
	read admitDirtyBatch: ({ unknown }) -> DirtyBatchResult,
	read stopWrites: (string) -> boolean,
	read overwriteRecord: (string, unknown) -> Result,
	read detach: (string) -> { ok: boolean, reason: string? },
	read drain: () -> { [string]: { ok: boolean, reason: string? } },
	read isAttached: (string) -> boolean,
	read canWrite: (string) -> boolean,
	read phase: (string) -> string?,
}
export type API = { read new: (Deps) -> Handle }
function configure<Z>(config: Config<Z>): API
	new = function new(deps: Deps): Handle
```

## `roblox.remote-admission`

[Source](../src/roblox/remote-admission.luau)

```luau
export type Handler<P> = (P, Payload.Arguments) -> ()
export type InvokeHandler<P> = (P, ...unknown) -> ...unknown
export type Refusal<P> = {
	read player: P,
	read handler: Handler<P> | InvokeHandler<P>,
	read handlerId: number,
	read channel: string,
	read reason: string,
	read payloadSize: number,
}
export type Options<P> = {
	lane: RateLimit.Config?,
	cost: (number | ((P, ...unknown) -> number))?,
	refused: ((P, string) -> ())?,
	refusedRecord: ((Refusal<P>) -> ())?,
	refusedArgs: InvokeHandler<P>?,
}
export type Invoker<P> = { read call: (P, ...unknown) -> ...unknown, read remove: () -> () }
export type Lane<P> = { read admit: (P, ...unknown) -> boolean, read remove: () -> () }
export type Dispatch = { accepted: number, refused: number, reason: string? }
export type Dependencies<E, P> = {
	clock: () -> number,
	keyFor: (P) -> string,
	budget: (string) -> RateLimit.Config,
	payload: Payload.Config?,
	decode: ((...unknown) -> Result.Result<Payload.Arguments>)?,
	maxChannels: number?,
	maxHandlers: number?,
	maxKeys: number?,
	maxText: number?,
	refusalWindow: number?,
	noticePolicy: ("window" | "streak")?,
	retainBudgets: boolean?,
	spawn: ((() -> ()) -> ())?,
	connect: (E, (P, ...unknown) -> ()) -> () -> (),
	own: (() -> ()) -> (),
	notify: (string, P, string) -> (),
}
function new<E, P>(deps: Dependencies<E, P>)
	serve = function serve(name: string, event: E, handler: Handler<P>, options: Options<P>?): () -> ()
	register = function register(name: string, handler: Handler<P>, supplied: Options<P>?): () -> ()
	registerRaw = function registerRaw(name: string, handler: InvokeHandler<P>, options: Options<P>?): () -> ()
	serveInvoke = function serveInvoke(name: string, handler: InvokeHandler<P>, options: Options<P>?): Invoker<P>
	lane = function lane(name: string, options: Options<P>?): Lane<P>
	dispatch = function dispatchAdmitted(name: string, player: P, ...: unknown): boolean
	receive = function receive(name: string, player: P, ...: unknown): Dispatch
	forget = function forget(key: string)
	served = function served(name: string): number
	dispose = function dispose()
```

## `roblox.remote-events`

[Source](../src/roblox/remote-events.luau)

```luau
export type Host<Event, Player, Handler, Options> = {
	register: (string, Handler, Options?) -> () -> (),
	served: (string) -> number,
	connect: (Event, (Player, ...unknown) -> ()) -> () -> (),
	receive: (string, Player, ...unknown) -> (),
	own: (() -> ()) -> (),
}
function Events.transport<Event, Player, Handler, Options>(host: Host<Event, Player, Handler, Options>)
	serve = function serve(name: string, event: Event, handler: Handler, options: Options?): () -> ()
```

## `roblox.roster-lobby-assembly`

[Source](../src/roblox/roster-lobby-assembly.luau)

```luau
export type Loaded<T> = { read ok: boolean, read value: T?, read reason: string? }
export type Keys = {
	read lease: (string) -> string,
	read tombstone: (number) -> string,
}
export type Profiles = {
	read key: (string) -> string?,
	read live: (unknown, number) -> boolean,
	read arrived: (unknown, number, string, string) -> boolean,
}
export type AdmitterPorts<F> = {
	read loadAccount: (number) -> unknown,
	read acquireLease: (number, string, string, string) -> Loaded<Lobby.Lease>,
	read releaseLease: (number, string, string, string, number) -> Loaded<unknown>,
	read readProfile: (ProfileAdmission.Context) -> Loaded<unknown>,
	read createProfile: (ProfileAdmission.Context, F) -> Loaded<unknown>,
	read clock: () -> number,
}
export type RosterKernel = {
	read validate: (unknown) -> Roster.Roster,
	read ACCOUNT_LIMIT: number,
	read REALM_LIMIT: number,
}
export type Retirement = {
	read prefix: string,
	read retiredId: (Roster.CharacterIdentity) -> string?,
	read refused: ((number, string, string) -> ())?,
	read retired: ((number, string, string) -> ())?,
}
export type RetiringDependencies<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read submit: (unknown, unknown) -> Deletion.SubmitResult,
	read tombstoneFor: (unknown, unknown) -> Deletion.TombstoneResult,
	read accountLimit: number,
	read retirement: Retirement,
}
export type Destinations = {
	read destinations: { Routing.DestinationProjection },
	read resolve: (Lobby.Selected, { string }, string) -> unknown,
	read homeZone: (unknown) -> string?,
}
export type Config<E, S, F> = {
	read repository: Creation.Repository<E>,
	read store: Store.Port,
	read records: Store.Port?,
	read keys: Keys,
	read leases: LeaseStore.API,
	read leaseRecord: CharacterLease.API,
	read leaseSeconds: number,
	read profiles: Profiles,
	read admitter: (AdmitterPorts<F>) -> ProfileAdmission.Admit<F>?,
	read creation: (Creation.AuthorityDependencies<E>) -> (Creation.Authority<S>?, string?),
	read approveName: (number, string) -> (boolean, string?),
	read persistence: (Deletion.PersistenceDependencies) -> (Deletion.Persistence?, string?),
	read deletion: (Deletion.AuthorityDependencies<E>) -> (Deletion.Authority?, string?),
	read retirement: Retirement?,
	read roster: RosterKernel,
	read guid: () -> string,
	read clock: () -> number,
}
export type Listed = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read level: number,
	read daysRemaining: number,
}
export type Deleting = {
	read recent: (number) -> { unknown }?,
	read delete: (number, string) -> Deletion.SubmitResult,
	read restore: (number, string) -> Deletion.RestoreResult,
}
export type Assembly<E, S, F> = {
	read accounts: Lobby.Accounts<Account.Account<E>>,
	read admission: Lobby.Admission<Account.Account<E>>,
	read submit: (number, unknown) -> Creation.Outcome<S>,
	read deletion: Deleting,
	read admit: ProfileAdmission.Admit<F>,
	read persistence: Deletion.Persistence,
	read loadAccount: (number) -> Loaded<Account.Account<E>>,
}
export type API = {
	read assemble: typeof(assemble),
	read retiring: typeof(retiring),
	read destinations: typeof(destinations),
	read chooseDestination: typeof(chooseDestination),
}
function assemble<E, S, F>(config: Config<E, S, F>): (Assembly<E, S, F>?, string?)
function chooseDestination(
	config: Destinations,
	selected: Lobby.Selected,
	saved: string | false | nil,
	profile: unknown,
	requested: string
): string?
function destinations(config: Destinations): Lobby.Destinations
	choose = function(selected: Lobby.Selected, card: Lobby.Card?, profile: unknown, requested: string): string?
function retiring<E>(deps: RetiringDependencies<E>): (number) -> Result.Result<Account.Account<E>>
```

## `roblox.roster-lobby`

[Source](../src/roblox/roster-lobby.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.roster-lobby.Card` = `core.identity.roster.CharacterIdentity`
- `roblox.roster-lobby.Roster` = `core.identity.roster.Roster`

```luau
export type Disconnectable = { Disconnect: (Disconnectable) -> () }
export type Subscription = (() -> ()) | Disconnectable
export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Lease = {
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read revision: number,
}
export type Selected = { read characterId: string, read realmId: string, read level: number }
export type Choice = {
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Carrier = {
	read userId: number,
	read characterId: string,
	read routeId: string,
	read fence: number,
	read destinationPlaceId: number,
	read expiresAtUnix: number,
}
export type Receipt = { read userId: number, read characterId: string, read profileVersion: number }
export type Boundary = {
	read stage: string,
	read source: string,
	read outcome: string,
	read requestId: string,
	read actor: string,
}
export type Outcome = { read phase: string, read reason: string?, read stop: (() -> string)? }
export type Loaded<A> = { read ok: boolean, read value: A?, read reason: string? }
export type Released = { read ok: boolean }
export type Invalid = { read reason: string, read field: string? }
export type Admitted = {
	read ok: boolean,
	read reason: string?,
	read lease: Lease?,
	read context: Context?,
	read releaseReason: string?,
	read profileInvalid: Invalid?,
}
export type AdmissionRequest<A> = {
	read userId: number,
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read account: A,
}
export type ProjectionRequest = { read requestId: string }
export type SelectionRequest = { read requestId: string, read characterId: string, read accountRevision: number }
export type DepartureRequest = { read requestId: string, read destinationId: string }
export type CreationRequest = Choice & { read requestId: string, read displayName: string }
export type DeletionRequest = { read requestId: string, read kind: string, read characterId: string? }
export type Handler<P> = (boolean, P, unknown) -> ()
export type Channels = {
	read projection: (unknown) -> unknown,
	read selection: (unknown) -> boolean,
	read departure: (unknown) -> boolean,
	read present: () -> boolean,
}
export type Players<P> = {
	read userId: (P) -> number?,
	read present: (P) -> boolean,
	read getPlayers: () -> { P },
	read connectAdded: ((P) -> ()) -> Subscription,
	read connectRemoving: ((P) -> ()) -> Subscription,
	read mark: (P, string) -> (),
}
export type Accounts<A> = {
	read load: (number) -> Loaded<A>,
	read validate: (unknown) -> Roster,
	read acknowledgeRetirement: ((A) -> (A?, string?))?,
	read releaseLease: (number, string, string, string, number) -> Released,
	read accountLimit: number,
	read realmLimit: number,
}
export type Selection<A> = {
	read initial: () -> unknown,
	read load: (unknown, A, number) -> unknown,
	read select: (unknown, A, number, unknown) -> unknown,
	read revalidate: (unknown, A, number, unknown) -> Selected?,
}
export type Admission<A> = {
	read admit: (AdmissionRequest<A>, ((string) -> ())?) -> Admitted,
	read leaseHeldSeconds: (string) -> number?,
}
export type Profiles = {
	read load: (Context) -> unknown,
	read current: (Context) -> unknown,
	read unload: (Context) -> boolean,
	read project: (unknown, number, string) -> unknown,
	read lockedByAnotherSession: (unknown) -> boolean,
}
export type Sessions<P> = {
	read bind: (P, Context) -> (boolean, string?),
	read release: (P, Context?) -> boolean,
	read current: (P) -> Context?,
}
export type Wire = {
	read decodeProjection: (unknown) -> ProjectionRequest?,
	read projected: (string, unknown, number, unknown) -> unknown,
	read projectionRefused: (string, string) -> unknown,
	read decodeSelection: (unknown) -> SelectionRequest?,
	read selectionAccepted: (string, string, number, number, unknown) -> unknown,
	read selectionRefused: (string, string, number?) -> unknown,
	read decodeDeparture: (unknown) -> DepartureRequest?,
	read departureAccepted: (string, string) -> unknown,
	read departureRefused: (string, string) -> unknown,
}
export type Creation<P> = {
	read decode: (unknown) -> CreationRequest?,
	read choose: (CreationRequest) -> (Choice?, string?),
	read submit: (number, unknown) -> unknown,
	read accepted: (string, string, unknown, number) -> unknown,
	read refused: (string, string) -> unknown,
	read paused: (() -> boolean)?,
	read created: ((P, Choice) -> ())?,
}
export type Deletion = {
	read decode: (unknown) -> DeletionRequest?,
	read recent: (number) -> { unknown }?,
	read delete: (number, string) -> unknown,
	read restore: (number, string) -> unknown,
	read published: (string, unknown, { unknown }, number) -> unknown,
	read refused: (string, string) -> unknown,
}
export type Destinations = {
	read choose: (Selected, Card?, unknown, string) -> string?,
	read resolve: (Selected, Card?, string) -> unknown,
}
export type Party = { read partyId: string, read members: { number } }
export type Reservation = {
	read applies: (string) -> boolean,
	read party: ((number) -> Party?)?,
	read reserve: (unknown) -> unknown,
	read cancel: (Carrier) -> unknown,
	read matchmakingType: string?,
}
export type Teleport<P, O> = {
	read createOptions: () -> (O, (() -> ())?),
	read carry: (O, Carrier, string?) -> (),
	read carried: (O) -> unknown,
	read teleport: (number, P, O) -> unknown,
	read connectFailed: ((P, number, O) -> ()) -> Subscription,
}
export type Serve<P> = {
	read projection: ((boolean, P, unknown) -> unknown) -> () -> (),
	read selection: (Handler<P>) -> Subscription,
	read departure: (Handler<P>) -> Subscription,
	read creation: ((Handler<P>) -> Subscription)?,
	read deletion: (Handler<P>) -> Subscription,
}
export type Send<P> = {
	read selection: (P, unknown) -> (),
	read departure: (P, unknown) -> (),
	read creation: ((P, unknown) -> ())?,
	read deletion: (P, unknown) -> (),
}
export type Hooks<P> = {
	read visitStarted: ((P) -> ())?,
	read visitEnded: ((P) -> ())?,
	read direct: ((P, Channels) -> ())?,
	read boundary: ((P, Boundary) -> ())?,
	read refusal: ((number, string, string?) -> ())?,
	read departed: ((boolean) -> ())?,
	read timing: ((string, number) -> (string) -> ())?,
	read log: ((string) -> ())?,
}
export type Ports<P, A, O> = {
	read players: Players<P>,
	read accounts: Accounts<A>,
	read selection: Selection<A>,
	read admission: Admission<A>,
	read profiles: Profiles,
	read sessions: Sessions<P>,
	read receipt: (P, Receipt?) -> boolean,
	read profileVersion: number,
	read wire: Wire,
	read creation: Creation<P>?,
	read deletion: Deletion,
	read destinations: Destinations,
	read routing: Routing.API,
	read policy: Routing.Policy,
	read handoff: (unknown) -> Carrier?,
	read reservation: Reservation?,
	read travelPaused: (() -> boolean)?,
	read teleport: Teleport<P, O>,
	read serve: Serve<P>,
	read send: Send<P>,
	read hooks: Hooks<P>?,
	read sessionId: string,
	read operationId: (number, number) -> string,
	read clock: () -> number,
	read registerClose: (() -> ()) -> () -> boolean,
	read dispose: () -> boolean,
	read report: (string) -> unknown,
}
export type EntryStatus = {
	read userId: number,
	read cancelled: boolean?,
	read departureState: string?,
	read admitted: boolean?,
	read token: string?,
	read creating: boolean?,
}
export type Snapshot = {
	read userId: number?,
	read present: boolean?,
	read allowed: boolean?,
	read entry: EntryStatus?,
}
export type API = {
	read start: <P, A, O>(Ports<P, A, O>) -> Outcome,
	read refusal: (Snapshot) -> string?,
	read SELECTION_REASONS: { [string]: string },
	read CREATION_REASONS: { [string]: string },
	read DELETION_REASONS: { [string]: string },
}
CREATION_REASONS = {
	invalid_authorship = "name_invalid",
	name_claim_invalid = "name_invalid",
	name_filtered = "name_filtered",
	name_filter_unavailable = "unavailable",
	name_taken = "name_taken",
	roster_conflict = "roster_full",
}
DELETION_REASONS = {
	invalid_request = "invalid_request",
	identity_invalid = "invalid_request",
	character_absent = "character_absent",
	creation_in_progress = "creation_in_progress",
	deletion_in_progress = "deletion_in_progress",
	tombstone_absent = "tombstone_absent",
	tombstone_expired = "tombstone_expired",
	name_taken = "name_taken",
}
SELECTION_REASONS = {
	revision_stale = "stale_revision",
	intent_stale = "stale_revision",
	character_unowned = "character_unowned",
}
function refusal(snapshot: Snapshot): string?
function start<P, A, O>(ports: Ports<P, A, O>): Outcome
	phase = "started"
	stop = function(): string
```

## `roblox.screen-labels`

[Source](../src/roblox/screen-labels.luau)

```luau
export type ScreenRect = {
	left: number,
	top: number,
	right: number,
	bottom: number,
}
export type ScreenPlate = {
	id: string,
	distanceStuds: number,
	rect: ScreenRect,
	priority: number?,
}
export type ScreenPlacement = {
	rect: ScreenRect,
	collapsed: boolean,
}
function Labels.contains(outer: ScreenRect, inner: ScreenRect): boolean
function Labels.create(tuning: {
	maximum: number,
	farDistance: number,
	farCount: number,
	focusPriority: number,
	defaultPriority: number,
})
	placementForScreen = function placementForScreen(
			plates: { ScreenPlate },
			hudReserves: { ScreenRect }?,
			topbarFloorY: number?,
			screenBounds: ScreenRect?
		): { [string]: ScreenPlacement }
function Labels.horizontalAvoidance(label: ScreenRect, band: ScreenRect, gap: number): number
function Labels.rect(left: number, top: number, width: number, height: number): ScreenRect
function rectsOverlap(left: ScreenRect, right: ScreenRect): boolean
```

## `roblox.social-fellowship`

[Source](../src/roblox/social-fellowship.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.social-fellowship.FellowshipMemberView` = `roblox.internal.social-views.FellowshipMemberView`
- `roblox.social-fellowship.StewardAuditView` = `roblox.internal.social-views.StewardAuditView`
- `roblox.social-fellowship.PendingFellowshipInviteView` = `roblox.internal.social-views.PendingFellowshipInviteView`
- `roblox.social-fellowship.FellowshipView` = `roblox.internal.social-views.FellowshipView`

```luau
export type BankMembership = { fellowshipId: string, role: "member" | "steward", memberIds: { number } }
export type FellowshipResponse = {
	read ok: boolean,
	read state: FellowshipState?,
	read replayed: boolean,
	read reason: string?,
}
export type Dependencies = {
	read fellowshipRecords: RecordService?,
	read realmFor: (number) -> string?,
	read clock: () -> number,
	read guildHomeCatalog: (() -> unknown)?,
	read relationsFor: ((number, { number }, number) -> GroupCoreTypes.Relations?)?,
}
export type Service = {
	read createFellowship: (number, string) -> FellowshipResponse,
	read fellowshipInvite: (number, number) -> FellowshipResponse,
	read pendingFellowshipInvite: (number) -> PendingFellowshipInviteView | false,
	read answerFellowshipInvite: (number, boolean) -> FellowshipResponse,
	read fellowshipMemberIntent: (number, string, number?, unknown?) -> FellowshipResponse,
	read bankMembership: (number, boolean) -> (BankMembership?, string?),
	read fellowshipProjection: (number) -> FellowshipView | false,
	read fellowshipAudience: (number) -> { number },
	read fellowshipNoticed: (string) -> { number },
	read fellowshipSeen: (number) -> FellowshipResponse,
	read fellowshipSettle: (number) -> string?,
	read fellowshipEnsureSettled: (number) -> (),
	read forgetPlayer: (number) -> (),
}
export type Config = {
	read slots: (unknown) -> { Homes.Slot }?,
	read slotFor: (unknown, unknown) -> Homes.Slot?,
	read admit: (unknown, unknown, unknown, GroupCoreTypes.Authority?) -> GroupCoreTypes.Decision,
	read visibleRoster: (unknown, unknown, unknown) -> { number }?,
	read inviteTtlSec: number,
	read stewardAbsenceSec: number,
	read seenRefreshSec: number,
	read fellowshipId: (string) -> string,
	read memberFallback: (number) -> string,
}
export type API = {
	read create: (Dependencies, SocialHost.Host, (number) -> string?, () -> string, (string) -> ()) -> Service,
}
function configure(config: Config): API
```

## `roblox.social-formation`

[Source](../src/roblox/social-formation.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.social-formation.FormationInviteView` = `roblox.internal.social-views.FormationInviteView`
- `roblox.social-formation.FounderView` = `roblox.internal.social-views.FounderView`
- `roblox.social-formation.ActiveFormationView` = `roblox.internal.social-views.ActiveFormationView`
- `roblox.social-formation.FormationView` = `roblox.internal.social-views.FormationView`

```luau
export type FeePort = {
	read hold: (number, string) -> Transfer.Result,
	read commit: (number, string) -> Transfer.Result,
	read refund: (number, string) -> Transfer.Result,
}
export type FormationResponse = {
	read ok: boolean,
	read state: FormationState?,
	read replayed: boolean,
	read reason: string?,
	read fellowshipId: string?,
	read founderUserId: number?,
}
export type Dependencies = {
	read fellowshipRecords: RecordService?,
	read realmFor: (number) -> string?,
	read clock: () -> number,
	read guildHomeCatalog: (() -> unknown)?,
	read relationsFor: ((number, { number }, number) -> GroupCoreTypes.Relations?)?,
	read guildFee: FeePort?,
}
export type Service = {
	read start: (number, string) -> FormationResponse,
	read invite: (number, number) -> FormationResponse,
	read answer: (number, string) -> FormationResponse,
	read complete: (number) -> FormationResponse,
	read projection: (number) -> FormationView | false,
	read settle: (number) -> FormationResponse,
}
export type Config = {
	read slotFor: (unknown, unknown) -> Homes.Slot?,
	read admit: (unknown, unknown, unknown, GroupCoreTypes.Authority?) -> GroupCoreTypes.Decision,
	read requiredFounders: number,
	read fee: number,
	read proposerFallback: string,
}
export type API = {
	read create: (Dependencies, SocialHost.Host, (number) -> string?, () -> string, (string) -> ()) -> Service,
}
function configure(config: Config): API
```

## `roblox.social-host`

[Source](../src/roblox/social-host.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.social-host.Membership` = `roblox.social-records.Membership`

```luau
export type Response = Records.Result | Fellowship.Result
export type Host = {
	read serially: <T>(actorUserId: number, body: () -> T) -> T | Records.Refusal,
	read loadRecord: (fellowshipId: string, fresh: boolean) -> Records.Result,
	read cachedRecord: (fellowshipId: string) -> Fellowship.State?,
	read remember: (state: Fellowship.State) -> (),
	read membershipOf: (userId: number, fresh: boolean) -> Membership?,
	read cachedMembership: (userId: number) -> Membership?,
	read adopt: (userId: number, membership: Membership?) -> (),
	read forget: (userId: number) -> (),
	read settle: (userId: number) -> string?,
	read settleUnlessBusy: (userId: number) -> string?,
	read commitRecord: (fellowshipId: string, event: unknown) -> Records.Result,
	read claimThenCommit: (actorUserId: number, fellowshipId: string, commit: () -> Records.Result) -> Response,
	read isMember: (state: Fellowship.State, userId: number) -> boolean,
}
function SocialHost.fellowships(source: Records.Service?): Host
```

## `roblox.social-notes`

[Source](../src/roblox/social-notes.luau)

```luau
export type Response = { ok: boolean, reason: string? }
export type Recipient = { read userId: number, read displayName: string, read source: "guild" | "nearby" | "recent" }
export type Candidate = { read userId: number, read displayName: string, read source: "nearby" | "recent" }
export type Projection = {
	read available: boolean,
	read hidden: boolean,
	read loaded: boolean,
	read notes: { { read id: string, read fromName: string, read text: string, read read: boolean } },
	read phrases: { PhraseNoteCore.Phrase },
	read label: string?,
}
export type Dependencies = {
	read phraseNotes: Records.Inbox?,
	read phraseCatalog: (() -> unknown)?,
	read clock: () -> number,
	read notePermitted: ((number, number) -> string?)?,
	read filterPreset: ((number, string) -> string?)?,
	read notifyNote: ((number) -> ())?,
	read canReadNotes: ((number) -> boolean)?,
}
export type FellowshipView = { read members: { { read userId: number, read displayName: string } } }
export type Service = {
	read recipients: (number) -> { Recipient },
	read projection: (number) -> Projection,
	read send: (number, number, string) -> Response,
	read refresh: (number) -> Response,
	read markRead: (number, string) -> Response,
	read noticed: (number) -> (),
	read forget: (number) -> (),
}
export type Config = {
	read phrases: (unknown) -> { PhraseNoteCore.Phrase }?,
	read live: ({ PhraseNoteCore.Note }, number) -> { PhraseNoteCore.Note },
	read presetLabel: string,
	read sendIntervalSec: number,
}
export type API = {
	read create: (
		Dependencies,
		(number) -> FellowshipView | false,
		(number) -> { Candidate },
		(number) -> string?
	) -> Service,
}
function configure(config: Config): API
```

## `roblox.social-panel`

[Source](../src/roblox/social-panel.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.social-panel.BankTransfer` = `core.bank.vault.Request`

```luau
export type CreedDraft = { read pursuits: { string }?, read pace: string?, read welcome: string? }
export type Creed = { pursuits: { string }, pace: string, welcome: string }
export type ItemFilters = {
	bookId: string?,
	slot: string?,
	rarity: string?,
	family: string?,
	minLevel: number?,
	maxLevel: number?,
	ceilingUnitPrice: number?,
	classId: string?,
	page: number?,
}
export type MarketItems = {
	read filters: ItemFilters,
	read rows: { read [number]: Market.ItemRow<string> },
	read total: number,
	read pageSize: number,
	read own: { read [number]: Market.ItemRow<string> },
	read inventory: { read [number]: Market.ListableItem<string> },
}
export type Projection = {
	read purse: number?,
	read candidates: { Party.CandidateView }?,
	read incoming: (Party.PendingPartyInvite | false)?,
	read party: Party.PartyView | false | nil,
	read joinedRallyObjectiveId: (string | false)?,
	read rallies: { Rally.Row }?,
	read warband: Warband.Projection?,
	read refusalId: (string | false)?,
	read fellowship: (Fellowship.FellowshipView | false)?,
	read pendingFellowshipInvite: (Fellowship.PendingFellowshipInviteView | false)?,
	read formation: (Formation.FormationView | false)?,
	read notes: (Notes.Projection | false)?,
	read noteRecipients: { Notes.Recipient }?,
	read market: Market.Projection?,
	read marketItems: MarketItems?,
	read guildBank: (GuildBank.Projection | false)?,
	read personalBank: BankHub.View?,
	read directTrade: TradeHub.View?,
	read mail: MailHub.HubView?,
	read whispers: { Whispers.View }?,
}
export type TradeOffer = { coin: number, items: { { itemId: string, count: number } } }
export type TradeCommand = {
	kind: string,
	tradeId: string?,
	revision: number?,
	targetUserId: number?,
	offer: TradeOffer?,
}
export type MailCommand =
	{ kind: "refresh" }
	| { kind: "lookup", characterName: string }
	| { kind: "claim" | "return" | "retry", id: string }
	| {
		kind: "send",
		requestId: string,
		recipientId: number,
		recipientCharacterId: string,
		attachments: { coin: number, items: { { itemId: string, count: number } } },
	}
export type MailIntent = { kind: "attachment_mail", command: MailCommand }
export type TradeIntent = { kind: "direct_trade", command: TradeCommand }
export type CreedIntent = { kind: "fellowship_creed", pursuits: { string }, pace: string, welcome: string }
export type MaterialIntent = {
	kind: "market_npc_sell" | "market_npc_buy" | "guild_bank_deposit" | "guild_bank_withdraw",
	materialId: string,
	count: number,
}
export type Intent =
	{
		kind: "refresh"
			| "market_refresh"
			| "party_accept"
			| "party_decline"
			| "party_leave"
			| "party_disband"
			| "party_accept_leader_transfer"
			| "rally_leave"
			| "fellowship_accept"
			| "fellowship_decline"
			| "fellowship_leave"
			| "fellowship_claim"
			| "formation_consent"
			| "formation_decline"
			| "formation_withdraw"
			| "formation_complete",
	}
	| {
		kind: "party_invite"
			| "party_remove"
			| "party_transfer_leader"
			| "fellowship_invite"
			| "fellowship_remove"
			| "fellowship_promote"
			| "fellowship_demote"
			| "fellowship_transfer"
			| "formation_invite"
			| "whisper_open",
		targetUserId: number,
	}
	| { kind: "fellowship_create" | "formation_start", nameId: string }
	| { kind: "rally_join", objectiveId: string }
	| {
		kind: "warband_command",
		command: string,
		targetUserId: number,
		expectedRevision: number,
		objectiveId: string,
	}
	| CreedIntent
	| { kind: "note_send", targetUserId: number, phraseId: string }
	| { kind: "note_read", noteId: string }
	| { kind: "personal_bank_transfer", transfer: BankTransfer }
	| TradeIntent
	| MailIntent
	| { kind: "market_list", materialId: string, count: number, unitPrice: number }
	| { kind: "market_buy", materialId: string, quantity: number, ceilingUnitPrice: number }
	| { kind: "market_cancel", materialId: string, listingId: string }
	| { kind: "market_item_list", itemId: string, count: number, unitPrice: number }
	| { kind: "market_item_buy", itemId: string, quantity: number, ceilingUnitPrice: number }
	| { kind: "market_item_search", filters: ItemFilters }
	| { kind: "market_search", materialId: string, ceilingUnitPrice: number }
	| MaterialIntent
export type Review = { pane: string, title: string, lines: { string }, confirm: string, commit: () -> () }
export type Slot = {
	key: string,
	itemId: string,
	label: string,
	count: number,
	selected: boolean?,
	activated: (() -> ())?,
}
export type TradeSide = {
	key: string,
	label: string,
	coin: number,
	locked: boolean,
	confirmed: boolean,
	slots: { Slot },
}
export type RowAction = { key: string, text: string, selected: boolean, activated: () -> () }
export type RowKind =
	"label"
	| "button"
	| "presetLabel"
	| "presetButton"
	| "input"
	| "navigation"
	| "slots"
	| "letter"
	| "exchange"
	| "progress"
export type Row = {
	key: string,
	kind: RowKind,
	section: string?,
	text: string,
	progress: number?,
	slots: { Slot }?,
	sides: { TradeSide }?,
	itemId: string?,
	detail: string?,
	aside: string?,
	actions: { RowAction }?,
	activated: (() -> ())?,
	changed: ((string) -> ())?,
	placeholder: string?,
	focused: ((boolean) -> ())?,
}
export type MailDraft = { userText: string?, characterId: string?, itemId: string?, count: number, coin: number }
export type State = {
	pane: string,
	chatScope: string,
	mailDraft: MailDraft,
	mailOpen: boolean,
	marketDrafts: { [string]: { count: number, price: number } },
	noteRecipientId: number | false,
	bankCategory: string,
	bankOpen: boolean,
	selectedMail: string,
	selectedBank: string,
	selectedTrade: string,
	review: Review?,
}
export type Host = {
	send: (Intent) -> (),
	review: (Review?) -> (),
	selectMail: (string) -> (),
	selectBank: (string) -> (),
	selectTrade: (string) -> (),
	selectNoteRecipient: (number) -> (),
	bankCategory: (string) -> (),
	toggleBank: () -> (),
	toggleMail: () -> (),
	mailDraft: (string, string | number | false | nil) -> (),
	mailFocus: (boolean) -> (),
	marketDraft: (string, number, number) -> (),
	chatScope: (string) -> (),
	selectAlly: ((number) -> ())?,
	muted: (number) -> boolean,
	toggleMute: (number, string) -> (),
	block: (number) -> (),
}
export type Builder = {
	section: (string) -> (),
	append: (Row) -> (),
	label: (string, string) -> (),
	button: (string, string, () -> ()) -> (),
	ask: (string, string, string, { string }, string, () -> ()) -> (),
	say: (string, string, ...string | number) -> string,
}
export type Content = {
	text: { [string]: string },
	coin: (number) -> string,
	purse: (number) -> string,
	guildNames: { string },
	creed: { pursuits: { string }, paces: { string }, welcomes: { string }, default: Creed },
	itemFilters: { [string]: { string | number } },
	extend: ((Builder) -> ())?,
}
export type Input = { projection: Projection, state: State, host: Host, content: Content }
function Panel.amount(text: string, current: number, minimum: number, maximum: number): number
function Panel.creedNext(content: Content, value: CreedDraft | false | nil, field: string): Creed
function Panel.creedText(content: Content, value: CreedDraft | false | nil): string
function Panel.founded(epochSec: number?): string?
function Panel.guildInviteable(projection: Projection): { Candidate }?
function Panel.inviteable(projection: Projection): { Candidate }?
function Panel.itemDraft(
	row: { read count: number, read suggestedPrice: number },
	draft: { read count: number?, read price: number? }?
): { count: number, price: number }
	count = math.clamp(count, 1, row.count)
	price = math.clamp(price, 1, 1000000)
function Panel.itemFilterLabel(content: Content, filters: ItemFilters, field: string): string
function Panel.itemFilterNext(content: Content, filters: ItemFilters?, field: string): ItemFilters
function Panel.itemFilterPage(filters: ItemFilters?, delta: number, total: number, pageSize: number): ItemFilters?
function Panel.marketDraft(
	material: MaterialDraft,
	draft: { read count: number?, read price: number? }?,
	market: { read maxQuantity: number?, read maxUnitPrice: number? }
): { count: number, price: number, canList: boolean }
	count = math.clamp(count, 1, math.max(countCap, 1))
	price = math.clamp(price, 1, market.maxUnitPrice or 1)
	canList = countCap >= 1
function Panel.marketOffer(listings: { read [number]: Listing }, quantity: number): Offer?
	quantity = quantity
	ceilingUnitPrice = ceiling
	maxCoin = quantity * ceiling
function Panel.marketSearchNext(
	search: Search,
	materialIds: { string },
	maxUnitPrice: number,
	field: "material" | "ceiling"
): Search
	materialId = search.materialId
	ceilingUnitPrice = cycle(steps, search.ceilingUnitPrice)
function Panel.marketSearchOffer(
	row: { read own: boolean, read count: number, read unitPrice: number },
	quantity: number,
	coin: number
): Offer?
	quantity = quantity
	ceilingUnitPrice = row.unitPrice
	maxCoin = quantity * row.unitPrice
function Panel.noteComposer(projection: Projection, recipientUserId: number | false)
	recipients = recipients
	selected = selected
	phrases = phrases
function Panel.rows(input: Input): { Row }
function say(text: { [string]: string }, key: string, default: string, ...: string | number): string
function Panel.summary(what: string, whom: string?, price: string?, fee: string?): { string }
```

## `roblox.social-party`

[Source](../src/roblox/social-party.luau)

```luau
export type Handle = {
	read open: (unknown) -> PartyOutcome,
	read invite: (unknown) -> PartyOutcome,
	read accept: (unknown) -> PartyOutcome,
	read decline: (unknown) -> PartyOutcome,
	read leave: (unknown) -> PartyOutcome,
	read kick: (unknown) -> PartyOutcome,
	read transferLeader: (unknown) -> PartyOutcome,
	read acceptLeaderTransfer: (unknown) -> PartyOutcome,
	read disband: (unknown) -> PartyOutcome,
	read setLootMode: (unknown) -> PartyOutcome,
	read markAbsent: (unknown) -> PartyOutcome,
	read markPresent: (unknown) -> PartyOutcome,
	read sweep: (unknown) -> PartyOutcome,
	read read: (unknown) -> PartyOutcome,
}
export type Admission = { read ok: true, read partyId: string, read members: { number }, read reason: nil }
export type AdmissionOutcome = Admission | { read ok: false, read reason: string, read partyId: nil, read members: nil }
export type MembershipOutcome = { read ok: boolean, read partyId: unknown }
export type AdmissionParty = { read read: (unknown) -> PartyOutcome }
export type RallyJoinResult = { ok: false, reason: string } | { ok: true, objectiveId: string, replayed: boolean }
export type Dependencies = {
	read projectPartyMembership: (string, string?) -> string?,
	read projectPartySnapshot: ((PartyTypes.State) -> string?)?,
	read partyMembership: (string) -> unknown,
	read candidateRows: (number) -> unknown,
	read realmFor: (number) -> string?,
	read characterFor: (number) -> string?,
	read displayNameFor: (number) -> string?,
	read clock: () -> number,
	read projectRallyJoin: (number, string?) -> (),
	read objectiveRows: () -> unknown,
	read inviteAllowed: ((number, number) -> boolean)?,
}
export type PartyResponse = {
	read ok: boolean,
	read reason: string?,
	read party: PartyTypes.State?,
	read replayed: boolean?,
	read found: boolean?,
	read dissolved: boolean?,
	read strandedUserIds: { number }?,
}
export type CandidateView = { read userId: number, read displayName: string, read source: "nearby" | "recent" }
export type PartyMemberView = {
	read userId: number,
	read displayName: string,
	read leader: boolean,
	read present: boolean,
	read canRemove: boolean,
	read canPromote: boolean,
}
export type PendingPartyInvite = { read partyId: string, read inviterUserId: number?, read inviterName: string }
export type PartyLeaderTransferView = {
	read recipientUserId: number?,
	read fromUserId: number?,
	read expiresAtSec: number,
	read canAccept: boolean,
}
export type PartyView = {
	read partyId: string,
	read viewerUserId: number,
	read leaderUserId: number?,
	read members: { PartyMemberView },
	read leaderTransfer: PartyLeaderTransferView | false,
}
export type PartyProjection = {
	read candidates: { CandidateView },
	read incoming: PendingPartyInvite | false,
	read party: PartyView | false,
	read joinedRallyObjectiveId: string | false,
}
export type ProjectionRefusal = { accountId: string, reason: string }
export type Config = {
	read lootMode: PartyTypes.LootMode,
	read rally: (unknown, string, string, number) -> { Rally.Row }?,
	read inviteTtlSec: number,
	read leaderTransferTtlSec: number,
	read maxProjectionRefusals: number,
	read maxDisplayName: number,
	read maxCandidates: number,
	read partyId: (number, number, number) -> string,
	read memberFallback: (string) -> string,
	read inviterFallback: string,
	read reportProjectionRefusal: (string, string) -> (),
}
export type Service = {
	read projectionRefusals: () -> { ProjectionRefusal },
	read party: Handle,
	read partyInvite: (number, number) -> PartyResponse,
	read partyAccept: (number) -> PartyResponse,
	read partyDecline: (number) -> PartyResponse,
	read partyLeave: (number) -> PartyResponse,
	read partyRemove: (number, number) -> PartyResponse,
	read partyTransferLeader: (number, number) -> PartyResponse,
	read partyAcceptLeaderTransfer: (number) -> PartyResponse,
	read partyDisband: (number) -> PartyResponse,
	read partyDisconnect: (number) -> PartyResponse,
	read partyReconnect: (number) -> PartyResponse,
	read partySweep: (string) -> PartyResponse,
	read partyProjection: (number) -> PartyProjection,
	read candidateProjection: (number) -> { CandidateView },
	read candidateNamed: (number, number) -> boolean,
	read partyAudience: (number) -> { number },
	read pendingInviteCount: () -> number,
	read rallyBoard: (string, string) -> { Rally.Row }?,
	read joinRally: (number, string, string) -> RallyJoinResult,
	read leaveRally: (number) -> { ok: boolean, replayed: boolean },
}
export type Host = {
	read create: (Dependencies, Handle) -> Service,
	read projectionRefusals: () -> { ProjectionRefusal },
}
function admission(
	readMembership: ((string) -> MembershipOutcome)?,
	party: AdmissionParty,
	soloId: (number) -> string
): (number) -> AdmissionOutcome
function configure(config: Config): Host
```

## `roblox.social-records`

[Source](../src/roblox/social-records.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.social-records.Outcome` = `kernel.result.Result<unknown>`
- `roblox.social-records.Store` = `kernel.store.Port`

```luau
export type FellowshipPort = {
	create: (unknown, unknown) -> Fellowship.Result,
	createFromFormation: (unknown, unknown) -> Fellowship.Result,
	projectState: (unknown) -> Fellowship.State?,
	transition: (unknown, unknown, unknown) -> Fellowship.Result,
}
export type FormationPort = {
	start: (unknown, unknown) -> Formation.Result,
	projectState: (unknown) -> Formation.State?,
	transition: (unknown, unknown, unknown) -> Formation.Result,
}
export type WarbandPort = {
	project: (unknown) -> Warband.State?,
	found: (string, string, Warband.Party, number, number) -> Warband.Result,
	transition: (Warband.State, Warband.Event, Warband.Parties, number) -> Warband.Result,
}
export type Dependencies = {
	store: Store,
	keyFor: (string) -> string,
	memberKeyFor: (number) -> string,
	formationKeyFor: ((string) -> string)?,
	warbandKeyFor: ((string, string) -> string)?,
	clock: () -> number,
	fellowship: FellowshipPort,
	formation: FormationPort,
	warband: WarbandPort,
}
export type Refusal = { ok: false, state: nil, replayed: boolean, reason: string }
export type RecordResult<T> = { ok: true, state: T, replayed: boolean, reason: nil } | Refusal
export type Result = RecordResult<Fellowship.State>
export type FormationResult = RecordResult<Formation.State>
export type Status = { ok: boolean, reason: string? }
export type ProposerResult = Status & { formationId: string? }
export type Membership = { read fellowshipId: string, read pending: boolean, read revision: number }
export type MembershipResult = { ok: boolean, membership: Membership?, reason: string? }
export type WarbandMembership = { warbandId: string, revision: number, pending: boolean }
export type WarbandMembershipResult = { ok: boolean, membership: WarbandMembership?, reason: string? }
export type LedgerOutcome<State, Receipt> = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}
export type Settled<State, Receipt> = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	ambiguous: boolean,
	fence: string?,
}
export type LedgerCore<Subject, State, Receipt> = {
	empty: (Subject) -> State?,
	project: (unknown) -> State?,
	apply: (State, unknown, number) -> LedgerOutcome<State, Receipt>,
	invalid: string,
}
export type LedgerDependencies<Subject, State, Receipt> = {
	store: Store,
	keyFor: (Subject) -> string,
	clock: () -> number,
	core: LedgerCore<Subject, State, Receipt>,
}
export type Ledger<Subject, State, Receipt> = {
	read read: (Subject) -> Settled<State, Receipt>,
	read apply: (Subject, unknown) -> Settled<State, Receipt>,
}
export type InboxCore = {
	emptyState: (unknown) -> Notes.State?,
	projectState: (unknown) -> Notes.State?,
	deliver: (unknown, unknown, unknown) -> Notes.Result,
	markRead: (unknown, unknown) -> Notes.Result,
}
export type InboxDependencies = {
	store: Store,
	keyFor: (number) -> string,
	clock: () -> number,
	guid: () -> string,
	core: InboxCore,
	invalid: string,
}
export type InboxResult = { ok: boolean, notes: { Notes.Note }?, reason: string? }
export type Inbox = {
	read inbox: (number) -> InboxResult,
	read deliver: (number, string, number, string) -> InboxResult,
	read markRead: (number, string) -> InboxResult,
}
export type KeyedOutcome<Item> = { ok: boolean, value: Item?, reason: string? }
export type KeyedDependencies<Item> = {
	store: Store,
	keyFor: (string) -> string,
	project: (unknown) -> Item?,
	wire: (Item) -> unknown?,
	idOf: (Item) -> string,
	prefix: string,
	invalid: string,
}
export type Keyed<Item> = {
	read getOutcome: (string) -> KeyedOutcome<Item>,
	read updateOutcome: (string, (Item?) -> Item?) -> KeyedOutcome<Item>,
}
export type IndexDependencies<Entry> = {
	store: Store,
	keyFor: (number) -> string,
	read: (unknown) -> Entry?,
	idOf: (Entry) -> string,
	owns: (Entry, number) -> boolean,
	same: (Entry, Entry) -> boolean,
	limit: number,
}
export type IndexListing<Entry> = { ok: boolean, entries: { [string]: Entry }?, reason: string? }
export type Index<Entry> = {
	read add: (number, Entry) -> (boolean, string?),
	read remove: (number, Entry) -> boolean,
	read list: (number) -> IndexListing<Entry>,
}
export type Service = {
	read readWarband: (string) -> Warband.Result,
	read foundWarband: (string, string, Warband.Party, number) -> Warband.Result,
	read applyWarband: (string, Warband.Event, Warband.Parties) -> Warband.Result,
	read readWarbandMembership: (string) -> WarbandMembershipResult,
	read claimWarbandMembership: (string, string) -> WarbandMembershipResult,
	read confirmWarbandMembership: (string, WarbandMembership) -> WarbandMembershipResult,
	read releaseWarbandMembership: (string, WarbandMembership) -> WarbandMembershipResult,
	read read: (string) -> Result,
	read found: (Fellowship.FoundRequest) -> Result,
	read apply: (string, unknown) -> Result,
	read readFormation: (string) -> FormationResult,
	read startFormation: (Formation.StartRequest) -> FormationResult,
	read applyFormation: (string, unknown) -> FormationResult,
	read foundFromFormation: (Formation.State) -> Result,
	read readProposerFormation: (number) -> ProposerResult,
	read setProposerFormation: (number, string) -> Status,
	read clearProposerFormation: (number, string) -> Status,
	read readMembership: (number) -> MembershipResult,
	read claimMembership: (number, string) -> MembershipResult,
	read confirmMembership: (number, string) -> MembershipResult,
	read releaseMembership: (number, Membership) -> MembershipResult,
}
function SocialRecords.create(dependencies: Dependencies): (Service?, string?)
function SocialRecords.inbox(dependencies: InboxDependencies): (Inbox?, string?)
	inbox = function inbox(userId: number): InboxResult
	deliver = function deliver(fromUserId: number, fromName: string, toUserId: number, phraseId: string): InboxResult
	markRead = function markRead(userId: number, noteId: string): InboxResult
function SocialRecords.index<Entry>(dependencies: IndexDependencies<Entry>): (Index<Entry>?, string?)
	add = function(userId: number, entry: Entry): (boolean, string?)
	remove = function(userId: number, entry: Entry): boolean
	list = function list(userId: number): IndexListing<Entry>
function SocialRecords.keyed<Item>(dependencies: KeyedDependencies<Item>): (Keyed<Item>?, string?)
	getOutcome = function getOutcome(id: string): KeyedOutcome<Item>
	updateOutcome = function updateOutcome(id: string, transform: (Item?) -> Item?): KeyedOutcome<Item>
function SocialRecords.ledger<Subject, State, Receipt>(
	dependencies: LedgerDependencies<Subject, State, Receipt>
): (Ledger<Subject, State, Receipt>?, string?)
	read = function read(subject: Subject): Settled<State, Receipt>
	apply = function apply(subject: Subject, command: unknown): Settled<State, Receipt>
```

## `roblox.social-warband`

[Source](../src/roblox/social-warband.luau)

```luau
export type PartyResult = { read ok: boolean, read found: boolean?, read party: Party?, read reason: string? }
export type Dependencies = {
	records: Records?,
	membership: (string) -> unknown,
	readParty: (string) -> PartyResult,
	clock: () -> number,
	nameFor: (number) -> string?,
	objectiveAllowed: (number, string, string) -> boolean,
	inviteAllowed: (number, number) -> boolean,
}
export type Summary = {
	partyId: string,
	leaderUserId: number,
	leaderName: string,
	connected: boolean,
	members: number,
	commander: boolean,
	assistant: boolean,
}
export type Projection = {
	rallyHosts: { { leaderUserId: number, leaderName: string, objectiveId: string } },
	requests: { { leaderUserId: number, leaderName: string, objectiveId: string } },
	available: boolean,
	revision: number,
	warbandId: string?,
	units: { Summary },
	isLeader: boolean,
	isCommander: boolean,
	canCommand: boolean,
	canAccept: boolean,
	canAcceptTransfer: boolean,
	order: Core.Order?,
	rallyObjectiveId: string?,
	targetObjectiveId: string?,
	rallyByActorId: string?,
	targetByActorId: string?,
	refusal: string?,
}
export type Result = { ok: boolean, reason: string?, audience: { number } }
export type Handle = {
	read act: (number, string, number, number, string, string) -> Result,
	read project: (number, boolean?) -> Projection,
	read refresh: () -> { number },
}
export type Config = {
	read unitOf: (State, string) -> Core.Unit?,
	read command: (State, string) -> boolean,
	read maxParties: number,
	read requestTtlSec: number,
	read rallyZone: string,
	read warbandId: (string, number, number) -> string,
	read memberFallback: (number) -> string,
}
export type API = { read create: (Dependencies) -> Handle }
function configure(config: Config): API
	create = function WarbandSocial.create(deps: Dependencies): Handle
```

## `roblox.social-whispers`

[Source](../src/roblox/social-whispers.luau)

```luau
export type Response = { ok: boolean, reason: string?, channelName: string? }
export type View = { read userId: number, read displayName: string, read channelName: string }
export type Dependencies = {
	read openWhisper: ((number, number) -> (string?, string?))?,
	read closeWhisper: ((string) -> ())?,
	read realmFor: (number) -> string?,
}
export type Service = {
	read open: (number, number) -> Response,
	read projection: (number) -> { View },
	read close: (number) -> { number },
}
export type Config = {
	read pairName: (number, number) -> string,
	read memberFallback: (number) -> string,
}
export type API = { read create: (Dependencies, (number) -> string?) -> Service }
function configure(config: Config): API
	create = function create(deps: Dependencies, memberNameFor: (number) -> string?): Service
```

## `roblox.target-selection`

[Source](../src/roblox/target-selection.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.target-selection.Cycle` = `core.combat.targeting.Cycle`
- `roblox.target-selection.Pick` = `core.combat.targeting.Pick`

```luau
export type Candidate<P> = { npcId: string, screenPos: P }
export type Release = typeof(Selection.release(1, 1))
function Selection.create<P>(coordinates: (P) -> (number, number))
	pickNearestToTap = function Projected.pickNearestToTap(tap: P, candidates: { Candidate<P> }, radius: number): string?
	tapSelection = function Projected.tapSelection(resolved: string?, tap: P, candidates: { Candidate<P> }, radius: number): string?
nextInCycle = Targeting.nextInCycle
function Selection.pickNext(candidates: { string }, current: string?): string?
function Selection.release(range: number, seconds: number)
	observe = function(distance: number?, now: number): boolean
	reset = function()
```

## `roblox.thumbstick`

[Source](../src/roblox/thumbstick.luau)

```luau
export type Vec2 = { x: number, y: number }
export type Stick = {
	anchor: Vec2,
	knob: Vec2,
	vector: Vec2,
}
function Module.create(options: { radiusPx: number, deadZone: number, zoneWidth: number, zoneHeight: number })
	DEAD_ZONE = options.deadZone
	RADIUS_PX = options.radiusPx
	ZONE_WIDTH_SCALE = options.zoneWidth
	ZONE_HEIGHT_SCALE = options.zoneHeight
	anchorAt = function anchorAt(point: Vec2): Stick
	drag = function drag(stick: Stick, point: Vec2, radiusPx: number?, deadZone: number?): Stick
	release = function release(): Vec2
	vectorFor = function vectorFor(offset: Vec2, radiusPx: number, deadZone: number): Vec2
	knobFor = function knobFor(offset: Vec2, radiusPx: number): Vec2
```

## `roblox.trade`

[Source](../src/roblox/trade.luau)

Types declared in another module, as `alias` = `declaration`:

- `roblox.trade.Context` = `roblox.profile-transfer.Identity`

```luau
export type Subject = { read UserId: number }
export type Location = { read x: number, read y: number, read z: number }
export type Account = {
	coin: number,
	inventory: { [string]: number },
	pending: { [string]: ReceiptTypes.Pointer }?,
}
export type State = Exchange.State & { sessions: { [number]: Context }?, characters: { [number]: string }? }
export type ReceiptOutcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Dependencies<P, Surface> = {
	read profiles: Surface,
	read receipts: {
		read getOutcome: (string) -> ReceiptOutcome,
		read updateOutcome: (string, (ReceiptTypes.Projected?) -> ReceiptTypes.Projected?) -> ReceiptOutcome,
	},
	read contextFor: (number) -> Context?,
	read playerFor: (number) -> Subject?,
	read positionFor: (number) -> Location?,
	read allowed: (number) -> boolean,
	read tradeable: (number, P, string, number) -> boolean,
	read newId: () -> string,
	read clock: () -> number,
	read identity: ((Subject) -> unknown)?,
	read schedule: ((number, () -> ()) -> ())?,
}
export type Result = {
	ok: boolean,
	reason: string?,
	pending: boolean?,
	tradeId: string?,
	state: State?,
	outcomes: { [string]: Result }?,
}
export type Service = {
	read intent: (Subject, unknown) -> Result,
	read recover: (string, number?) -> Result,
	read admit: (number) -> Result,
	read playerRemoving: (Subject) -> Result,
	read sweepExpired: () -> number,
	read state: (string) -> State?,
	read stateFor: (number) -> State?,
}
export type ExchangeOps = {
	read offer: (unknown) -> Exchange.Offer?,
	read empty: (string, number, number) -> Exchange.State?,
	read step: (Exchange.State, number, unknown) -> (Exchange.State?, string?),
	read settled: (Exchange.State) -> Exchange.State?,
}
export type ReceiptOps = {
	read project: (unknown) -> ReceiptTypes.Projected?,
	read wire: (unknown) -> ReceiptTypes.Wire?,
}
export type Effect<P> = (P) -> (P?, string?)
export type Config<P, Surface> = {
	read exchange: ExchangeOps,
	read receipts: ReceiptOps,
	read account: (P) -> Account,
	read withAccount: (P, Account) -> P,
	read capacity: (P) -> number,
	read entries: ({ [string]: number }) -> number,
	read unboundCount: (P, string) -> number,
	read related: (P, P) -> boolean,
	read recorded: (P, string) -> boolean,
	read profileFor: (Surface, (number) -> Context?, number) -> (P?, Context?),
	read commit: (Surface, Context, string, Effect<P>) -> Transfer.Result,
	read receiptKey: (string) -> string,
	read transactionId: (string, string, number) -> string,
	read maxCoin: number,
	read maxUserId: number,
	read maxStack: number,
	read maxDistance: number,
	read idLimit: number,
	read maxRecoverySlots: number,
	read maxCompleted: number,
	read rateWindowSec: number,
	read rateLimit: number,
	read tradeTtlSec: number,
	read intentRemote: string?,
}
export type Host<P, Surface> = {
	read create: (Dependencies<P, Surface>) -> (Service?, string?),
	read mount: (MountDependencies<P, Surface>) -> (Mounted?, string?),
	read hub: (HubDependencies<P, Surface>) -> Hub,
	read MAX_DISTANCE: number,
	read RATE_LIMIT: number,
	read TRADE_TTL_SEC: number,
}
export type Bus = {
	read serve: (string, (Subject, unknown) -> ()) -> () -> (),
}
export type MountDependencies<P, Surface> = Dependencies<P, Surface> & {
	read bus: Bus,
	read result: (Subject, Result) -> (),
	read onProfileAdmitted: ((number) -> Result) -> () -> (),
	read onPlayerRemoving: ((Subject) -> Result) -> () -> (),
	read paused: (() -> boolean)?,
}
export type Mounted = { read service: Service, read dispose: () -> () }
export type HubItem = { itemId: string, label: string, count: number }
export type HubOffer = { coin: number, items: { HubItem } }
export type HubReply = { ok: boolean, pending: boolean?, reason: string?, phase: string? }
export type HubParticipant = { userId: number, displayName: string }
export type HubState = {
	tradeId: string,
	revision: number,
	phase: string,
	expiresAt: number?,
	players: { HubParticipant },
	offers: { [string]: HubOffer },
	locks: { [string]: boolean },
	confirms: { [string]: boolean },
}
export type View = {
	viewerUserId: number,
	coin: number,
	items: { HubItem },
	state: HubState | false,
	pendingId: string | false,
	reply: HubReply | false,
}
export type HubDependencies<P, Surface> = Dependencies<P, Surface> & {
	read itemFor: (string) -> { read label: string }?,
	read nameFor: ((number) -> string?)?,
	read absentName: string?,
	read unknownItem: string?,
}
export type Hub = {
	read projection: (number) -> View?,
	read intent: (Subject, unknown) -> Result,
	read forget: (number, Subject) -> (),
}
function configure<P, Surface>(config: Config<P, Surface>): Host<P, Surface>
	create = function TradeService.create(depsValue: Deps): (Service?, string?)
	mount = function TradeService.mount(depsValue: MountDependencies<P, Surface>): (Mounted?, string?)
	hub = function TradeService.hub(deps: HubDependencies<P, Surface>): Hub
```

## `roblox.travel-placement`

[Source](../src/roblox/travel-placement.luau)

```luau
export type PlacementHost<Frame, Floor> = {
	count: number,
	candidate: (number) -> Frame,
	clear: (Frame) -> boolean,
	ground: () -> Floor?,
	floor: (Frame) -> Floor?,
	safe: (Floor, Floor) -> boolean,
	commit: (Frame) -> (),
}
export type EntranceHost<Frame, Point, Floor> = {
	count: number,
	point: (number) -> Point,
	clear: (Point) -> boolean,
	near: (Point) -> Floor?,
	far: (Point) -> Floor?,
	safe: (Floor) -> boolean,
	frame: (Floor) -> Frame,
}
function Travel.entrance<Frame, Point, Floor>(host: EntranceHost<Frame, Point, Floor>): Frame?
function Travel.place<Frame, Floor>(host: PlacementHost<Frame, Floor>): Frame?
```

## `roblox.zone-store-host`

[Source](../src/roblox/zone-store-host.luau)

```luau
export type Envelope<S> = {
	schemaVersion: number,
	zoneId: string,
	subjectId: string,
	revision: number,
	state: S,
	journal: { string },
}
export type Config<S, E> = {
	read state: Codec.Record<S>,
	read empty: (zoneId: string, subjectId: string) -> S,
	read apply: (S, E) -> (S?, string?),
	read migrate: ((unknown) -> unknown)?,
	read idLimit: number,
	read pendingLimit: number,
	read journalLimit: number,
	read flushDelay: number,
	read flushesPerStep: number,
	read maxAttempts: number,
	read backoff: (failures: number) -> number,
}
export type Dropped<E> = {
	read zoneId: string,
	read subjectId: string,
	read eventId: string,
	read event: E,
	read reason: string,
}
export type Deps<E> = {
	read store: Atomic.Port,
	read keyFor: (zoneId: string, subjectId: string) -> string,
	read clock: () -> number,
	read wait: (number) -> (),
	read dropped: (Dropped<E>) -> (),
}
export type Submission = { read status: "accepted" | "replayed" | "refused", read reason: string? }
export type Status = { read pending: number, read failures: number, read reason: string? }
export type Handle<S, E> = {
	read load: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read read: (zoneId: string, subjectId: string) -> S?,
	read submit: (zoneId: string, subjectId: string, eventId: string, event: E) -> Submission,
	read committed: (zoneId: string, subjectId: string, eventId: string) -> boolean,
	read status: (zoneId: string, subjectId: string) -> Status?,
	read flush: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read step: () -> number,
	read unload: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read drain: (deadline: number) -> StoreHost.DrainOutcome,
}
export type Service<S, E> = { read new: (Deps<E>) -> Handle<S, E> }
export type API = { read configure: typeof(configure) }
function configure<S, E>(config: Config<S, E>): Service<S, E>
	new = function new(deps: Deps<E>): Handle<S, E>
```


</details>
