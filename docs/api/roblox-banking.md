# Bank adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-bank

Admit authenticated personal-bank transfers and commit them with a durable profile receipt. Import
[roblox/bank](../../src/roblox/bank.luau), call `configure(config)`, then `create(dependencies)`, or `hub(dependencies)`
for a per-viewer banker panel over the same host.

[roblox-bank.luau](../../examples/snippets/roblox-bank.luau) begins with its requires:
```luau
local Bank = require("@play/src/roblox/bank")
local Transfer = require("@play/src/roblox/profile-transfer")
local Vault = require("@play/src/core/bank/vault")
```

Configure the bank with your vault rules and profile commit, create it over your session, position and banker lookups, then admit transfer requests, as in [roblox-bank.luau](../../examples/snippets/roblox-bank.luau):
```luau
local host = Bank.configure(config)
local bank = assert(host.create(dependencies))
local saved = bank.intent(player, deposit("request-1", "copper_ore"))
assert(saved.ok and saved.outcome == "committed" and assert(saved.bank).items.copper_ore == 1)
local replayed = bank.intent(player, deposit("request-1", "copper_ore"))
assert(replayed.ok and replayed.outcome == "replayed" and store.value.inventory.copper_ore == 2)
local forged = bank.intent({ UserId = 1 }, deposit("request-2", "copper_ore"))
assert(not forged.ok and forged.reason == "actor_or_rate_invalid")
local bound = bank.intent(player, deposit("request-3", "soulbound_key"))
assert(not bound.ok and bound.reason == "item_bound")
```

**State shape.** `Result` reports acceptance, durability uncertainty, refusal and the read-back vault state. `Location`
and `Banker` describe place identity, finite position and banker availability. The host stores only per-subject
exclusion and rate windows. Vault items/receipts stay in the profile.

**Operations and host requirements.** `intent` decodes a configured vault request, verifies the active subject, context,
banker proximity and item policy, then commits the transfer. `forget` releases rate state. `reachable` exposes the same
place/distance admission used by the coordinator.

Configure vault operations, profile read/commit, vault projection, transaction namespace and numeric limits. The commit
must atomically record its transaction with the effect, replay without applying twice and return actual durability.
Dependencies provide the authoritative subject/context/profile, positions, banker lookup, item authorization, optional
identity decoding and elapsed-time clock. Keep catalogs, banker placement, profile shape, item-binding policy and remote
lifetime in the game.

`hub(dependencies)` returns `projection`, `intent` and `forget` for a banker panel. `banker()` names the `Site` (id,
label, place) serving the current place and `bankerPositionFor(id)` locates it; the hub builds the banker from both, so
a request for any other banker is unreachable. `itemFor` labels and categorizes stacks, `bankable` excludes items that
never enter the bank, `carried` reads the bag and `slotCap` reports capacity. `projection(userId)` lists every labelled
carried or stored stack with reach, slot use, a server-issued request token, the transfer still pending after an
uncertain save and the latest reply. `intent` accepts only the current token; a success issues a new one. An uncertain
save keeps the exact request pending, refusing any different transfer as `request_conflict` until the same request
replays. `owns(profile, context)` and `sameSession(left, right)` fence the panel to one character session: a departure,
another character or a replacement session drops the token, pending transfer and reply, and feedback from a save that
completes after the session changed is discarded.

**Runnable example**
```sh
lute run tools/gate.luau --file src/roblox/bank.verify.luau
lute run tools/gate.luau --file src/roblox/bank-hub.verify.luau
```

It restarts the server between deposits and withdrawals and keeps the exact pending transfer through refused and
ambiguous saves.

**Invariants**
- A subject must be the current authenticated instance for its identity.
- Bankers must be enabled and reachable in the same place.
- Item authorization is checked before admission and again inside the profile effect.
- A transfer is successful only after durable commit and receipt readback.
- Lost durability remains pending; replay cannot duplicate the transfer.
- A hub token, pending transfer or reply never crosses into another character or session.

## roblox-guild-bank

Settle authoritative profile inventory against a shared guild bank with durable holds and receipts. Import
[roblox/guild-bank](../../src/roblox/guild-bank.luau), configure profile/ledger projections and limits, then call
`mount(dependencies)`. Call `bankLedger(core, dependencies)` to bind each guild's bank to one atomic store.

[roblox-guild-bank.luau](../../examples/snippets/roblox-guild-bank.luau) begins with its requires:
```luau
local Banks = require("@play/src/core/social/guildbank")
local GuildBank = require("@play/src/roblox/guild-bank")
local Ledgers = require("@play/src/core/social/guildledger")
local Scene = require("../../tools/fixtures/persistence/store")
```

Bind the shared bank to one atomic store, configure the host with your profile projections and mount it over your profile and membership ports, as in [roblox-guild-bank.luau](../../examples/snippets/roblox-guild-bank.luau):
```luau
local bank = assert(GuildBank.bankLedger(bankRules, { store = scene.store, keyFor = keyFor, clock = clock }))
local guildBank = assert(GuildBank.configure(config).mount({
	bank = bank,
	materials = { { id = "copper_ore", label = "Copper ore" } },
	profileFor = profileFor,
	membershipFor = membershipFor,
	clock = clock,
	newOpId = newOpId,
}))
local deposited = guildBank.deposit(1, "copper_ore", 6)
assert(deposited.ok and profiles[1].inventory.copper_ore == 2)
local withdrawn = guildBank.withdraw(2, "copper_ore", 3)
assert(withdrawn.ok and profiles[2].inventory.copper_ore == 3)
local over = guildBank.withdraw(2, "copper_ore", 3)
assert(not over.ok and over.reason == "withdrawal_limit")
```

**State shape.** The shared bank owns stock, withdrawals, receipt credits, operation fences and logs. Profiles own
pending deposit holds and unacknowledged receipt identities. The profile type is generic. The host retains per-subject
exclusion, recovery admission and cached bank projections.

**Operations and host requirements.** `join` reconciles pending holds and receipt acknowledgments before admitting
transfers. `deposit` saves a profile debit before the bank mutation. `withdraw` verifies room, applies the shared bank
decision, saves receipt credits and acknowledges them. `refresh`, `projection` and `forget` manage recovery and server
views.

Configure ledger transitions, profile copy/inventory/ledger/capacity projections, receipt selection,
stack/transfer/display limits and matching recovery/receipt retention. Dependencies supply bank read/atomic-apply ports,
material labels, current/fresh membership, profile read/update/save, clock and unique operation identities. Profile
transforms must complete before returning and may retry. Holds and receipts store the clock's value for retention.
Give this host wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). The final callback acceptance
governs saving; a missing callback cannot authorize a bank write. Store replies must describe committed readback and
distinguish uncertainty from definitive refusal. Keep catalogs, profile schema, storage scope, role policy, session
authority and native UI in the game.

`bankLedger(core, dependencies)` returns a `Bank` keeping one bank per fellowship under `keyFor(fellowshipId)` in the
supplied atomic `Store`. `core` is the configured guild bank (`emptyState`, `projectState`, `apply`). Exact replays
answer without writing, bank refusals are definitive, any storage failure is ambiguous, and an unreadable stored bank
refuses as `bank_invalid`.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/guild-bank.verify.luau`

See also the [durability fixture](../../src/roblox/guild-bank-durability.verify.luau).

**Invariants**
- A durable profile debit precedes a deposit mutation on the shared bank.
- An uncertain deposit stays held until a known/voided operation fence settles it.
- Receipt credits are saved before acknowledgment and cannot be claimed twice.
- Missing bank state never authorizes clearing profile acknowledgment evidence.
- Final transform acceptance controls saving after retries.
- Holds beyond retention remain for audit; stale receipts expire only under current membership policy.
