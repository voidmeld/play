# Inventory and equipment adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-inventory

Bind inventory reads, item mutation and receipt-backed reward bundles to an authoritative profile owner. Import
[roblox/inventory](../../src/roblox/inventory.luau) and construct it with `create(config)`.

[roblox-inventory.luau](../../examples/snippets/roblox-inventory.luau) begins with its requires:
```luau
local Inventory = require("@play/src/roblox/inventory")
local Stacks = require("@play/src/core/inventory/stacks")
```

Create the service over your profile owner's configuration, then mutate items and commit one receipt-backed reward bundle, as in [roblox-inventory.luau](../../examples/snippets/roblox-inventory.luau):
```luau
local inventory = Inventory.create(config)
assert(inventory.addItem(1, "ore", 3))
assert(inventory.getCount(peek, 1, "ore") == 5)
assert(inventory.removeItem(1, "ore", 1))
assert(not inventory.addItem(1, "key", 1))
local reward = { { id = "bar", count = 2 } }
assert(inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(not inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(inventory.hasItem(peek, 1, "bar", 2))
```

**State shape.** `Inventory` maps item identities to counts. `RewardItem` is `{ id, count }`. The generic
`Service<S,R,P>` uses the game's subject, readable handle and profile types. It keeps no profile schema or durable
store. The game supplies context identity, inventory projection, capacity, receipt reads and reward projection.

**Operations and host requirements.** `getItems`, `getCount` and `hasItem` accept the caller's reader, preserving
reactive reads. `addItem` and `removeItem` apply a guarded profile transform. `commitRewardTransaction` validates a
bundle and installs its inventory, rewards and receipt through one caller-provided projection.

Supply context/readable/peek/update operations; item admission, stack arithmetic and fit rules; profile inventory
read/write; receipt admission and reward projection; stack and receipt bounds. `update` must finish its transform before
returning. A true result means the final transform accepted; the profile owner controls durable saving. Projectors must
preserve their borrowed input.

Each transform rechecks its context and clears provisional acceptance when retried. Removal uses the inventory seen by
that transform. Reward bundles copy admitted item identities and counts before host work. The game owns catalogs,
profile shape, XP/currency policy, seasonal tracks, authority and native lifetime.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/inventory.verify.luau`

See the [signature appendix](../api-signatures.md#signature-appendix) for exact generic contracts.

**Invariants**
- A refused mutation preserves the profile and its receipts.
- New stacks respect capacity; existing stacks can grow in an overfull bag under supplied fit policy.
- The final transform's context and result govern acceptance after a retry.
- A reward bundle and its receipt are projected together; replay cannot apply twice.
- Returned bags are detached, and caller changes cannot rewrite an admitted reward bundle.

## roblox-equipment-queue

Serialize equipment application per owner across yielding work.

[roblox-equipment-queue.luau](../../examples/snippets/roblox-equipment-queue.luau) begins with its require:
```luau
local Queue = require("@play/src/roblox/equipment-queue")
```

Create the apply queue over your spawn, liveness and apply operations; a newer request for the same player fences off the one still in flight, as in [roblox-equipment-queue.luau](../../examples/snippets/roblox-equipment-queue.luau):
```luau
local queue = Queue.create({ spawn = spawn, active = active, current = current, perform = perform, warn = warn })
queue.request("player-1", "body-a")
queue.request("player-1", "body-b")
assert(queue.running("player-1") and queue.generation("player-1") == 2)

resume()
assert(#fences == 1 and fences[1] == false and #applied == 0)
resume()
assert(#fences == 2 and fences[2] == true and applied[1] == "body-b")
```

**State shape.** `Queue<P,C>` retains latest pending body and per-owner generation.

**Operations.** Signatures: [equipment-queue](../api-signatures.md#robloxequipment-queue).

**Required host operations.** Inject spawn, active/current body reads, perform and warn operations.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/equipment-queue.verify.luau --name "returns before stalled gear resolves and fences a stale request"`

**Invariants.** Pending requests coalesce. Generations fence stale completion. Invalidate/forget/dispose revoke owned
work. The module table and every `create(deps)` queue are frozen; the dependencies are not.

## roblox-equipment-rig

Scope construction attempts, join meshes and settle equipment slots.

[roblox-equipment-rig.luau](../../examples/snippets/roblox-equipment-rig.luau) begins with its require:
```luau
local Rig = require("@play/src/roblox/equipment-rig")
```

Bind the ownership lifetime and the bounded mesh cache to your host operations, roll back a refused attempt and settle a batch of slots, as in [roblox-equipment-rig.luau](../../examples/snippets/roblox-equipment-rig.luau):
```luau
local lifetime = Rig.lifetime(ownership, adopt, report)
local meshes = Rig.meshCache(cache, 2)
local mesh = lifetime.attempt(function(): string?
	return meshes.resolve("head", step, clock)
end)
assert(mesh == "mesh:head" and not meshes.isInFlight("head"))
local refused = lifetime.attempt(function(): string?
	assert(ownership.current()).resources = 3
	return nil
end)
assert(refused == nil and owners[2].resources == 0)
local applied, failures = Rig.applyBatch(batchHost, state, { "head", "back" }, {}, {}, {}, retiredOwners, retiredPieces)
assert(#applied == 1 and failures[1].reason == "slot_locked")
lifetime.disposeLoose()
```

**State shape.** `Ownership<O,C>` supplies lifetime/checkpoints; `MeshCache` and `BatchState` track bounded work and
per-slot settlement.

**Operations.** Signatures: [equipment-rig](../api-signatures.md#robloxequipment-rig).

`stale` is a unique table that each `lifetime` creates. `assertCurrent(fence)` raises it with `error(stale, 0)` when the
fence answers false. `afterExternal(fence, ok, value)` raises it when the fence answers false. A successful stale value
is adopted and disposed first. Catch the error with `pcall` and compare it with `stale` to tell stale work from a
failure.

**Required host operations.** Inject ownership run/create/dispose/checkpoint/rollback, native mesh/adopt operations,
recipes, fitting and reporting.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/equipment-rig.verify.luau --name "rolls back refused and throwing attempts without disposing the surrounding owner"`

**Invariants.** Refused or throwing attempts roll back. Stale external results are disposed. Slot settlement does not
dispose the surrounding owner.

## roblox-consumables

Coordinate durable item consumption before recovery dispatch.

[roblox-consumables.luau](../../examples/snippets/roblox-consumables.luau) begins with its requires:
```luau
local Consumables = require("@play/src/core/progression/consumables")
local Host = require("@play/src/roblox/consumables")
```

Create the service over your consumable rules, snapshot, profile-commit and begin/cancel operations; the item is spent durably before recovery starts, as in [roblox-consumables.luau](../../examples/snippets/roblox-consumables.luau):
```luau
local consumables = Host.create(dependencies)
local started, outcome = consumables.use("player-1", "food", 1)
assert(started and outcome == "rest_started" and bag.food == 1)
local replayed, stale = consumables.use("player-1", "food", 1)
assert(not replayed and stale == "stale_use" and bag.food == 1)
local status = consumables.status("player-1")
assert(status.cue == "resting" and status.hpRemaining == 20)
moving = true
consumables.enforce("player-1")
assert(cancelled == 1)
```

**State shape.** Pending uses retain receipt, character identity and interruption generation; `Status` reports
progress/refusal.

**Operations.** Signatures: [consumables](../api-signatures.md#robloxconsumables).

**Required host operations.** Inject snapshots, profile readiness, receipt reads, durable commits, begin/cancel commands
and time.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/consumables.verify.luau --name "starts recovery only after durable consumption and rejects replayed input"`

**Invariants.** No recovery starts before consumption commits. Uncertain writes retain identity.
Character/movement/control admission is checked again after yielding.
