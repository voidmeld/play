# Changelog

Play follows [semantic versioning](https://semver.org). While the version is `0.x`, a minor
release may change a public contract.

## Unreleased

- Add `core.persistence.indexed_write`: write one record and the index keys it claims as one transaction over a kernel store port. `commit` records an intent, reserves the keys, marks the intent `ready`, replaces the record by compare and swap, frees cleared keys and closes the intent. Every write proves its own readback. A refusal before the intent is `ready` rolls the transaction back and frees its reservations. A failed or lost write leaves the intent pending, and the same `commit` or `repair` finishes it forward or back. Replays are answered from a bounded history. A fence is required and checked inside every write, unless the configuration sets `unfenced = true`. A `clear` key that another owner holds, or whose value is not an index row, is left alone. `desired = nil` deletes the record with its keys. `erase` removes what a delete left and keeps an intent that holds only its sequence number. The intent, each index row and the deletion marker carry a `kind` and `version`.

- Add `core.persistence.profile_layout`: the versioned profile envelope with an extension table, shared by the profile store, character admission and the roster lobby. `envelope` is the built-in layout, `inspect` reads an envelope's kind and version, and `open` and `seal` read and write through any layout. `stored` opens a stored value with or without a layout, `fresh` seals a new profile and `held` tests for a live lock. `REFUSALS` is the set of reasons they answer, with `layout_required` for an envelope read without a layout.

- Add `roblox.profile-store`: one assembly for saved profiles. `create` wires the session lock, profile sessions and profile transactions over one store port. It returns `load`, `read`, `commit`, `save`, `release`, `drain`, `holdsLock`, `isLoaded`, `revision` and `dispose`. `owner` is optional, and without it the store keeps and disposes its own `profile-sessions.scope()`. A `commit` result carries `ok`, which is true only for `committed`. A custom `layout` keeps an existing stored shape through a rolling release, and `import` brings in records saved without a layout and honours their lock. A lost lock drops the profile and calls `onLost`, and an expired lock is taken back when nobody else wrote. A write that the store port runs again after it landed is recognised as the store's own. A `load` whose session admission fails frees the lock and answers `load_failed`. `drain` is bounded, and inside `drainSeconds` it also waits for loads in flight.

- Add `kernel.codec.migrations`: ordered upgrade steps from each stored version to the next, with a normalization hook at every version and a configurable version field. A refusing or throwing step becomes a refusal with its reason.

- Add an optional `tolerance` to `kernel.store.transactor(writer, clock, tolerance)`: a clock that steps back by at most that much is read as the last time instead of refused.

- Add `core.match.port`: one adapter between a kernel store port and the match stores. `fromKernel` returns the `get` and `update` store the leaderboard takes and reads a cancelled transform as unchanged. `pairing` and `invitations` add typed rows and mailbox records over your decoder, and `toKernel` returns a kernel port over a match store.

- Add `core.match.lobby` for an unrated gathering place before a match. Members join up to a capacity in join order, and the host passes to the next member when they leave. A host-opened ready check with a deadline launches a frozen roster once everyone accepts, with balanced deterministic teams when configured. The lobby numbers each check from `state.sequence`, and a check launches at most once. A decline names the decliner, and an expiry names the members who did not answer and clears their ready flags. A launch stays until `clearLaunch`, and `begin` refuses with `LAUNCH_PENDING` until then. An optional `checkGapSeconds` sets the least time from one `begin` to the next, refused with `CHECK_COOLDOWN`, and the state records `beganAt`. Refusal reasons are upper-case codes, every returned table is frozen, and `copy` decodes stored state or returns a reason. The game supplies the limits, the clock and what a launch starts.

- Add `core.chat.phrases` for preset quick phrases: the game supplies a bounded list with optional categories and allowed channels. `admit` returns the listed phrase for a requested id and channel, or refuses with `phrase_unknown`, `channel_invalid`, `channel_not_allowed` or `rate_limited`. Phrases spend the same sender bucket as free text through `channels.consume`. `catalog` lists the phrases in the supplied order for a client menu, and `rules(config)` returns both operations.

- Add `core.chat.channels.audiences` and the `Audiences` type: declare a game's own channel names over the six built-in audience checks. `rule(name)` validates a channel a client supplied and `allows(name, ...)` tests delivery. `Audience` and `Rule` are unchanged.

- Add `core.net.messages`: declare named messages once with a decoder, bounds, direction and cost. A cost is at least 1, the same rule as a lane cost. Both ends encode and decode through the same registry and refuse unknown or misdirected messages with distinct reasons. They compare a fingerprint at connect that covers every bound and cost. An `atom` predicate admits native values, and `describe` takes a name or a numeric id.

- Add `Options.cost` to `roblox.remote-admission`: a lane spends a fixed number of tokens for each request, or the number a `cost(player, ...)` function returns. A valid cost is from 1 to the lane capacity, and a fixed cost outside that range raises `cost_invalid` at registration. A computed cost outside it, or a cost function that raises, refuses with `cost_invalid`, spends one token and does not run the handler.

- Add `core.motion.pose`: a compact pose-sync codec for showing other players' characters. `codec` takes the game's ordered gait names and action ids. It packs gait, action, quantized action time, quantized facing yaw and a wrapping sequence number into a fixed five- or six-byte string. `decode` refuses any malformed, truncated, oversize or out-of-range value with a reason, never raises and returns a frozen sample. `newer` drops a repeated pose and the 7 sent before it, and `changed` lets a sender skip poses that quantize the same.

- Add `core.motion.locomotion.advance`, the pure form of `settle`: it returns a new state with the gait shown and leaves the supplied state unchanged.

- Add `core.motion.action.outcomePosition(timing, elapsed, marks, confirmed, refused)`: the position that matches `phase` for an action that waits for its outcome. The action stays at its contact mark with speed zero while it waits. A late confirmation plays contact and recovery in full, and a refusal plays recovery only. `position` keeps its three arguments and its values.

- Add `core.effects.timed.advanceTicks`: advance a periodic effect, count the ticks that came due and rearm its tick timer with the overshoot carried. It counts every tick in a long step and none after the effect ends. A step that is not finite changes nothing and counts no tick.

- Add `core.combat.hits.exactHash`: a keyed hash in exact 32-bit integer arithmetic that gives the same value on every machine. `exactRoll` is a ready `Roll` over it, and a game opts in with `roll = exactRoll`. `hash` keeps its name and its values, and the default roll still draws from it.

- Add the `Contact*` type aliases to the `core.combat` family entry: `ContactIdentity`, `ContactPlan`, `ContactState`, `ContactStatus`, `ContactTransition`, `ContactConfig` and `ContactAPI`.

- Add `receiptSeparator` to the `core.loot.roll` configuration: an optional string placed between the receipt prefix and the rest of the id. It defaults to the empty string, so existing ids do not change.

- Add `core.progression.achievements` for counter-based achievements: `rules` takes a catalog of criteria with thresholds, optional points, prerequisites and a `hidden` flag. `record` adds to a counter once per receipt ID within a bounded receipt window and returns the achievements that event unlocked in catalog order. `set` raises an absolute stat and never lowers it. Counters stop at a configured maximum, and unknown keys are refused or ignored by a flag. `project` returns UI rows with progress per criterion and masks hidden achievements until they unlock, and `points` totals unlocked points. `copy` admits stored records and keeps counters and unlocks the catalog does not know. It never refuses or trims a record for them, and `prune` drops them. An unknown prerequisite or a prerequisite cycle raises at configuration.

- Add `core.quest.lockout` for entry limits on instanced runs that reset on a schedule. `rules` takes activities with a limit of distinct runs per period, an optional party limit, and a fixed period or a calendar function. `admit` checks a roster in order and refuses with the reason, the first refused subject and that subject's reset time. Each stored entry carries its own `periodStart` and `resetsAt`, so a moved or shortened schedule never reopens a live entry. A clock earlier than a stored period is refused with `period_ahead`. A subject that already holds the run re-enters without spending. `commit` and `release` return new records and are safe to replay, `copy` admits stored records, and `prune` drops lapsed entries.

- Add `core.quest.rotation` for daily, weekly or calendar quest rotations. `rules` takes a seed, a lockout schedule and pools with a count to offer per period. `offers` returns the period window and a selection that is the same on every server. Each pool is dealt like a deck, so a pool with at least twice the count never repeats a quest in the next period. The default hash is integer-exact and a `pick` hook replaces it. `roll`, `accept`, `complete` and `claim` return new records keyed by period number and refuse a clock earlier than the stored period with `period_ahead`. Only `accept` checks the offer and refuses with `not_offered`, so a quest accepted earlier in the period can still be completed and claimed. An optional cap limits completions, `roll` reports unclaimed completions when a period ends, and `copy` admits stored records.

- Add `repair` to `core.quest.journal.fromStorageQuests`: a function the caller supplies gives the counts of a stored step that lacks them. `storageQuests` takes the optional `knownQuestIds` that `fromStorageQuests` takes.

- Add `admitDirty` and `admitDirtyBatch` to `roblox.quest-durability`: the admission of `markDirty` and `markDirtyBatch` with the reason. A batch reports every refused entry as `{ index, characterId, reason }` and installs nothing when any entry is refused.

- Add `repairProgress` to `roblox.quest-durability`: `attach` repairs a stored journal whose step lacks counts from the counts the game returns. It reports the repaired quests and queues the repaired journal for saving.

- Add `core.professions.session.advance`, the form of `check` that carries the answer: it returns the session to keep. Once that session records `interrupt` or `complete`, `check` and `advance` repeat it for every later sample.

- Add `checkNode` and `checkSkin` to `core.professions.harvest`: start-up checks that raise for a row whose yields cannot be granted and name that row. They are optional, and `harvestNode`, `skinCorpse` and `canAttempt` never raise for a row.

- Add `userIdsOf` to `core.persistence.store_host` `RealDependencies`: choose the UserIds written for a key on `update`, `updateOutcome` and `set`. `RawStore` gains the `RawKeyInfo` and `RawTransform` types and an optional UserIds argument on `SetAsync`.

- Add an optional `layout` to `roblox.character-profile-admission` `binding` and `roblox.roster-lobby-assembly` `assemble`: the profile layout `roblox.profile-store` saves through. With it they open the stored value, hand every hook only its `data`, seal a new profile and treat a live lock in the stored profile as a live session. Without it, a stored value that is a profile envelope refuses with `layout_required`.

- Add `roblox.profile-sessions.scope`, an owner for cancellable work. `Dependencies` gains the optional `lost` callback and `writeAfterExpiry` flag, and a write outcome with `lost = true` drops the session and tells the host once.

- Add the optional `attemptIntervalSec` to `roblox.social-notes`: the wait after a send that delivered nothing, from 0 to `sendIntervalSec`. It defaults to `sendIntervalSec`, so the cooldown is the released one unless a game sets it.

- Add the optional `inviteAllowed(inviterUserId, targetUserId)` dependency to `roblox.social-party`. With it, `partyInvite` and `partyAccept` refuse with `invite_denied` when it returns false.

- Add `roblox.animator`: play `core.motion` gaits and one-shot actions through an animator with clips the game supplies. A gait change cross-fades once, and an action clip follows the phase, position and speed from `motion.action`. Tracks load lazily and are cached per clip. A missing clip or failed load is reported once, and a failed load is retried after a delay for a bounded number of attempts. A gait whose load raised is loaded again on the next request. `dispose` releases every track exactly once. Host operations supply load, play, stop, speed, time, length, playing state, clock and destroy, so the adapter holds no clip catalog, rig or asset id and runs headless.

- Add `roblox.map`: diff each composed map sample against mounted markers, pan, player and waypoint so hosts receive only the changes, with a world-waypoint helper that reports arrival.

- Add `roblox.world-prompts`: pick one usable nearby interactable by range, facing, priority and distance with hysteresis, and drive show/hide and press or hold input through host operations. `trigger` rechecks the winner when the press arrives and refuses with `no_actor`, `prompt_disabled`, `out_of_range` or `not_facing`. `reach` validates range again on the server.

- Fix `core.net.rate-limit`: a clock that runs backwards, or is not finite, no longer moves the refill time, so replaying an earlier time cannot refill a spent bucket. A negative or NaN cost is refused and spends nothing, also through `chat.channels.consume`.

- Fix `core.chat.channels`: `allows` lets nobody through for an audience that is not one of the six built-in checks, and `trim` returns for a negative limit.

- Fix `core.persistence.store_host`: the real store no longer clears a key's UserIds and metadata on `update` and `updateOutcome`. Its update callback takes the key info and returns the value with the key's existing UserIds and metadata.

- Fix `roblox.profile-transaction`: a commit whose save was refused or threw is `committed` when the readback proves the candidate and the session is still admitted. A save that was overtaken stays `ambiguous`.

- Fix `roblox.profile-sessions`: a scheduled write no longer starts while another write of the same session is in flight. It waits, and a save requested meanwhile runs right after.

- Fix `roblox.character-profile-admission`: `admit` answers a layout refusal from its profile ports as the admission reason and releases the lease once.

- Fix `core.identity.account_lease`: `renew` and `release` answer `record_invalid` for an invalid stored value, and `release` checks the fence and revision before it reports a free lease.

- Fix `core.identity.character_lease.arrive`: the holder's claim at another revision answers `lease_stale`.

- Fix `core.identity.character-lease-store` `release`: a caller that finds the lease already free is told it released only when the same repository saw that caller hold the lease. A bystander gets `lease_not_owned`.

- Fix `core.identity.character-lease-store` `renew`: a late duplicate one revision behind answers `lease_stale`, or succeeds when the stored expiry equals `now + ttl`. `readback_mismatch` now means only that the call's own write read back differently.

- Fix `core.identity.character-lease-store` `acquire`: it reads the lease first and refuses a retired, exhausted or live-held lease without spending a write. A row the record policy refuses answers the codec's reason, and a refusal decided inside the update is no longer replaced by `readback_mismatch`.

- Fix `core.identity.character-lease-store`: refused `retire`, `restore` and `arrive` calls cancel their update instead of rewriting the unchanged row, and a cancelled update with no recorded cause answers `store_failure` in every operation.

- Fix `core.identity.creation-record`: `matchesTransaction` matches only a valid creation transaction.

- Change `core.identity.name-record` `claim` and `release`: an unchanged outcome returns the caller's own record when the rule set issued it.

- Fix `core.identity.routing`: a hand-built policy must carry every reason row under its own ID.

- Fix `core.map.updates`: markers are due only when the marker revision rises. An older revision no longer redraws.

- Fix `core.map.polyline`: `simplifyPolyline` and `smoothPolyline` return copies of every point, so editing a returned route never changes the input.

- Fix `core.map.renderer`: `compose` checks whether the surface is enabled before it runs the update policy, so a disabled surface never refuses on a sample it does not use.

- Fix `core.map.exploration`: `reveal.transition` returns its own copy of the state when nothing new is found.

- Fix `core.loot.roll`: the receipt prefix is read once at configuration, and `roll` raises there when the prefix and separator contain the epoch marker `epoch:`.

- Fix `core.quest.journal`: `storageQuests` refuses every journal that `fromStorageQuests` would refuse, with the same reason, so a stored journal always loads back.

- Fix `roblox.quest-durability`: `markDirty`, `markDirtyBatch` and `overwriteRecord` refuse a journal that `attach` could not load, before it is saved. Admission checks the attachment again after a lease recovery.

- Fix `roblox.quest-durability`: a save slower than the save delay no longer stops every later save. A flush that finds a save running schedules another.

- Fix `roblox.quest-durability`: a failing lease renewal is retried inside the time the lease has left, instead of backing off past its end.

- Fix `roblox.quest-durability`: a failed `overwriteRecord` no longer drops progress that `markDirty` accepted while it was saving.

- Fix `core.professions.skills`: `freezeState` keeps `questInputs`, `sameState` compares it, and `normalize` drops an infinite skill under an unbounded cap.

- Fix `core.professions.skills` and `core.professions.gathering`: `create` copies the catalogue, skill-up chances and realms instead of freezing the caller's tables in place.

- Fix `core.professions.gathering`: `step` and `computeYield` treat a yield that is not a whole number of at least 1 as a refusal instead of storing a claim that made the state unreadable.

- Fix `core.professions.session`: `check` interrupts with `invalid_sample` or `invalid_session` instead of continuing forever on a sample or session that is not finite. `begin` refuses an end time that is not finite, and `create` refuses a negative or NaN move tolerance.

- Fix `core.professions.fishing`: `create` refuses a bite window that is not positive and a wait that is negative or not finite. `cast`, `hook`, `pick` and `reel` refuse a clock or roll that is not finite, and `hook` on an idle line reports `not_cast`.

- Fix `core.professions.harvest`: `canAttempt` reports `unknown_profession` like `harvestNode` and `skinCorpse`. A yield or extra roll that is not finite refuses with `invalid_sample`, and a negative roll counts as 0.

- Fix `roblox.professions`: a fishing line interrupted during `step` reports the session's reason instead of always `moved`.

- Fix `progression.reputation`, `social.fellowship`, `social.allies`, `social.warband` and `threat.contribution`: configuration copies the tables it is given instead of keeping the caller's own.

- Fix `roblox.social-fellowship`: accepting an invitation without a display name answers `name_unavailable`, and an answer no longer clears an invitation that arrived while it was being stored.

- Fix `roblox.social-fellowship`, `roblox.social-formation` and `roblox.social-warband`: accepting an invitation asks the game's policy again. Fellowship and formation ask the admission policy with current relations, and warband asks `inviteAllowed`. A block made after the invitation refuses the accept and keeps the invitation.

- Fix `roblox.social-formation`: an invitation, a consent or a completion that reaches a charter at or after its expiry refuses with `formation_expired` and refunds the fee in the same call. It records no invitation or founder seat and releases the completion's membership claims.

- Fix `roblox.social-formation`: the `founder_unavailable` refusal of `complete` names the founder in the new `founderUserId` field. `complete` releases exactly the claims it made, and founds the fellowship when the completion landed with a lost answer.

- Fix `roblox.social-formation`: a missing display name is reported as `name_unavailable`, for a consent and for an invited target in the realm.

- Fix `roblox.social-formation`: `start` cancels the charter and refunds when the fee mark is refused. A proposer can withdraw on a host that never saw the start, and a decline or withdrawal touches only the charter it answers.

- Fix `roblox.social-formation`: `settle` no longer commits the fee of a completed charter whose fellowship record it could neither read nor create. When it creates the record it confirms the founders and notifies.

- Fix `roblox.social-notes`: a sender without a display name is refused with `name_unavailable`, and the hidden projection carries `label`.

- Fix `roblox.social-whispers`: `close` forgets every view before it asks the host, closes channels in a fixed order, attempts every channel and raises the first host failure again.

- Fix `roblox.social-whispers`: when the host refuses a repeated `open` of an open pair, `open` closes the pair for both participants. A channel the host replaces with another name is closed. So is a pair whose participant left the realm while the host answered.

- Fix `roblox.messaging`: the bound transport reports a publication or subscription on an unavailable host through `warn` with `messaging_unavailable`, once per call. It still publishes and queues nothing.

- Freeze every module table under `core`, `kernel` and `roblox`, and the operation tables of the factories the migration notes list. A factory never freezes the configuration it was given. A new specification asserts that every module table is frozen.

- Fix `roblox.conversation-camera`: `create` declares its spring operations as read-only fields, so a frozen table of them passes the type checker.

- Fix the world example so one sender's overlapping requests cannot reorder that sender's chat lines. Its authority runs one request per sender at a time through `Transfer.exclusive` and answers an overlap with `busy`.

- Add examples for saved players, an instanced dungeon run, a casual lobby, client presentation and a data store bootstrap that runs over fake engine services. The world example admits requests through `remote-admission` and its host gains a `spawn` port. Every example is `examples/<name>/run.luau`; `tools/examples` and the loose movement specification moved there. Seven examples that printed nothing print one line on success.

- Add a runnable fragment to every area of the API reference. Each is a contiguous part of a file under `examples/snippets`, and the new `snippets` Gate producer runs every file, compares every fragment and proves that each fragment ran. It marks every statement that ends in a fragment, requires a known language on every fence and resolves each documented Gate command to a specification file and a case title.

- Move the generated signatures from `docs/api.md` to `docs/api-signatures.md`, open the API reference with its introduction and task table, and add task rows for professions, social, persistence, net, party runs and client presentation. The appendix lists each re-exported type on one line, omits private imports and prints the declaration of every exported value.

- Document shared time, stored formats and rolling releases, a data store bootstrap and what the package ships. One rule for a stored or compared time has one owner, the `Shared time` part of the API reference.

- Document the request limits a host owns. `core.market.book` counts only accepted operations and `roblox.social-whispers` `open` has no limiter, so the host limits attempts before both.

- Document Roblox distribution: the Rojo mapping of `kernel`, `core` and `roblox`, leaving out `src/checks`, and one require form for each context. The package now ships `examples`.

- Add sibling specifications for `core.persistence.record-store`, six `core.map` components, eight `core.professions` components, four `core.identity` components, `kernel.result` and six Roblox adapters.

- Add `core.social.group.subjectAllows(own, candidateUserId, memberUserIds)`: judge an invited user by their own relations alone. The fellowship and formation adapters use it at accept and consent, for members whose relations cannot be read.

- Split this changelog into one section per released version.

- Pin the development dependencies to Verify `v0.20.0`, Compose `v0.9.0` and Facet `v0.22.23`. The world example maps Facet's `vendor/compose` to the installed Compose with Facet's `compose_mount`.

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

- The family tables `core.chat`, `core.match`, `core.motion`, `core.net`, `core.persistence`, `core.progression` and `core.quest` and `kernel.codec` gain members, so their `API` types gain fields. A hand-written double typed as one of them needs the new fields.

#### Kernel, net and chat

- `net.rate_limit.tryConsume`, `consume` and `chat.channels.consume`: a clock earlier than the last refill, or not finite, moved the refill time, so the next call at the real time refilled the bucket. It now leaves the refill time alone. Nothing to do with a clock that only rises.

- The same three calls: a negative cost added tokens, and a NaN cost left the bucket with NaN tokens that admitted everything. Both are now refused with the bucket unchanged apart from the refill. Discard any stored bucket whose `tokens` is NaN or above its capacity.

- `chat.channels.allows`: a rule whose audience is not one of the six built-in checks was treated as `whisper`. It now allows nobody. Use one of the six, or declare your names with `audiences`.

- `chat.channels.trim`: a negative limit never returned. It now empties the list and returns the removed lines.

- `kernel.store.transactor` takes an optional third argument. Existing calls behave as before.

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

- `roblox.profile-sessions`: a `write` that returns `lost = true` now removes the session, disposes its owner and calls `lost`. Outcomes without the field behave as before.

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

- `session.Session`: the exported type gained the optional fields `verdict` and `reason`. A hand-written copy of the type needs both fields to match it under the type checker.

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

- `roblox.character-profile-admission` `admitter(ports)`: a `readProfile` or `createProfile` port that answers `record_foreign`, `record_invalid`, `envelope_unsupported`, `layout_failed`, `layout_invalid` or `layout_required` now gets that reason back as the admission reason. Before, admission answered `profile_read_failed`, `profile_create_failed` or `profile_collision`. Match the new reasons, or answer another reason from the port.

- `roblox.roster-lobby-assembly`: `Deleting.delete` and `Deleting.restore` are typed `Deletion.SubmitResult` and `Deletion.RestoreResult` instead of `unknown`. Nothing changes at run time, and code can now read the result fields directly.

- A game that saves a character's profile through `roblox.profile-store` under the key admission reads must pass the store's layout to `binding` and `assemble`. Without `layout`, both read a stored value as 0.41.2 did, except that a stored profile envelope refuses with `layout_required`.

#### Stored records

- No record that 0.41.2 stored changes shape, and every such record still loads. The stricter readers are the ones named above: a rate-limit bucket with NaN tokens and an infinite profession skill.

- Lockout, rotation, lobby and achievement records are new in this release, so 0.41.2 stored none. Their shapes freeze here. A lockout entry is `{ periodStart, resetsAt, runIds }`, and a rotation record is `{ period, resetsAt, accepted, completed, claimed }`. A lobby state carries `sequence`, a numeric check id and, after a `begin`, `beganAt`. Each module's `copy` refuses any other shape with a reason.

- The profile envelope and the indexed-write intent, index row and deletion marker are new stored values too. Each carries its `kind` and a `version` of 1, and a reader refuses any other version instead of guessing.

#### Examples, documents and tools

- `tools/examples/<name>.luau` is now `examples/<name>/run.luau`, and `examples/movement.verify.luau` is now `examples/movement/movement.verify.luau`. Update any command or require that names the old path.

- The `caravan`, `dungeon-patrol`, `guard-patrol`, `resident-route`, `skirmish`, `turns` and `wildlife-herd` examples print one line on success. A script that expected empty output sees that line.

- A host copied from `examples/world` must supply the new `spawn` port. The request handler now runs in a spawned thread, so the code that delivers a request no longer waits for the reply.

- In the same host, a request that arrives while an earlier one from the same sender is still waiting was run at once. It is now refused `busy`. To adopt that, wrap the request entry in `Transfer.exclusive` as `examples/world/server.luau` does.

- In the same host, an attack repeated during the first attack's contact observation used to be admitted while the first was answered `recovering`. Now the first is admitted and the repeat is answered `busy`.

- Links to `docs/api.md#signature-appendix`, or to a generated declaration heading, now belong to `docs/api-signatures.md`.

- A type that a family entry re-exports no longer has a heading of its own in the generated signatures. Link to the entry of the module that declares it.

- About 317 numbered heading anchors in `docs/api.md`, such as `#invariants-6`, moved to another number. Update links to them.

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
