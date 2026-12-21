# Changelog

Play follows [semantic versioning](https://semver.org). While the version is `0.x`, a minor
release may change a public contract.

## Unreleased

- Add `core.persistence.indexed_write`: write one record and up to a configured number of secondary index keys as one transaction over a kernel store port. `commit` records an intent, reserves the index keys, replaces the record only while it matches the expected value, frees cleared keys and reads the record back. A failed or lost write leaves the intent pending; the same `commit` or `repair` finishes it forward or back, a repeat of the latest transaction reports `replayed`, another owner's key refuses with `index_taken` and undoes every reservation, and an optional fence stops before the next write.

- Add `roblox.profile-store`: one assembly for saved profiles. `create` wires the session lock, profile sessions and profile transactions over one store port and returns `load`, `read`, `commit`, `save`, `release`, `drain` and `dispose`. `load` takes the lock, migrates and saves in one atomic write and returns the committed readback; a profile that cannot be read, migrated or decoded is never overwritten.

- Add `kernel.codec.migrations`: ordered upgrade steps from each stored `schemaVersion` to the next with a normalization hook at every version, returning the upgraded record with its source and target versions or a refusal with the step's reason.

- Add `core.chat.phrases` for preset quick phrases: the game supplies a bounded list with optional categories and allowed channels, and `admit` returns the listed phrase for a requested id and channel or refuses with `phrase_unknown`, `channel_not_allowed` or `rate_limited`. Phrases spend the same sender bucket as free text through `channels.consume`. `catalog` lists the phrases in the supplied order for a client menu.

- Add `core.match.lobby` for an unrated gathering place before a match: members join up to a capacity in join order, the host passes to the next member when they leave, and a host-opened ready check with a deadline launches a frozen roster once everyone accepts, with balanced deterministic teams when configured. A decline names the decliner, an expiry names the members who did not answer and clears their ready flags, a check id launches at most once, and `copy` decodes stored state. The game supplies the limits, the clock and what a launch starts.

- Add `core.motion.pose`: a compact pose-sync codec for showing other players' characters. `codec` takes the game's ordered gait names and action ids and packs gait, action, quantized action time, quantized facing yaw and a wrapping sequence number into a fixed five- or six-byte string. `decode` refuses any malformed, truncated, oversize or out-of-range value with a reason and never raises, `newer` drops stale and repeated poses across the sequence wrap, and `changed` lets a sender skip poses that quantize the same.

- Add `core.net.messages`: declare named messages once with a decoder, bounds, direction and cost; both ends encode and decode through the same registry, refuse unknown or misdirected messages with distinct reasons, and compare a fingerprint at connect.

- Add `core.progression.achievements` for counter-based achievements: `rules` takes a catalog of criteria with thresholds, optional points, prerequisites and a `hidden` flag. `record` adds to a counter once per receipt ID within a bounded receipt window and returns the achievements that event unlocked in catalog order; `set` raises an absolute stat and never lowers it. Counters stop at a configured maximum, unknown keys are refused or ignored by a flag, `project` returns UI rows with progress per criterion and masks hidden achievements until they unlock, `points` totals unlocked points, and `copy` admits stored records. An unknown prerequisite or a prerequisite cycle raises at configuration.

- Add `core.quest.lockout` for entry limits on instanced runs that reset on a schedule: `rules` takes activities with a limit of distinct runs per period, an optional party limit, and a fixed period or a calendar function. `admit` checks a roster in order and refuses with the reason, the first locked subject and the reset time; a subject that already holds the run re-enters without spending. `commit` and `release` return new records and are safe to replay, `copy` admits stored records, and `prune` drops elapsed periods.

- Add `core.quest.rotation` for daily, weekly or calendar quest rotations: `rules` takes a seed, a lockout schedule and pools with a count to offer per period. `offers` returns the period window and a selection that is the same on every server and does not repeat a pool's picks in the next period when the pool holds at least twice the count; the default hash is integer-exact and a `pick` hook replaces it. `roll`, `accept`, `complete` and `claim` return new per-period records, refuse quests that are not on offer, repeats and early or double claims with a reason, apply an optional completion cap, and report unclaimed completions when a period ends. `copy` admits stored records.

- Add `roblox.animator`: play `core.motion` gaits and one-shot actions through an animator with clips the game supplies. A gait change cross-fades once, an action clip follows the phase, position and speed from `motion.action`, tracks load lazily and are cached per clip, a missing clip or failed load is reported once and never retried, and `dispose` releases every track exactly once. Host operations supply load, play, stop, speed, time, length and destroy, so the adapter holds no clip catalog, rig or asset id and runs headless.

- Add `roblox.map`: diff each composed map sample against mounted markers, pan, player and waypoint so hosts receive only the changes, with a world-waypoint helper that reports arrival.

- Add `roblox.world-prompts`: pick one usable nearby interactable by range, facing, priority and distance with hysteresis, drive show/hide and press or hold input through host operations, and re-validate range on the server with `reach`.

- Add `core.motion.locomotion.advance`, the pure form of `settle`: it returns a new state with the gait shown and leaves the supplied state unchanged.

- Fix `core.net.rate-limit`: a clock that runs backwards, or is not finite, no longer moves the refill time, so replaying an earlier time cannot refill a spent bucket.

- Add examples for saved players, an instanced dungeon run, a casual lobby and client presentation. The world example admits requests through `remote-admission` and its host gains a `spawn` port. Every example is `examples/<name>/run.luau`; `tools/examples` and the loose movement specification moved there.

- Add a runnable fragment to every area of the API reference. Each is a contiguous part of a file under `examples/snippets`, and the new `snippets` Gate producer runs every file and compares every fragment.

- Move the generated signatures from `docs/api.md` to `docs/api-signatures.md`, open the API reference with its introduction and task table, and add task rows for professions, social, persistence, net, party runs and client presentation.

- Document Roblox distribution: the Rojo mapping of `kernel`, `core` and `roblox`, leaving out `src/checks`, and one require form for each context. The package now ships `examples`.

- Add sibling specifications for `core.persistence.record-store`, six `core.map` components, eight `core.professions` components, four `core.identity` components, `kernel.result` and six Roblox adapters.

- Split this changelog into one section per released version.

- Pin the development dependencies to Verify `v0.20.0`, Compose `v0.9.0` and Facet `v0.22.23`. The world example maps Facet's `vendor/compose` to the installed Compose with Facet's `compose_mount`.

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
