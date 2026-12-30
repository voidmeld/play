# Changelog

Play follows [semantic versioning](https://semver.org). While the version is `0.x`, a minor
release may change a public contract.

## 0.47.0

- No public module path, signature, result or saved schema changes. The repository has about 28,900 fewer lines.
- `core` record readers, the character creation and deletion steps, and the `roblox` account, economy, social, hub and lease hosts share `internal` helpers instead of repeating them. `core/internal/chronicle-read`, `fellowship-read` and `season-read` are gone; their types are now declared in `social.chronicle`, `social.fellowship` and `progression.season`.
- `docs/api.md` is now an index. Each area moved, under the same heading, to a page in [`docs/api`](docs/api.md#area-index). Update links such as `docs/api.md#threat` to the page that the area index links.
- Operations on a state that Play itself returned no longer decode the whole state again in the market book, wallet and locker, cargo, quest runs, seasons, reputation, accounts, routing, fellowships, memberships, chronicles, guild banks, allies and notes. A state read from storage is still decoded in full once. Do not change a configuration table after passing it to a factory; several factories now read it only once.
- `kernel.codec.equalData` and `kernel.store.transactor` compare records without copying both sides. The movement intake step allocates nothing for a moving player, and `social-panel` builds only the pane it shows.
- `docs/api.md` and `docs/api-signatures.md` are shorter. Long declarations are now on one line, and a factory lists its operations once when its result type comes from an imported module.
- `tools/fixtures`, which are for verification only: `cast`, `diminishing`, `effects` and `vendor` are gone.
- Updated development dependencies to Verify `v0.32.1` and Compose `v0.14.1`. Facet stays at `v0.26.1`.

## 0.46.2

- No public module path, signature, result or saved schema changes.
- The repository gate checks file and tree sizes, dumped table literals and dated entries against `tools/bloat.policy`.
- Updated development dependencies to Verify `v0.27.1`, Compose `v0.12.3` and Facet `v0.26.1`.

## 0.46.1

- No public module path, signature, result or saved schema changes.
- `docs/api-signatures.md`: each module is now one block of declarations instead of a heading and a fence for each export. Module anchors such as `#kernelstore` are unchanged; anchors of single exports, such as `#coreactorsaggropoint`, are gone. A factory whose result type is declared in the same module no longer lists its operations a second time.
- `identity.creation` and `identity.deletion` share their fence, readback and takeover checks. `social.membership` opens and rebuilds a party in one place. Record readers in `core` check their fields in one step, and `roblox.trade`, `roblox.mail` and `roblox.bank` share one request limiter.

## 0.46.0

- `roblox.zone-store-host` (new): saves one record for each zone and subject. Events apply in memory at once and are written in batches after `flushDelay`. A journal of event ids inside the record makes a repeated event count once, also after a lost reply or on another server. A write that meets a newer record applies the pending events to it and tries again; `dropped` reports an event that no longer fits.
- `kernel.schema-validator` (new): declares the shape of authored content and reports every problem with its path. `validateCatalogs` also checks ids and references between catalogs.
- `combat.targeting` (new): one set of rules for who may be targeted, with ranking, target cycling, tap selection and a grace time before a selection is dropped.
- `match.regional_admission` (new): places on one shared server for a region, with whole-party reservations, single claims, a reconnect window and replacement of a lost server.
- `motion.pose` and `motion.blend` (new): sample and mix clips, overlay an action on chosen joints, add procedural layers, resolve part frames and reach a two-bone limb to a point.
- `persistence.store_host`: `drain` can now be called without `create`. The `drain` that `create` returns is unchanged.
- `roblox.target-selection`: `nextInCycle`, `Cycle` and `Pick` now come from `combat.targeting`. Their behavior and import path are unchanged.

## 0.45.0

- `market.book`: a busy book no longer refuses every listing, purchase and cancel. Set `settledRetentionSec` to let the book drop an operation once its own wallet has settled it: after the actor window, or after `settledRetentionSec` when the book is full. An operation whose wallet has not reported keeps the full `operationRetentionSec`. Set `fenceReserve` to keep room for `void` and `cancel` past `maxOperations`. Without these two fields the book behaves as before.
- `market.book`: `ack` accepts optional `settledOpIds`. `roblox.market-settlement` sends them after the wallet save, so each listing now costs one more book write.
- `market.book`: commission is counted over a listing's whole sale, so splitting a purchase no longer raises it. A partly sold listing stores `sold`.
- `market.book`: owners who stay away no longer close a book by leaving receipts unclaimed. Set `maxParcels` and use the new `spill` and `clear` commands to move receipts out, unchanged, in numbered parcels. An `ack` now returns the receipts it removed.
- `market.locker` (new): one durable record per owner that takes each parcel once and holds its receipts until the owner claims them.
- `roblox.market-settlement`: supply `lockers` and `relief` to move receipts automatically. New `lockerLedger` binds lockers to a store, and new `claimEvery` collects several books and the locker together. After a failed acknowledgement, the next `buy`, `cancel` or claim repeats it first and refuses with `market_settling` until it lands.
- `roblox.market`: accepts `lockers`. `join` and `refresh` now stop crediting as soon as one book cannot be read or acknowledged, instead of continuing with the others.
- `market.conservation`: `measure` and `audit` accept lockers and count a moved receipt once.
- `market`: listings and receipts can belong to one character of an account. Send `characterId` with book commands, or pass it to `roblox.market-settlement` `create`, or supply `characterFor` to `roblox.market`. Another character on the account can then neither cancel the listing nor collect its receipts, on the book, in a parcel or in a locker.
- `market.book` and `market.locker`: new `bind` command names the character that collects a receipt stored without one. The coordinator binds before it credits, so a lost acknowledgment no longer lets a second character collect the same receipt. `Wallet.claim` answers `receipt_unbound` when given a character and an unbound receipt.
- `market.conservation`: counts the claims of every wallet that shares an account, not only the last one.
- `roblox.character-deletion`: a refused `restore` gives the name back. It checks for room before it claims the name, and after a later refusal it releases the name unless the character is on the roster. A cleanup that storage refuses is retried on the user's next call; until then `restore` answers `name_release_pending`. A full roster now answers `roster_conflict` before `name_taken`.
- `roblox.mail`: a hub load reads the index once and checks at most `lettersPerLoad` letters (default 8) instead of reading every letter several times. All letters are listed at once, but one not checked yet has no `canClaim`. While `HubView.remaining` is above zero, call `refresh` again after a pause. Character names are kept for the session. `admit` accepts the ids to admit.
- `core.persistence.store-host`: stores have `readBudget()`, the read counterpart of `writeBudget()`.
- Updated development dependency Verify to `v0.25.1` (with Compose `v0.11.0` and Facet `v0.26.0`).
- Stored books gain `listings[].sold`, `listings[].sellerCharacterId`, `receipts[].ownerCharacterId`, `operations[].awaiting`, `outbox` and `spillSerial`. This version reads older books. Version 0.44.0 refuses a book that holds any of these fields as invalid, so replace every running server in one release and do not return to 0.44.0.

## 0.44.0

- Faster validation of stored state with the same results: `kernel/value` `dense` and `core/internal/shape` (`exact`, `onlyFields`, `array`, `map`, `whole`, `opaque`) no longer build scratch copies. 51 record readers in `social`, `orders`, `events` and `core/internal` now check and copy their fields in one `Value.record` pass. `social.guildbank` reuses the tables it has just projected instead of checking and copying them again; its 60-moves-a-day spec runs about twice as fast.
- `kernel/codec` copies data without a result table per value. `threat/table` `prune` picks the new target in its single pass, `control/diminishing` `apply` no longer copies buckets it replaces, `effects/timed` `advance` updates its copy without an extra call, and the identity, quest and settlement fingerprints join their segments without `string.format`.
- Updated development dependencies to Verify `v0.23.0`, Compose `v0.11.0`, and Facet `v0.25.0`.

## 0.43.0

- Enabled `--!native` across 136 pure-Luau `src/kernel/` and `src/core/` modules and optimized `threat/table` (`prune` lazy clone, `taunt` O(1) target), `control/diminishing`, and `tools/lib/api-reference` (cached line splits).
- Updated development dependencies to Verify `v0.22.3`, Compose `v0.10.2`, and Facet `v0.24.0`.

## 0.42.5

- The examples and their tests use Facet 0.23.5. Nothing changes in the library.

## 0.42.4

- The examples and their tests use Facet 0.23.4. Nothing changes in the library.

## 0.42.3

- `roblox.quest-durability`: a save that overlapped the handle's own lease renewal fenced the character, so later quest progress was refused and not saved. The host now keeps the character active and saves again when the store still names its session and acquisition, also when that lease has expired there. This fault came with 0.42.0, where the lease store began to answer `lease_stale` in this case. Upgrade from 0.42.0 to 0.42.2.
- The examples and their tests use Facet 0.23.2.

## 0.42.2

No module changed, so an adopter of 0.42.1 has nothing to do.

- The examples and their tests use Facet 0.23.0 and Compose 0.9.2, so the package lock holds one version of each.

## 0.42.1

Documents only. No module changed, so an adopter of 0.42.0 has nothing to do.

- [Build a game with Play](docs/spine.md) lists the families by need again, and now says what belongs in Play and what stays in the game. 0.42.0 had removed that table.
- [Architecture](docs/architecture.md) has its target design again: the kernel, the shape of a system, the domains, the coverage table for an MMORPG, the completeness bar and the order of migration. The coverage table now counts the leaderboards, pairing and ratings of `match`.
- The API reference has an [area index](docs/api.md#area-index) again.
- The example index moved from `docs/spine.md` to [`examples/README.md`](examples/README.md).

## 0.42.0

What an adopter of 0.41.2 needs first. The [migration notes](#migration-notes) give every case and what to do.

- No exported name was removed or renamed, and every record that 0.41.2 stored still loads.
- Every module table is frozen, and so is each factory result the notes list. Wrap the module, or change a `table.clone` of the result.
- `roblox.profile-transaction`: a commit can answer `committed` with a `saveReason`. That means saved, so stop retrying it.
- Character lease calls answer `lease_stale` or `lease_not_owned` in more cases, where they answered `lease_not_owned`, `readback_mismatch` or success.
- Accepting a fellowship, charter or warband invitation asks the game's policy again. A refusal keeps the invitation.
- Several refusals have new reasons that need player text, among them `name_unavailable`, `formation_expired`, `relations_missing`, `invalid_sample` and `not_cast`.
- Example paths moved: `tools/examples/<name>.luau` is now `examples/<name>/run.luau`.

### Added to existing modules

- [`roblox.remote-admission`](docs/api/roblox-remote.md#roblox-remote-admission) `Options.cost`: a lane spends a fixed number of tokens for each request, or the number a `cost(player, ...)` function returns.
- [`core.effects.timed.advanceTicks`](docs/api/abilities.md#effects): advance a periodic effect, count the ticks that came due and carry the overshoot.
- [`core.combat`](docs/api/combat.md#combat): `hits.exactHash` gives the same value on every machine, and a game opts in with `roll = exactRoll`, as `examples/dungeon-run` does.
- [`core.quest.journal`](docs/api/quests.md#quest): `fromStorageQuests` takes a `repair` function that gives the counts of a stored step that lacks them.
- [`roblox.quest-durability`](docs/api/roblox-quests-professions.md#roblox-quest-durability): `admitDirty` and `admitDirtyBatch` are `markDirty` and `markDirtyBatch` with the reason. `repairProgress` lets `attach` repair a stored journal whose step lacks counts.
- [`core.persistence.store_host`](docs/api/persistence.md#userids-and-metadata-on-stored-keys) `userIdsOf`: choose the UserIds written for a key on `update`, `updateOutcome` and `set`.
- [`roblox.social-party`](docs/api/roblox-social-party.md#roblox-social-party) `inviteAllowed(inviterUserId, targetUserId)`: an optional dependency. With it, `partyInvite` and `partyAccept` refuse with `invite_denied` when it returns false.
- [`core.social.group.subjectAllows(own, candidateUserId, memberUserIds)`](docs/api/social.md#social): judge an invited user by their own relations alone. The fellowship and formation adapters use it at invitation, accept and consent.

### Fixed

- [`roblox.social-fellowship`](docs/api/roblox-social-groups.md#roblox-social-fellowship): an answer no longer clears an invitation that arrived while it was being stored.
- [`roblox.social-formation`](docs/api/roblox-social-formation.md#roblox-social-formation): a decline or a withdrawal touches only the charter it answers.
- [`roblox.conversation-camera`](docs/api/roblox-camera.md#roblox-conversation-camera): `create` declares its spring operations as read-only fields, so a frozen table of them passes the type checker.
- Every other fix changes what an adopter can observe, so it stands once, in the [migration notes](#migration-notes).

### Examples and documents

- New examples for an [instanced dungeon run](docs/examples/dungeon-run.md) and [client presentation](docs/examples/client-presentation.md). The world example admits requests through `remote-admission`.
- Every area of the API reference has a runnable fragment from a file under `examples/snippets`. The new `snippets` Gate producer runs every file and proves that each [documented fragment](docs/validation.md#documented-fragments) ran.
- The generated signatures moved from `docs/api.md` to [`docs/api-signatures.md`](docs/api-signatures.md), and the API reference opens with its introduction and a task table. The appendix lists each re-exported type on one line, omits private imports and prints the declaration of every exported value.
- New documentation covers [shared time](docs/api.md#shared-time), the request limits a host owns, [Roblox distribution](docs/adoption.md#distribute-to-roblox) and what the package ships.
- Each fix has a specification case that fails on 0.41.2. Another specification asserts that every module table is frozen.
- This changelog has one section per released version.
- The development dependencies are pinned to Verify `v0.21.1`, Compose `v0.9.2` and Facet `v0.22.23`. The world example maps Facet's `vendor/compose` to the installed Compose with Facet's `compose_mount`.

### Migration notes

Each note names what differs from 0.41.2 and what to do. No exported name was removed or renamed.

#### Frozen tables and read-only types

- Every module table is frozen. In 0.41.2 these were writable: all of `loot`, `market` and `orders`, every `social` module but `membership`, `trade.exchange` and `trade.receipt`. So were `bank.vault`, `craft.recipes`, `events.catalog`, `events.schedule`, `events.watch`, `inventory.stacks` and `mail.mailbox`. In `progression` they were `actionbar`, `grants`, `hearth`, `levels`, `recovery`, `season`, `tracking` and `transactions`. In `quest` they were `counter`, `index`, `lifecycle`, `markers` and `objectives`. The adapters were `roblox.equipment-queue`, `roblox.professions` and `roblox.profile-transfer`. Assigning a field into one now raises `attempt to modify a readonly table`. Wrap the module in your own table instead.

- The operation tables of these factories were writable and are frozen: `bank.vault`, `craft.recipes.catalog`, `respawn_host.create`, the three `events` factories, `inventory.stacks`, `mail.mailbox` and `match.pairing.new`. So are the identity `creation`, `deletion`, `name_claims` and `roster` rule sets, `market.book`, `conservation`, `goods.catalog` and `wallet`, and the `store_host` stores. In `progression` they are `grants`, `levels`, `tracking` and `transactions`. In `quest` they are `counter`, `index`, `lifecycle`, `markers` and `objectives.catalog`. The rest of core is `social.guildhome`, `profile`, `rally` and `roster`, `threat.contribution.create`, `trade.exchange` and `trade.receipt.receipts`. The adapters are `cue-mixer.new`, `equipment-queue.create`, the four `nameplates` factories, `npc-motion.projection`, `professions.new`, `profile-sessions.new`, `screen-labels.create`, `thumbstick.create` and the three `roster-lobby-assembly` groups. Assigning into one now raises, so a test that replaced an operation on a result must change. Use `table.clone(result)` and change the copy.

- `roblox.movement-intake`: the started operations, the refused result and the stop receipt are frozen. Read them, and do not edit them.

- `quest.counter(config).MARKER_PREFIX` could be reassigned to change the prefix `questIdFromMarkerName` reads. It is now read-only. Pass the prefix as `markerPrefix`.

- These exported types now declare every field `read`: `bank.vault.Vault`, `respawn-host.Host`, `craft.recipes.Catalog`, `mail.mailbox.Mailbox`, `match.pairing.API`, `store-host.Store` and `quest.objectives.Catalog`. So do `cue-mixer.Mixer`, `equipment-queue.Queue`, `movement-intake.Started` and `StopResult`, the `nameplates` types `Model`, `Screen`, `SightCache` and `PassGate`, `professions.Handle`, `profile-sessions.Owner` and `profile-transaction.SessionPort`. Strict code that assigned a field of such a value no longer type-checks. A table you build yourself still satisfies them.

- `progression.reputation`, `social.fellowship`, `social.allies`, `social.warband` and `threat.contribution.create` copy the `kinds`, `realms`, `nameIds`, `pursuits`, `paces`, `welcomes`, `qualificationKinds`, `orders` and `categories` tables you pass. 0.41.2 kept your tables and read them on later calls. Editing a supplied table after configuration no longer changes the rules, so configure again. `CATEGORY_BY_KIND` and `ORDERS` are frozen copies.

- `professions.skills.create` froze `config.catalogue`, its rows and `config.skillUpChance` in place and exposed the same tables. It now copies them, so `core.catalogue ~= config.catalogue` and your tables stay editable. `professions.gathering.create` copies `config.realms` the same way. Build the configuration before you call `create`.

#### Kernel, net and chat

- `net.rate_limit.tryConsume`, `consume` and `chat.channels.consume`: a clock earlier than the last refill, or not finite, moved the refill time, so the next call at the real time refilled the bucket. It now leaves the refill time alone. Nothing to do with a clock that only rises.

- The same three calls: a negative cost added tokens, and a NaN cost left the bucket with NaN tokens that admitted everything. Both are now refused with the bucket unchanged apart from the refill. Discard any stored bucket whose `tokens` is NaN or above its capacity.

- `chat.channels.allows`: a rule whose audience is not one of the six built-in checks was treated as `whisper`. It now allows nobody. Use one of the six.

- `chat.channels.trim`: a negative limit never returned. It now empties the list and returns the removed lines.

#### Persistence

- `core.persistence.store_host` real store: an `update` or `updateOutcome` used to clear a key's UserIds and metadata. It now writes them back. Tags already cleared are not restored; supply `userIdsOf` once to write them again.

- `RawStore.UpdateAsync` was `(RawStore, string, (unknown) -> unknown) -> unknown`. It is now `(RawStore, string, RawTransform) -> ...unknown`. A fake written as a function literal inside a `RawStore` table still compiles and runs. A fake that annotates its callback as `(unknown) -> unknown` must change that annotation to `StoreHost.RawTransform`.

- `RawStore.SetAsync` gains an optional fourth argument, the UserIds. The store passes it only when `userIdsOf` returns a list, so a three-parameter fake still works.

- A `RawStore` that wraps the native data store and calls `transform(current)` inside its own callback still drops the tags. Pass the callback straight through, or forward both arguments and return every result. Forward the UserIds in `SetAsync` too.

- `updateOutcome` handed your transform straight to `UpdateAsync`, so the engine also passed it the key info and read extra results from it. The store now calls your transform with the value only and reads one result. Supply `userIdsOf` instead of returning UserIds from a transform.

- With a key info or `userIdsOf` present, the update callback returns three values instead of one. A fake that passes no key info still receives one value.

- `core.persistence.record-store` `read` and `update`: a store refusal with no reason was reported as `read_failed` and `readback_conflict`. It is now passed through with no reason. A port that follows the typed contract always supplies a reason, so nothing changes for it.

- `roblox.profile-transaction`: a commit whose save was refused or threw answered `ambiguous` and restored the old value. It now answers `committed` with `restoration = "not_applied"` when the readback matches the candidate and the session is still admitted. Treat `committed` with a `saveReason` as saved, and stop retrying it.

- `roblox.profile-sessions`: a scheduled write that came due during another write of the same session started at once. It now waits up to `retryDelay`. `requestSave` during a write returns true and saves right after that write. No action.

#### Identity

- `identity.account_lease.renew` and `release`: a stored value that is not a valid lease answered `absent`. It now answers `record_invalid`, as `acquire` does. `absent` now means nothing is stored, or the lease is free and the release was already applied.

- `identity.account_lease.release` on a free lease answered `absent` whatever fence and revision were passed. A wrong fence now answers `not_owned` and another revision answers `stale`. The lease returned is unchanged in every case, so code that wrote the first result back is unaffected.

- `character_lease.arrive` and `character_lease_store.arrive`: the holder's claim at another revision answered `lease_not_owned`. It now answers `lease_stale`, as `renew` and `release` do. Read the lease and retry from its revision instead of ending the session.

- `character-lease-store.release`: a caller that found the lease already free at `expectedRevision + 1` always got success. It now gets success only when it freed the lease in that call, or when the same repository saw it hold the lease through the same store port. Every other caller gets `lease_not_owned`. Create one repository per store and pass the same port object on every call, so a retried release still settles.

- `character-lease-store.renew`: a duplicate one revision behind whose `now + ttl` differs from the stored expiry answered `readback_mismatch`. It now answers `lease_stale`. Read the lease and continue from its revision.

- `character-lease-store.renew` and `release`: a cancelled update with no recorded cause answered `record_invalid`. It now answers `store_failure`, as the other operations already did.

- `character-lease-store.acquire` now calls the port's `read` once before its update. A refusal for a retired, exhausted or live-held lease returns from that read, and each liveness callback runs once instead of twice. The port's `read` must be uncached, as the port contract already says.

- `character-lease-store.acquire`: when the store and the record policy disagree on a limit, the answer was `store_failure`. It is now the codec's reason, normally `record_invalid`. Use the same identity and zone limits in both.

- `character-lease-store.acquire`: when a liveness callback answered live inside the update and not live at readback, the answer was `readback_mismatch`. It is now `lease_held`.

- `character-lease-store`: a replay by the holder, and a refused `retire`, `restore` or `arrive`, rewrote the unchanged row. They now write nothing. Reasons are unchanged. A replay whose confirming read failed without a reason now answers `store_failure`.

- `creation-record.matchesTransaction` returns false unless the candidate is a valid creation transaction without a metatable. Any table that carried the ten identity fields used to match, including a seed. Pass the transaction state itself.

- `name-record.claim` and `release`: on `owned`, `taken`, `exhausted`, `absent` and `mismatch` the first result was always a fresh copy. It is now the caller's own table when the rule set issued that table. Compare the status, not the tables, to detect a change.

- `identity.routing`: a hand-built policy with a missing reason row, or a row filed under another reason, worked until that reason came up. It is now refused as a whole with `binding_invalid`. Build policies with `projectPolicy`, or supply every `REASON_IDS` row under its own ID.

#### Map and loot

- `core.map.updates`: `transition` no longer emits markers when a sample's `markerRevision` is lower than the stored one. It accepts the sample, still evaluates the pan and keeps the stored revision. A revision counter must only rise. After a counter restart, pass `emptyState()` to draw again.

- `core.map.polyline`: simplified points and smoothed endpoints were the input's own tables. They are now copies. Code that compared a returned point with an input point by identity, or edited one to move the input, must use the input.

- `core.map.renderer`: `compose` no longer refuses a disabled surface for a missing, malformed or out-of-order sample. It returns the surface and a copy of the prior update state. A host that counted on that refusal must validate the sample itself.

- `core.map.exploration` `reveal.transition`: when nothing new was found, `state` was the caller's own table. It is now a copy. Read `#result.discoveries` to detect that nothing is new.

- `core.loot.roll`: `roll(config)` now raises when `receiptPrefix` contains `epoch:`. Rename such a prefix before upgrading. The prefix is read once at configuration, so editing the config table afterwards no longer changes receipt ids.

#### Quests

- `core.quest.journal`: `storageQuests` returned a map for any decodable record. It now refuses `quest_progress_counts_missing:<questId>` for a claimable status at a step above 0 without counts. It refuses `reserved_quest_id:<questId>` for a quest ID that starts with the event prefix. `fromStorageQuests` already refused or misread both after the save. Give each active step its counts, with 0 for untouched objectives.

- `core.quest.journal`: when several stored quests are refused, `fromStorageQuests` now names the first in ID order. It named whichever the table iteration met first.

- `roblox.quest-durability`: `markDirty`, `markDirtyBatch` and `overwriteRecord` accepted and saved a journal that `attach` then refused for ever. They now refuse it before saving. Call `admitDirty` to read the reason.

- `roblox.quest-durability`: a character whose stored journal is already in that state still cannot attach until the game supplies `repairProgress`. Return the objective counts of the stored step from the game's quest definitions.

- `roblox.quest-durability`: `markDirtyBatch` now checks every entry instead of stopping at the first refusal, so a refused batch can start lease recovery for later entries too. A refused batch still installs nothing.

- `roblox.quest-durability`: `overwriteRecord` reported `not_attached` for a refused record. It now reports the record's own reason, `record_invalid`, `identity_mismatch` or a journal reason, and refuses a record with a metatable. `not_attached` remains for a missing or stopped attachment.

- `roblox.quest-durability`: `Handle` gained `admitDirty` and `admitDirtyBatch`. A hand-written `Handle` double in a game's tests needs both. `AttachAccepted` gained the optional `repaired` field.

- `roblox.quest-durability`: when a save took longer than the save delay, the scheduled flush that found it running answered `save_in_progress`, and no later `markDirty` scheduled another. That flush now schedules a new save. No action.

- `roblox.quest-durability`: `configure` accepted `renewSeconds + retrySeconds` at or above `leaseSeconds`, so one failed renewal could let the lease lapse. It now raises `invalid quest renewal cadence`. Lower `renewSeconds` or `retrySeconds`, or raise `leaseSeconds`.

- `roblox.quest-durability`: a failing lease renewal doubled its wait up to `renewSeconds`, which could pass the end of the lease. The wait is now also bounded by the time the lease has left, and is never below `retrySeconds`. No action.

- `roblox.quest-durability`: a failed `overwriteRecord` restored the earlier pending progress, so it dropped progress that `markDirty` accepted while the save ran. That progress now stays queued, and the next `flush` or `detach` stores it. No action.

#### Professions

- `skills.sameState` ignored `questInputs`. It now returns false when `questInputs` differ, and an absent table differs from an empty one. A host that skips a save while `sameState` is true now saves when only quest inputs changed.

- `skills.sameState`: two states that held the same recipe key with a value other than `true` compared as different. They now compare as the same. States from `normalize` hold only `true` and are unaffected.

- `skills.freezeState` dropped `questInputs`. It now carries a frozen copy. Stop attaching `questInputs` again after freezing.

- `skills.normalize`: with `skillCap = math.huge` a stored skill of `math.huge` was kept. It is now dropped.

- `gathering.step` and `gathering.computeYield`: an amount from `resolveYield` that is not a whole number of at least 1 was returned and stored as a claim. Every later `step` on that state then returned nil. Both now return nil and store nothing. Return a whole amount of at least 1, or nil to decline.

- `session.create`: a negative `moveTolerance` acted as its absolute value and a NaN one disabled the movement check. Both now raise `invalid move tolerance`. Use a value of zero or more, or `math.huge` for no limit.

- `session.begin`: a start time and duration whose sum overflowed returned a session with `endsAt = math.huge`. It now refuses with `invalid_sample`.

- `session.check`: a sample with a `now`, `x`, `z` or `health` that is not finite returned `continue`. It now returns `interrupt, "invalid_sample"`, also when the sample is dead. Handle the new reason where you map interrupt reasons to text.

- `session.check`: a session whose `endsAt`, `startX`, `startZ` or `startHealth` is not finite returned `continue` or skipped a test. It now returns `interrupt, "invalid_session"`.

- `fishing.create`: a `biteWindow` that is zero, negative or not finite was accepted, and so was a `waitMin` or `waitMax` that is negative or not finite. `create` now raises `invalid bite window`, `invalid minimum wait` or `invalid maximum wait`. Fix the configuration; a `waitMax` below `waitMin` still works.

- `fishing.create`: `waitMin`, `waitMax` and `biteWindow` were read from the configuration table on every cast. They are now read once. Create a new instance to change them.

- `fishing.cast`: a `now` that is not finite or a NaN `waitRoll` returned a line with times that are not finite, and an infinite `waitRoll` was clamped. All now refuse with `invalid_sample`, before `line_in_water` and `profession_not_known`.

- `fishing.hook`: an idle line reported `too_early`. It now reports `not_cast`. A `now` that is not finite now reports `invalid_sample`.

- `fishing.observe`, `pick` and `reel`: a clock that is not finite moved a waiting line to idle, and a roll that is not finite picked the first or last row. `observe` now leaves the line unchanged, `pick` returns nil and `reel` refuses with `invalid_sample`.

- `harvest.canAttempt`: a profession absent from the catalogue reported `profession_not_known`. It now reports `unknown_profession`, as `harvestNode` and `skinCorpse` already did. Through `roblox.professions`, a `gather` or `skin` request for such a row now shows `unknown_profession`.

- `harvest.harvestNode` and `skinCorpse`: a yield or extra roll that is not finite now refuses with `invalid_sample`. A finite roll below 0 yielded less than `minYield` and granted an extra with chance 0. It now counts as 0.

- `roblox.professions`: a fishing line interrupted during `step` always reported `moved`. It now reports the session's reason: `damaged`, `moved`, your `blocked` reason or `invalid_sample`. Add text for those reasons on the `fish` action.

- `roblox.professions`: work or a fishing line whose sample stopped being finite kept running. It now ends with `invalid_sample`.

#### Social and messaging

- `roblox.social-fellowship` `answerFellowshipInvite`: accepting without a display name answered `already_member`. It now answers `name_unavailable`. Show a name prompt for it instead of a membership message.

- `roblox.social-fellowship` `answerFellowshipInvite`: an accept asked no policy. It now asks the admission policy again, with current relations for the accepting user and every member `relationsFor` can read. A block, a moderation denial or a privacy opt-out made after the invitation refuses with the policy's reason and keeps the invitation. Show the reason, and let the user accept again or decline.

- `roblox.social-fellowship`: when `relationsFor` answers for a member and returns nil for the accepting user, the accept refuses with `relations_missing`. Make `relationsFor` answer for every connected user. The accepting user's own relations are checked against every member, readable or not. The accept proceeds unasked only when neither a member nor that user can be read.

- `roblox.social-formation`: `invite` at or after expiry returned `ok = true` with a cancelled charter and left the fee held. It now refuses with `formation_expired`, records nothing and refunds in the same call. Map the new reason to text.

- `roblox.social-formation`: a consent at or after expiry returned `ok = true` with a cancelled charter and seated the user as a founder of it. It now refuses with `formation_expired` and refunds the proposer in the same call.

- `roblox.social-formation`: `complete` at or after expiry returned `formation_closed` and left every founder with a pending membership claim. It now returns `formation_expired`, releases the claims and refunds. `formation_closed` remains for a charter that was cancelled before the call.

- `roblox.social-formation`: a consent from a user without a display name returned `already_member`, and an invite of such a target in the realm returned `realm_mismatch`. Both now return `name_unavailable`. Add text for it.

- `roblox.social-formation`: the `founder_unavailable` refusal of `complete` now carries `founderUserId`. Code that compares the whole refusal table must allow the field.

- `roblox.social-formation`: `complete` whose completion event was refused left its membership claims pending. It now releases them. `complete` whose write landed while the answer was lost returned the failure. It now founds the fellowship and returns `ok = true`. No action.

- `roblox.social-formation`: `start` whose fee mark was refused left a forming charter with the fee held and `formation_active` on the next `start`. It now cancels that charter and refunds, so the proposer can start again at once.

- `roblox.social-formation`: a withdrawal from a proposer on a host that never saw the `start` returned `invite_unknown`. It now withdraws the charter the durable proposer pointer names.

- `roblox.social-formation`: a decline, a withdrawal and `settle` returned the cancelled charter with `feeState = "held"` although the refund was recorded. They now return `feeState = "refunded"`. Code that showed a pending refund for `held` after these calls now sees the settled value.

- `roblox.social-formation`: `settle` on a completed charter committed the fee and cleared the pointer even when the fellowship record could not be read or created. It now returns that refusal and keeps the pointer and the hold. A host that calls `settle` on a timer should treat `ok = false` as a reason to try again.

- `roblox.social-formation`: a consent asked no policy. It now asks the admission policy again, with current relations for the consenting user and every founder `relationsFor` can read. A refusal returns the policy's reason or `relations_missing`, records nothing and keeps the invitation and the fee hold. The consenting user's own relations are checked against every founder, readable or not.

- `roblox.social-warband`: `act(userId, "accept", ...)` never asked `inviteAllowed`. It now calls it with the leader of the inviting party and the accepting user before it claims a membership. False refuses with `warband_invite_invalid`, claims nothing and keeps the invitation. Answer true for an inviting leader the game can no longer see.

- `roblox.social-warband`: an accept whose inviting party record is gone refuses with `warband_invite_invalid`. One whose inviting party cannot be read refuses with that read's reason, such as `party_unavailable`. Both are now decided before any membership claim.

- `roblox.social-party`: nothing changes unless the game binds the new `inviteAllowed`. With it, add text for `invite_denied`.

- `roblox.social-notes`: `send` from a sender without a display name returned `notes_unavailable`. It now returns `name_unavailable`. `notes_unavailable` means only that the inbox or the filter is not bound. Add text for the new reason.

- `roblox.social-notes`: the hidden projection had no `label`. It now carries the configured label, and its `notes` list is frozen. Code that used a missing `label` to detect a hidden inbox must read `hidden`.

- `roblox.social-whispers`: `close` called the host while it was still removing views, so a throwing host left the subject's own view in place and skipped the remaining channels. `close` now removes every view first, attempts every channel and then raises the first failure. No action.

- `roblox.social-whispers`: a repeated `open` that the host refused returned the refusal and left both views and the channel in place. It now also removes both views and asks the host to close the channel. After a refused `open`, send both participants their projection.

- `roblox.social-whispers`: when the host answered a repeated `open` with another channel name, the first channel was never closed. `open` now asks the host to close it. A `closeWhisper` that cannot take a channel it already destroyed should ignore unknown names.

- `roblox.social-whispers`: when a participant left the realm while the host answered a repeated `open`, the cached views stayed. They are now removed, and the stored channel is closed too when its name differs.

- `roblox.messaging`: `publish` and `subscribe` on an unavailable host returned silently. Each now also calls `host.warn` with the operation and `messaging_unavailable`. A host that is unavailable by design should drop that text in `warn`.

#### Admission

- `roblox.character-admission`: `start` accepted `renewSeconds + retrySeconds` at or above `leaseSeconds`, so one failed renewal could let the lease lapse. It now raises `invalid admission renewal cadence`. Lower `renewSeconds` or `retrySeconds`, or raise `leaseSeconds`.

- `roblox.roster-lobby-assembly`: `Deleting.delete` and `Deleting.restore` are typed `Deletion.SubmitResult` and `Deletion.RestoreResult` instead of `unknown`. Nothing changes at run time, and code can now read the result fields directly.

#### Stored records

- No record that 0.41.2 stored changes shape, and every such record still loads. The stricter readers are the ones named above: a rate-limit bucket with NaN tokens and an infinite profession skill.

#### Examples, documents and tools

- `tools/examples/<name>.luau` is now `examples/<name>/run.luau`, and `examples/movement.verify.luau` is now `examples/movement/movement.verify.luau`. Update any command or require that names the old path.

- The `caravan`, `dungeon-patrol`, `guard-patrol`, `resident-route`, `skirmish`, `turns` and `wildlife-herd` examples print one line on success. A script that expected empty output sees that line.

- A host copied from `examples/world` must supply the new `spawn` port. The request handler now runs in a spawned thread, so the code that delivers a request no longer waits for the reply.

- In the same host, a request that arrives while an earlier one from the same sender is still waiting was run at once. It is now refused `busy`. To adopt that, wrap the request entry in `Transfer.exclusive` as `examples/world/server.luau` does.

- In the same host, an attack repeated during the first attack's contact observation used to be admitted while the first was answered `recovering`. Now the first is admitted and the repeat is answered `busy`.

- Links to `docs/api.md#signature-appendix`, or to a generated declaration heading, now belong to `docs/api-signatures.md`.

- A type that a family entry re-exports no longer has a heading of its own in the generated signatures. Link to the entry of the module that declares it.

- About 104 numbered heading anchors in `docs/api.md`, such as `#invariants-62`, moved to another number. Update links to them.

- The package now also ships `examples/`. Leave that folder out of a place, as `docs/adoption.md` shows.

- Contributors: the snippet check requires one of `luau`, `sh`, `console`, `json` or `text` on every fence. A documented `lute run tools/gate.luau` command that passes `--name` must pass `--file` too, and both must match a specification file and a case title.

## 0.41.2

- Support `context.options.allow` path and glob exemptions in `src/checks/lint-rules/play_boundaries.luau` so consumers can declare host-adapter files in `lint.config.luau`.

## 0.41.1

- Distinguish cross-server service class checks from lookups in the consumer lint rule.

## 0.41.0

- Open named memory maps and subscribe to native topics on demand. Bound key scans stop before fetching an extra page.

## 0.40.0

- Forward optional cue playback speed to the voice host. Release the animation connection exactly once when the last frame arrives during setup.

## 0.39.0

- Add `core.match.leaderboard` for period scoring, bounded posting recovery, ordered projections, stable ties and friends pages. The turns example ranks a paired match and retries each contribution.

## 0.38.0

- Add `core.match.invitations` for direct starts, consent, sender history, contact controls and rematches. The turns example reuses a pending offer and starts a new game after acceptance.

## 0.37.0

- Add `core.match.pairing` to reserve two search tickets, check eligibility before commit and recover interrupted match creation. The turn-based example loses a creation reply and finishes the pair with a new coordinator.

## 0.36.0

- Add `core.match.search` to select an opponent from a bounded page of active tickets. The game defines search pools and how far ratings may differ as players wait. The turn-based example uses the result to start a second match.

## 0.35.0

- Add `core.match.rating` for rating the two players of a match: `rules` takes an initial rating, a floor, the largest factor and a factor chosen from each standing. `pair` returns equal and opposite changes with win, loss and draw counts, never below the floor, and `read` refuses a stored standing its counts cannot reach. The turn-based example rates its timed-out match.

## 0.34.1

- `play_boundaries` gives client channel calls (`FireServer`, `InvokeServer`, `OnClientEvent`, `OnClientInvoke`) their own advice: keep them in the client's host adapter. Before, it pointed them at `remote-events.transport` and `remote-admission.new`, which admit channels on the server.

## 0.34.0

- Add a `core.motion` family. `locomotion` picks a gait from speed and holds it through brief flicker until a new gait settles, and returns to rest at once. `action` times an action's anticipation, contact and recovery, waits for a late confirmation, and maps the elapsed time to an animation clip's position and speed so contact lands on the clip's contact mark.

## 0.33.0

- `src/checks/lint-rules/play_boundaries` is a Lute lint rule for consumers that checks their use of Play host adapters; register it in the consumer's `lint.config.luau`.

## 0.32.0

- Add `core.match.inbox` for one player's list of saved matches: reserve before the write with active, per-opponent and retained limits, project a newer summary after it and clear only the matching pending entry, and order rows newest first. The game keeps its own row and entry shapes behind accessors. `examples/turns` plays an async turn-based game through `match.turns` and `match.inbox`.

## 0.31.0

- Add `core.map.gridPath.find` for tile games: an eight-direction A* over a cell grid with no corner cutting, a node budget, a snap radius for closed goals and a host `pass` rule for steps into closed cells.

## 0.30.1

- Mount each family as one module in a Roblox place: every `src/core/<family>.luau` moves to `src/core/<family>/init.luau`. Rojo no longer creates two siblings with one name, so a place's string require reaches the module. `require("@play/src/core/<family>")` resolves as before.

## 0.30.0

- Add `core.match.turns` for saved turn-based matches: request receipts so a retried turn applies once, revision and seat checks, clock-skew refusal and per-kind turn deadlines, over the game's own state. The game supplies its moves, whose turn it is and the timeout outcome.

- Describe Play as reusable game systems with a genre index in `docs/spine.md`. The persistent-world walkthrough is now the MMORPG example in `docs/examples/mmorpg.md`, beside a real-time-strategy example.

## 0.29.3

- Pin the development dependencies to Verify `v0.15.0`, Compose `v0.4.0` and Facet `v0.14.0` so contributors can run the checks and examples against the current releases with a locked install.

## 0.29.2

- Pin the Facet development dependency to `v0.13.1` so adopters can use the same Facet release with its vendored Compose license.

## 0.29.1

- Pin the development dependencies to Verify `v0.11.0`, Compose `v0.3.2` and Facet `v0.13.0` so contributors can run the checks and examples against those releases with a locked install.

## 0.29.0

- Preserve adapter ownership and durability across host calls.

## 0.28.0

- Add `roblox.hit-pause`: freeze the playing animation tracks of an attacker and a target for a per-class duration on a confirmed hit, merge overlapping freezes by extending the release and restore each previous speed only on tracks still playing, plus a short target flash that is skipped when one is already showing. Host operations supply the clock, frame step, tracks and highlight, so timing is deterministic. Melee contact reads clearly without touching simulation or input.

- Add `roblox.camera.encounterYaws`: ordered melee framing yaws for `chooseFit`, preferring 45, 75 and 30 degrees off the attacker-to-foe line on the camera's current side before mirroring, with an optional last-resort yaw. Near-collinear angles let the player's own body hide the foe.

## 0.27.0

- Assign individual engagement targets across opposing rosters.

## 0.26.0

- Decode plain records into typed projections with `kernel.codec.project`. Field readers preserve the first refused field and accept zero and false.

## 0.25.0

- Build trained kits from an unordered lesson roster.

- Ask contributors to explain the benefit to adopters.

- List multi-subject camera framing among the Roblox adapters.

## 0.24.0

- Fit multiple subjects inside a camera viewport.

## 0.23.1

- Check contributor navigation and skill contracts in Gate.

## 0.23.0

- Sample cyclic routes with timed stops through `actors.circuit.compile`.

- Replace `actors.warband` with independent route, group movement and engagement operations. Move role, station, population and combat decisions into the host. Replace `route.build` with host-authored waypoint lists and `route.slot` with `group.slot` using explicit forward and lateral offsets. Rename `route.SNAP_SLACK_STUDS` to `route.SNAP_SLACK`.

## 0.22.0

- Simulate NPC patrols and encounters on authored routes.

## 0.21.1

- Lint all maintained source with the shared checks.

## 0.21.0

- Keep the roster lobby recoverable within a visit. A rate-limited pick no longer releases the admitted character, a
  repeated pick of the held character is accepted without a save and reacquire cycle, and a pick cancelled by a failed
  release can be retried instead of refusing `selection_cancelled` until the player rejoins. Refused departures report
  which condition was unmet to the refusal hook.

## 0.20.0

- Add `lapseRecovery` to `roblox.quest-durability`: an opt-in list of store-availability refusals and an attempt
  limit, so a store outage longer than the lease no longer fences an attachment nobody else took. Accepted work is
  retained and saved once the same session reacquires an unchanged snapshot. Retries back off and stop at the limit;
  a successor, a changed snapshot or any other refusal still fences without writing.

## 0.19.0

- Add `roblox.nameplates`: a configurable overhead name plate model (per-tone range, fade, health bar, focused and
  homeward hostile bands, measured layout with wrapping and viewport budgets), focused-first screen placement over
  `screen-labels`, a staggered line-of-sight cache and a moving/still recompute gate, so games stop re-deriving the
  same plate policy and its frame budget.

- Add `roblox.social-panel`: one pure view model for a social window over the party, warband, rally, guild,
  formation, notes, whisper, mail, bank, trade, market and guild bank projections. `rows(input)` returns pane-tagged
  label, button, input, slot, navigation, letter and trade-exchange rows whose buttons send typed intents, asks for a
  review before every spend, and hides other panes. Default English text can be overridden by key, adopter sections
  can be appended, and the pure helpers for invitations, notes, creeds, market bundles and drafts, search and item
  filters are exported, so a game no longer needs its own two-thousand-line client panel model.

## 0.18.0

- Let the native store binding take a write-only backend: `getUncachedOutcome` is optional and `read` refuses
  `read_unavailable` without it, so a transactor can wrap a backend that only exposes atomic updates.

- Add `persistence.session_lock.copy(raw)`: decode a stored lock record into a `LockState`, reading a missing or
  damaged lock as unlocked so every adopter does not need its own tolerant decoder in front of `tryAcquire`.

- Add `kernel.store.transactor(writer, clock?)`: run a read-modify-write change in one atomic update, cancel with the
  final attempt's refusal reason, refuse a clock that is not finite or moves backwards, and succeed only on a
  committed readback equal to the intended value. Records whose next value depends on the stored one no longer need
  their own callback bookkeeping around the store port.

- Add `kernel.codec.storable(limits)`: copy data bound for a key-value store and refuse what such stores drop or
  reject (mixed or sparse arrays, empty or fractional keys) along with entry, depth, string, key and total byte
  limits, so an unserializable checkpoint is refused before the write rather than truncated or failed by the backend.

- Add an opt-in fencing token to `kernel.lease`. With `fenced = true` a state carries a `fence` that advances only
  when a new owner acquires the lease and survives replay, renewal and release, so work stamped by an owner can be
  refused once ownership has moved on without comparing identity strings or tying it to the per-write revision.
  Unfenced configurations ignore any `fence` field and are unchanged.

## 0.17.0

- Add `roblox.party-run`: run a party through a group instance. `ledger(config)` keeps accepted rosters and run
  states over the run core with exact replay, conflicting-roster refusal, planned seat replacement, restore that
  keeps newer revisions and retirement after every recovery window. `journey(config)` admits the leader's party,
  moves members through wipes, disconnects, rejoin windows, departures and leader succession, holds phases for
  the host's settlement, replaces lapsed seats with deferred member events and restores released runs from saved
  rows, generic over records, seats, readiness, projections, run extensions and acceptances. Specs cover both,
  the run core's start bounds, ordering, replay, wipes, rejoin windows and succession, and the reserved-server
  claim records, which had no spec before.

## 0.16.0

- Add `roblox.roster-lobby-assembly`: bind the persistence half of a roster lobby in one call. `assemble(config)`
  returns the lobby's `accounts` and `admission` ports, creation `submit` and deletion operations over one atomic
  store, taking over a lapsed lease only once its holder's profile session ends and an unexpired lease only once
  its arrival has settled into the profile, never seeding over an unreadable profile, and acknowledging
  retirement notices with one revision-checked write. `retiring(deps)` retires characters whose content the game
  stopped offering through sealed, tombstoned deletions before the roster is read, and `destinations(config)`
  returns characters to their saved door, their home starter or the first starter.

- Add `identity.roster-selection`: the default selection port of the roster lobby. It projects a settled account
  into frozen per-realm card lists, admits only a frozen pick of an owned character at the projected revision,
  revalidates the pick before departure and opens on the most recently played character.

## 0.15.0

- Add `roblox.roster-lobby`: a character lobby host that projects rosters, admits one pick by holding lease,
  profile, session and receipt in order, creates and deletes characters, and routes the admitted character through
  identity routing with an optional server reservation, releasing every holding before the teleport. It is
  generic over the player handle, the account aggregate and the teleport options, and leaves the wire format and
  catalogs to the game. The spec traces admission, release order, receipt and save failures, teleport recovery,
  reservations, creation and deletion refusals, creation resume and direct launch channels.

## 0.14.0

- Add `roblox.character-profile-admission`: admit a committed character into a zone by checking the account,
  taking the character lease and reading the profile or seeding it from the committed creation record, generic
  over the account extension and the profile shape. Its store binding supplies the `character` and `fence` ports of
  `roblox.character-admission`, keeps a lapsed lease while the holder's profile session is live, consumes departure
  fences once and never writes a blank profile over a stored one. The spec covers refusals before the lease,
  release-once after it, collisions, floors, seed drift, takeover, renewal, fence replay and concurrent creates.

- Extend the `roblox.character-admission` spec with setup refusals (zone key, place identity, connection
  cleanup), stage reporting, identity mapping, route and roster refusals before any lease, fence refusal release,
  named owner failures, receipt failures that keep authority, same-session return recovery and a duplicate join
  during a yielding admission. Extend the `roblox.leased-record-session` spec with short-delay renewal, family
  fencing over a holder with no partition and foreign-record refusal that releases its lease.

## 0.13.0

- Add `roblox.character-creation`: a resumable, fenced character creation authority over an account repository
  with exact compare-and-swap, guarded amendments, a global name registry with orphaned-claim replacement and
  account lease acquire, renew and release, generic over the account extension and the presented selection. Add
  `identity.account-lease` `held` and `cleared` readback checks, now shared with `roblox.character-deletion`, whose
  spec drives the same repository fixture. The creation spec refuses before and rolls back after each phase, loses
  every committed reply, takes over lapsed leases, replaces orphaned claims and fills a roster to its cap.

## 0.12.0

- Add `roblox.bank` `hub`: a per-viewer banker panel with the local banker, labelled stacks, reach, slot use,
  server request tokens, the exact pending transfer kept through uncertain saves and the latest reply, fenced to
  one character session. The hub spec covers restarts, refused and ambiguous saves, yielding saves, departures,
  other characters and replacement sessions.

- Add `roblox.character-deletion`: delete a committed character through the account deletion transaction with a
  per-user tombstone ledger, lease retirement, resumable phases and a restore window, generic over the account
  extension. The spec strands the deletion after every write, loses committed replies, rolls back refused removals,
  restores the exact card, profile and receipt, purges past the window and hides operator-sealed deletions.

## 0.11.0

- Add `roblox.guild-bank` `bankLedger`: one atomic store per guild bank with exact replay and ambiguous storage
  outcomes. A new guild bank durability spec covers restarts, lost acknowledgements and replies, racing members,
  membership rereads, daily limits, receipt expiry and former-guild receipts with unit conservation.

- Add `roblox.mail` `inbox` and `hub`: `inbox` binds envelopes and a bounded per-player index to one store with
  replay-safe reservations. `hub` gives each viewer a mailbox panel: rows for the current character with claim,
  reclaim, stored and days-left flags, character names, tradeable stacks, recipient lookup and the latest reply,
  with rate limits and session fencing. A new hub spec covers write-boundary crashes, session replacement,
  suspended claims racing returns, other characters on one account and the index cap.

- Add `roblox.market-settlement` `bookLedger`: one atomic store per realm and material book with exact replay,
  definitive refusals and ambiguous storage outcomes. New market durability and recovery specs run the market
  host on live profiles across restarts, lost replies, doubled transforms, racing buyers and cancels, expiry,
  listing caps and merchant trades, auditing coin and goods after every step.

## 0.10.0

- Specify `roblox.mail` delivery against offline recipients, process stops at every hold, accept, grant and
  terminal boundary, claim and expiry races, inbox caps and failed cleanup saves.

- Add `roblox.trade` `mount` and `hub`: `mount` serves the trade intent remote with a pause switch and
  wires profile admission and departure. `hub` gives each viewer a trade panel: coin and tradeable stacks,
  the labeled exchange, a pending receipt, a terminal settled or cancelled reply, and a fenced retry.
  New durability and panel specs cover crash boundaries, cross-server grants and yielding policy checks.

## 0.9.0

- Add `combat.hits`: deterministic keyed rolls, a level and weapon-skill miss curve with hit bonus, weapon skill
  caps, favored floors and training, crit chance with per-kind multipliers, dodge, parry and block ordering over
  stats chances, and flat misses for unskilled attackers.

## 0.8.0

- Add the `actors` family: leash radius and pursuit verdicts (leash, unreachable and stray timeouts), evade
  movement home, a level-scaled aggro radius with broad-phase reach, alert windows, pack support lookup, respawn
  timers and returning-player grace.

## 0.7.0

- Add the `stats` family: configured stat keys, gear contribution with slot rules and duplicate guards,
  base and effect layers, level-tier soft and hard caps, maximum health, armor mitigation, derived value
  formulas and gated defensive chances.

## 0.6.0

- Add the `death` family: release timing and respawn choice, ally revive windows with ordered refusals,
  experience debt with echo settlement, and authored recovery places with faction forward posts.

- Add `progression.hearth_host`: a bind and hearth coordinator over the hearth rules with durable travel
  writes, rollback, cross-zone departure, lease-checked recovery and one request per subject at a time.

## 0.5.0

- Add the `dialogue` family: conversation admission with configured service handoffs, a per-actor
  session coordinator with speaker reach, host offers and ordered refusals, and a one-send client
  choice sender.

## 0.4.0

- Run instanced dungeons: waves, checkpoints, objectives and reward settlement.

## 0.3.0

- Let target selection retain ranked cycles as candidates change.

## 0.2.0

- Let games share party rewards in roster order.

- Pin Facet main b8352269, which pins Verify and Compose 0.1.1 itself.

## 0.1.0

- First versioned release. Play is a `lute pkg` package: `pkg.luau` declares the package and
  its development dependencies, and consumers install it with `lute pkg install --vendor`.
- The package publishes a consumer skill (`.agents/skills/play`).
- The world example carries its own simulated network (`examples/world/network.luau`).
- Requires Lute `1.0.1-nightly.20261120` or newer.
