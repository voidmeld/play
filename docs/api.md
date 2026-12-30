# API reference

[Play](../README.md) · [Signatures](api-signatures.md) · [Adoption](adoption.md) · [Genre examples](spine.md)

This page and the area pages it links own usage, return values and failure behavior for every public entry. The
generated [signature appendix](api-signatures.md#signature-appendix) is a separate page. It supplies exact declarations,
including factory return operations. The public-surface check requires an appendix entry for each public export. The area
pages explain how to use those declarations.

## Task table

| Task | Reference |
| --- | --- |
| Assemble a server and client UI | [Genre examples](spine.md) and the [MMORPG demo](examples/mmorpg.md), [presentation subscriptions](#presentation-subscriptions) |
| [Admit](#terms) values and stored records | [Kernel value](api/kernel-records.md#kernel-value), [codec](api/kernel-records.md#kernel-codec) and [result](api/kernel-records.md#kernel-result) |
| Coordinate atomic writes and leases | [Kernel store](api/kernel-storage.md#kernel-store), [lease](api/kernel-storage.md#kernel-lease) and [persistence](api/persistence.md#persistence) |
| Bind clocks, storage and native effects | [Host operations](#host-operations) |
| Check authored content against a declared shape and find every broken reference | [Schema validator](api/kernel-content.md#kernel-schema-validator) |
| Save world progress in batches, once per event id | [Zone store host](api/roblox-storage.md#roblox-zone-store-host) |
| Select and update a target | [Threat](api/actors.md#threat) |
| Decide who a player may target, cycle targets and keep one through a lapse | [Combat targeting](api/combat.md#targeting) |
| Resolve misses, crits, dodges, parries, blocks and weapon skill | [Combat hit resolution](api/combat.md#hit-resolution) |
| Leash, notice, reset and respawn hostile actors | [Actors](api/actors.md#actors) |
| Admit and recover transactions | [Trade](api/economy.md#trade), [mail](api/economy.md#mail) and [market](api/economy.md#market) |
| Decode requests and apply state | [Inventory](api/items.md#inventory), [progression](api/progression.md#progression) and [quest](api/quests.md#quest) |
| Release, revive and recover after a defeat | [Death](api/actors.md#death) |
| Talk to NPCs and route their choices | [Dialogue](api/social.md#dialogue) |
| Find an opponent and take turns in a saved match with retries and deadlines | [Match](api/match.md#match) |
| Choose a character's gait and time an action clip | [Motion](api/world.md#motion) |
| Blend clips, an action and procedural layers into one pose, and reach a limb to a point | [Pose and blend](api/world.md#pose-and-blend) |
| Admit parties to one shared regional server with reservations and reconnects | [Regional admission](api/match.md#regional-admission) |
| Derive stats, health, mitigation and combat chances from level and gear | [Stats](api/abilities.md#stats) |
| Divide rewards among nearby party members | [Party reward sharing](api/social.md#party-reward-sharing) |
| Train professions, gather, fish and craft | [Professions](api/professions.md#professions) and its [adapter](api/roblox-quests-professions.md#roblox-professions) |
| Form parties, fellowships, warbands and guilds | [Social](api/social.md#social) |
| Load, lock, commit and drain saved profiles | [Persistence](api/persistence.md#persistence), [profile sessions](api/roblox-sessions.md#roblox-profile-sessions) and [profile transactions](api/roblox-profile-transactions.md#roblox-profile-transaction) |
| Admit, bound and rate-limit remote requests | [Net](api/persistence.md#net) and [remote admission](api/roblox-remote.md#roblox-remote-admission) |
| Run an instanced party run | [Party run](api/roblox-party.md#roblox-party-run) |
| Bind input, camera and name plates on a client | [Input contexts](api/roblox-input.md#roblox-input-contexts), [camera](api/roblox-camera.md#roblox-camera) and [name plates](api/roblox-interface.md#roblox-nameplates) |
| Draw a map | [Map](api/world.md#map) |

## Area index

| Layer | Areas |
| --- | --- |
| Kernel | [`kernel-event-log`](api/kernel-content.md#kernel-event-log), [`kernel-codec`](api/kernel-records.md#kernel-codec), [`kernel-lease`](api/kernel-storage.md#kernel-lease), [`kernel-result`](api/kernel-records.md#kernel-result), [`kernel-schema-validator`](api/kernel-content.md#kernel-schema-validator), [`kernel-store`](api/kernel-storage.md#kernel-store), [`kernel-value`](api/kernel-records.md#kernel-value) |
| Families | [`actors`](api/actors.md#actors), [`bank`](api/items.md#bank), [`cast`](api/abilities.md#cast), [`character-leases`](api/characters.md#character-leases), [`character`](api/characters.md#character), [`chat`](api/social.md#chat), [`combat`](api/combat.md#combat), [`control`](api/abilities.md#control), [`craft`](api/items.md#craft), [`death`](api/actors.md#death), [`dialogue`](api/social.md#dialogue), [`effects`](api/abilities.md#effects), [`events`](api/quests.md#events), [`identity`](api/identity.md#identity), [`inventory`](api/items.md#inventory), [`loot`](api/items.md#loot), [`mail`](api/economy.md#mail), [`match`](api/match.md#match), [`map`](api/world.md#map), [`motion`](api/world.md#motion), [`market`](api/economy.md#market), [`net`](api/persistence.md#net), [`orders`](api/professions.md#orders), [`persistence`](api/persistence.md#persistence), [`professions`](api/professions.md#professions), [`progression`](api/progression.md#progression), [`quest`](api/quests.md#quest), [`route-admission`](api/identity.md#route-admission), [`social`](api/social.md#social), [`stats`](api/abilities.md#stats), [`threat`](api/actors.md#threat), [`trade`](api/economy.md#trade), [`vendors`](api/economy.md#vendors) |
| Roblox adapters | [`roblox-bank`](api/roblox-banking.md#roblox-bank), [`roblox-camera`](api/roblox-camera.md#roblox-camera), [`roblox-character-admission`](api/roblox-character-entry.md#roblox-character-admission), [`roblox-character-creation`](api/roblox-character-lifecycle.md#roblox-character-creation), [`roblox-character-profile-admission`](api/roblox-character-entry.md#roblox-character-profile-admission), [`roblox-character-deletion`](api/roblox-character-lifecycle.md#roblox-character-deletion), [`roblox-roster-lobby`](api/roblox-lobby.md#roblox-roster-lobby), [`roblox-roster-lobby-assembly`](api/roblox-lobby.md#roblox-roster-lobby-assembly), [`roblox-party-run`](api/roblox-party.md#roblox-party-run), [`roblox-chat`](api/roblox-social-party.md#roblox-chat), [`roblox-consumables`](api/roblox-equipment.md#roblox-consumables), [`roblox-contact-markers`](api/roblox-cues.md#roblox-contact-markers), [`roblox-conversation-camera`](api/roblox-camera.md#roblox-conversation-camera), [`roblox-cue-mixer`](api/roblox-cues.md#roblox-cue-mixer), [`roblox-cue-playback`](api/roblox-cues.md#roblox-cue-playback), [`roblox-data-store`](api/roblox-storage.md#roblox-data-store), [`roblox-equipment-queue`](api/roblox-equipment.md#roblox-equipment-queue), [`roblox-equipment-rig`](api/roblox-equipment.md#roblox-equipment-rig), [`roblox-guild-bank`](api/roblox-banking.md#roblox-guild-bank), [`roblox-hit-pause`](api/roblox-camera.md#roblox-hit-pause), [`roblox-input-bindings`](api/roblox-input.md#roblox-input-bindings), [`roblox-input-contexts`](api/roblox-input.md#roblox-input-contexts), [`roblox-input-profile`](api/roblox-input.md#roblox-input-profile), [`roblox-inventory`](api/roblox-equipment.md#roblox-inventory), [`roblox-leased-record-session`](api/roblox-sessions.md#roblox-leased-record-session), [`roblox-mail`](api/roblox-mail-trade.md#roblox-mail), [`roblox-market-profile-wallet`](api/roblox-market.md#roblox-market-profile-wallet), [`roblox-market-settlement`](api/roblox-market-settlement.md#roblox-market-settlement), [`roblox-market`](api/roblox-market.md#roblox-market), [`roblox-messaging`](api/roblox-remote.md#roblox-messaging), [`roblox-movement-intake`](api/roblox-movement.md#roblox-movement-intake), [`roblox-movement-sender`](api/roblox-movement.md#roblox-movement-sender), [`roblox-nameplates`](api/roblox-interface.md#roblox-nameplates), [`roblox-npc-motion`](api/roblox-cues.md#roblox-npc-motion), [`roblox-party`](api/roblox-party.md#roblox-party), [`roblox-professions`](api/roblox-quests-professions.md#roblox-professions), [`roblox-persistence-store`](api/roblox-storage.md#roblox-persistence-store), [`roblox-profile-sessions`](api/roblox-sessions.md#roblox-profile-sessions), [`roblox-profile-transaction`](api/roblox-profile-transactions.md#roblox-profile-transaction), [`roblox-profile-transfer`](api/roblox-profile-transactions.md#roblox-profile-transfer), [`roblox-quest-durability`](api/roblox-quests-professions.md#roblox-quest-durability), [`roblox-remote-admission`](api/roblox-remote.md#roblox-remote-admission), [`roblox-remote-events`](api/roblox-remote.md#roblox-remote-events), [`roblox-screen-labels`](api/roblox-interface.md#roblox-screen-labels), [`roblox-social-fellowship`](api/roblox-social-groups.md#roblox-social-fellowship), [`roblox-social-formation`](api/roblox-social-formation.md#roblox-social-formation), [`roblox-social-host`](api/roblox-social-groups.md#roblox-social-host), [`roblox-social-notes`](api/roblox-social-messages.md#roblox-social-notes), [`roblox-social-panel`](api/roblox-interface.md#roblox-social-panel), [`roblox-social-party`](api/roblox-social-party.md#roblox-social-party), [`roblox-social-records`](api/roblox-social-party.md#roblox-social-records), [`roblox-social-warband`](api/roblox-social-groups.md#roblox-social-warband), [`roblox-social-whispers`](api/roblox-social-messages.md#roblox-social-whispers), [`roblox-target-selection`](api/roblox-interface.md#roblox-target-selection), [`roblox-thumbstick`](api/roblox-input.md#roblox-thumbstick), [`roblox-trade`](api/roblox-mail-trade.md#roblox-trade), [`roblox-travel-placement`](api/roblox-movement.md#roblox-travel-placement), [`roblox-zone-store-host`](api/roblox-storage.md#roblox-zone-store-host) |

## Shared setup

Each fragment on an area page is a contiguous part of a file under `examples/snippets`, named on the line before it.
`lute run tools/check-snippets.luau` runs every file and compares every fragment with its file. A fragment that needs
engine services is named on the line before it, which says that it is not run. Fragments require Play through the
`@play` alias; [adoption](adoption.md#require-play) gives the form for each context. The
[README example](../README.md#example) is such a fragment, from [threat.luau](../examples/snippets/threat.luau).

Require one family through `src/core/<family>`. Its `API` type exposes its components and prefixed type aliases. Require
one native adapter through `src/roblox/<adapter>` and kernel primitives through `src/kernel/<primitive>`. Use dots for
functions and returned operations unless a signature declares a method receiver. `tools/fixtures` supplies fixtures for
verification only. Its engine ports adapt Verify's virtual scheduler and Instance destruction to the host contracts.
Signals use Verify directly, including ordered dispatch and independent yielding listeners. Time advances by simulated
frames; delayed work observes the current frame clock. `internal` modules are not public contracts. The
[quickstart](quickstart.md) runs a complete fixture.

### Area layout

Each area is a second-level heading on its area page, named after its module: a family name, `kernel-<primitive>` or
`roblox-<adapter>`. Most areas use the bold labels `State shape`, `Operations`, `Required host operations`,
`Runnable example` and `Invariants`. An area's types and configuration are exported from its entry:
`src/core/<family>/init.luau`, `src/roblox/<adapter>.luau` or `src/kernel/<primitive>.luau`. Exact signatures and
returned operations are in the [signature appendix](api-signatures.md#signature-appendix). Run each `Runnable example`
command from the repository root after [tool setup](validation.md#tools). It runs one case of the area's executable
specification: `--file` names the specification and `--name` names the case. A specification supplies complete
configured inputs, fake host operations where needed and expected results. The gate runs it through Verify; a module
load alone is not a test.

### Returns and failures

Each declaration in the appendix states its return types. A factory returns the operations shown below its signature.
Keep the returned object for that configured instance. Do not assume factories have a common interface. Pure transitions
return new state or a result; the caller installs it under its authority boundary. Some transitions reuse unchanged
state. Treat all borrowed inputs as read-only. Every module table is frozen, so assigning into one raises an error. An
optional result or `nil, reason` is a refusal. Inspect all declared return values before installing state. Kernel result
envelopes require `ok` before `value` or `reason`. Other response shapes remain operation-specific. Assertions reject
invalid trusted configuration or impossible arithmetic. Do not catch them and invent a successful result. Decode
untrusted input with the selected request or record [projector](#terms). Host failures retain uncertainty and recovery
receipts. Never infer a committed write from a callback observation.

In the [README example](../README.md#example), `Threat.table.rules(config)` returns
`add(state, actorId, amount, inMelee) -> (State, boolean)` and `taunt(state, actorId) -> State`. The boolean reports
that the previous holder was absent. Invalid ratios, actor IDs, non-finite additions and overflow raise. The
[threat specification](../src/core/threat/table.verify.luau) exercises takeover thresholds, taunts and invalid inputs.
The specification named in each other area exercises that area's refusal and recovery shapes.

### Terms

| Term | Meaning |
| --- | --- |
| admit | To check an untrusted value, request or actor against the declared rules and accept it. Whatever is not admitted is refused and changes nothing. |
| fence | A check that work still belongs to its current owner: a token or a generation. Work whose fence is stale is refused. |
| readback | The value a store returns after a write. Only a readback equal to the intended value proves that the write was committed. |
| projection | A typed, detached value derived from another: a decoded record, a public view of private state, a row derived from a record or the state rebuilt from an event log. A projector builds one. |
| custody | Responsibility for something of value. Its holder keeps an item, a lock or a membership until it is delivered, released or recovered. |

## Host operations

Read the selected `Config`, `Deps`, `Host` or operation-specific type in the appendix before binding an area. There is
no universal native host interface. Supply only its requested capabilities.

- Keep policy callbacks deterministic and stable for one configured instance.
- Supply monotonic time for elapsed deadlines inside one server, and [shared time](#shared-time) for every time that is
  stored or compared across servers.
- Install related state and profile effects atomically. Atomic-store transforms can retry and must have no external
  effects.
- Return actual committed [readbacks](#terms). Retain receipts after missing replies or uncertain writes.
- [Fence](#terms) yielding work against session, body and operation generations.
- Disconnect listeners, cancel work and dispose owned native resources when their lifetime ends.

Core rules discover no services. Adapters use injected operations. The consumer owns authentication, namespaces,
content, policy and deployment. Headless fixtures prove their configured hosts; they prove no native rendering, live
durability or consumer acceptance.

### Shared time

A value that is stored and later compared by another server, or by this server after a restart, needs wall time
comparable across servers and restarts. That covers lease and lock expiries, deadlines and receipt times. Use whole UTC
seconds such as `os.time()`. A per-process clock such as `os.clock()` measures elapsed time inside one server only.
Passing it where shared time is needed lets one server take a lock another still holds, or hold a dead lock for hours.
Every section that stores a time links here.

## Presentation subscriptions

Play events and networking use plain typed callbacks and caller-owned unsubscribe functions. Core, kernel, Roblox and
world runtime surfaces import no UI library. A consumer decodes network responses before notifying a UI, projects only
admitted state and disposes subscriptions with their owning screen. A notice or refusal grants no state.

The [example client](../examples/world/roblox-client.luau) implements `subscribe(listener)`, replays its latest decoded
response and returns an idempotent unsubscribe function. Client disposal disconnects transport and clears presentation
listeners. The [example UI](../examples/world/ui.luau) subscribes into Compose cells and renders Facet controls. Those
dependencies are example-only; another UI can subscribe to the same typed callback. The
[MMORPG example](examples/mmorpg.md#subscribe-from-any-ui) shows the bridge and the one-command server/three-client
simulation.

## Optional consumer lint

Register the installed `src/checks/lint-rules/play_boundaries.luau` in Lute's `rulepaths` for code outside host
adapters. The rule identifies direct channel operations, service lookups and input signals by syntax. Consumers can
budget findings by file and `category` (`remote`, `input`, `store`, `cross-server`). Computed names and runtime
authority remain the host's responsibility.

Use `remote-events.transport` and `remote-admission.new` for server channels. Client channel calls belong in the
client's host adapter, which the rule reports with that advice. Use `input-contexts.mount` and
`input-bindings.forContext` for gameplay input, and `persistence/store.new` for budgeted stores. The host supplies
native cross-server operations. It can validate a resolved service with `IsA` for `MemoryStoreService` or
`MessagingService` without reporting a lookup. Use kernel leases and confirmed readbacks for durable coordination.
