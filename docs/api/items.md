# Items

[API reference](../api.md) · [Signatures](../api-signatures.md)

## inventory

Manage stack capacity, equipment exchanges and wear, plus replay-safe cargo [custody](../api.md#terms), drops, recovery and
delivery.

Configure stack, capacity and permanent-item policy. Check the room in the stack and the fit before adding, as in [inventory.luau](../../examples/snippets/inventory.luau):
```luau
local Inventory = require("@play/src/core/inventory")

local stacks = Inventory.stacks.stacks({
	maxStack = 20,
	baseCapacity = 2,
	permanentItems = { keepsake = true },
	bagBonus = { satchel = 1 },
})
local bag = { keepsake = 1, copper_ore = 18 }
local offered = 5
local room = stacks.MAX_STACK - (bag.copper_ore or 0)
local taken = math.min(offered, room)
local filled = stacks.addToBag(bag, "copper_ore", taken)
assert(stacks.fits(bag, filled, stacks.capacity()))
assert(taken == 2 and offered - taken == 3 and filled.copper_ore == 20 and bag.copper_ore == 18)
assert(stacks.addToBag(bag, "copper_ore", offered).copper_ore == 20)
```

`addToBag` clamps: it never raises a stack above `maxStack`, and it does not report what it left out. The last line
shows it. Offered 5 with room for 2, it returns a stack of 20 and the other 3 are gone. So compare the count with the
room first, add only what fits, and keep or refuse the rest in the game. `addToBag` does not check bag capacity either.
Call `fits(before, after, capacity(bagItem))` before installing its result. `fits` is true when the new bag is within
the limit or uses no more entries than the old one. Permanent items use no entry. `addToBag` returns an unchanged copy
for a count that is not a whole number of at least 1, and raises for a permanent item. `removeFromBag` returns the same
bag and false when the item is permanent, the count is invalid or the bag holds too few. Every plan leaves its input bag
intact.

**State shape.** `Inventory` maps item IDs to counts; `Holdings` adds equipment/bank views. Cargo `State` contains
claims, drops, extraction and delivery history. Equipment `Wear` tracks accumulated use per equipped slot and per-copy
wear lists in bag and bank. Equipment plans return new inventory/slot maps, displacement and refusal information without
installing state.

**Operations.** Signatures: [cargo](../api-signatures.md#coreinventorycargo),
[stacks](../api-signatures.md#coreinventorystacks).
- [equipment](../api-signatures.md#coreinventoryequipment): `equipment` configures wear normalization/copy transfers, breakage, repair quotes/plans and equip/unequip exchanges.

**Required host operations.** Supply stack/capacity/permanent-item policy and cargo identity, quantity, timestamp and
ledger bounds. The game persists inventory and settles emitted credit. Cargo drop times and expiries are stored, so
supply wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). Equipment additionally needs
stack operations/limits and eligibility/slot policy. Supply item lookup with durability bounds, contact/damage wear and
repair cost. `repairWear` checks the current quote and funds, then returns new wear and the exact debit; the game owns
profile currency fields and atomic installation. Keep item catalogs, class/proficiency rules, currency display, balance,
bindings and native rig application local.

**Runnable example.** `lute run tools/gate.luau --file src/core/inventory/cargo.verify.luau --name "hands off a dropped claim once and deposits it with replay-safe credit"`

Run the [equipment fixture](../../src/core/inventory/equipment.verify.luau) with:
```sh
lute run tools/gate.luau --file src/core/inventory/equipment.verify.luau
```

**Invariants.** A stack never passes `maxStack`; `addToBag` clamps to it. Capacity holds only when the caller checks
`fits`. Bound/worn/permanent rules are explicit. A claim has one custodian and cannot be deposited twice. The `stacks`
module table and every `stacks(config)` result are frozen; the configuration is not. The
[cargo regression suite](../../src/core/inventory/cargo.verify.luau) covers malformed commands, caller clocks that run
backwards, conflicting identities, terminal carry replays, exact-deadline recovery and loss, and conservation across
death, disconnect, teleport and extraction. Delivery receipts retain their original settlement time and deterministic
per-material credit identities when replayed. Saved records with torn claim/drop membership, missing deliveries,
inconsistent totals or contradictory recovery fail closed; valid projections are detached and immutable. Settled
transient losses can be retired. Wear follows a particular copy through equipment, bag and bank operations. Plans
preserve their input maps. Broken items contribute no active equipment. A changed quote or insufficient funds cannot
produce a repair.

## loot

Draw configured loot and settle party need/greed/pass choices.

[loot.luau](../../examples/snippets/loot.luau) begins with its require:
```luau
local Loot = require("@play/src/core/loot")
```

Roll a deterministic drop with its receipt, open a party decision on it and settle the declared choices at the deadline, as in [loot.luau](../../examples/snippets/loot.luau):
```luau
local roll = Loot.roll.roll({ receiptPrefix = "loot:" })
local drop = assert(roll.dropFor(tables, "mob-a", "player-1", 7))
local receipt = roll.receiptFor(drop, "mob-a", "player-1", 7)
local decisions = Loot.decision.decision({ windowSeconds = 30 })
local opened = assert(decisions.open(receipt, drop.itemId, seats, 100, 0))
local needed = assert(decisions.declare(opened, "player-1", "need", 101))
local _, refusal = decisions.declare(needed, "player-2", "need", 102)
assert(refusal == "need_not_legal")
local settled = assert(decisions.settle(needed, opened.deadline))
local result = assert(settled.result)
assert(result.winner == "player-1" and result.by == "need")
```

**State shape.** Roll tables produce `Drop` values with receipt identity. A party `Decision` holds seats, choices, fixed
deadline and saved `Result`.

**Operations.** Signatures: [decision](../api-signatures.md#corelootdecision), [roll](../api-signatures.md#corelootroll).

`roll(config)` takes `receiptPrefix`. A receipt ID is the prefix, an `epoch:<n>:` marker when an epoch is given, then
`tableId:mobId:actorId:tick`. It ends with `:p<n>` for each pick after the first. End the prefix with your own
delimiter, such as `:`. `roll(config)` raises when the prefix contains `epoch:`. Such an ID could be read as carrying an
epoch. The prefix and the separator are read once, at configuration.

**Required host operations.** Supply authored tables, the receipt prefix and separator, the decision window, the party
cursor and party eligibility. The host selects recipients and persists grants. Neither component takes a random sample.
A drop is a hash of the table, mob, actor and tick. A contested roll is a hash of the decision ID and the user ID. A
stored decision keeps its deadline, so its `now` must be wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/loot/decision.verify.luau --name "closes thirty seconds after it opens"`

**Invariants.** Choice deadlines are fixed. Each seat chooses once under the configured decision rules. The saved result
is reused; all-pass fallback advances the configured party cursor.

## craft

Validate and project recipe definitions into immutable material requirements.

Build a catalog from your source and rung rules, then project an authored row into a frozen recipe, as in [craft.luau](../../examples/snippets/craft.luau):
```luau
local Craft = require("@play/src/core/craft")

local catalog = Craft.recipes.catalog({
	sources = { common = true, contested = true },
	rungs = {
		basic = { contested = { max = 0 } },
		advanced = { contested = { min = 1 } },
	},
})
local authored = {
	id = "recipe.copper_blade",
	rung = "basic",
	outputItemId = "item.copper_blade",
	inputs = { { materialId = "copper_ore", source = "common", quantity = 2 } },
}
local recipe = assert(catalog.projectRecipe(authored))
assert(recipe.inputs[1].quantity == 2 and table.isfrozen(recipe.inputs))
```

**State shape.** `Recipe` contains material stacks and output; `Catalog` holds projected definitions under
caller-provided source rules.

**Operations.** Signatures: [recipes](../api-signatures.md#corecraftrecipes).

**Required host operations.** Supply authored rows, source classification, identifiers and bounds. Inventory spending,
stations and durable grants belong to the game.

**Runnable example.** `lute run tools/gate.luau --file src/core/craft/recipes.verify.luau --name "projects a frozen recipe and rejects malformed authored rows"`

**Invariants.** Malformed rows refuse. Accepted recipes are detached and frozen. Material requirements come from game
data. The `recipes` module table and every `catalog(config)` result are frozen; the configuration is not.

## bank

Move items between carried inventory and a vault with bounded receipt replay.

[bank.luau](../../examples/snippets/bank.luau) begins with its require:
```luau
local Bank = require("@play/src/core/bank")
```

Build the vault over your profile callbacks, then apply a deposit, replay its receipt and read each refusal, as in [bank.luau](../../examples/snippets/bank.luau):
```luau
local vault = Bank.vault.vault(settings)
local carried: Profile = { inventory = { copper_ore = 3, keepsake = 1 }, bank = vault.default(), bagSlots = 2 }
local deposit = { kind = "deposit", itemId = "copper_ore", count = 2, bankerId = "banker-a", requestId = "request-1" }
local stored = assert(vault.apply(carried, deposit))
assert(stored.inventory.copper_ore == 1 and stored.bank.items.copper_ore == 2)
assert(vault.apply(stored, deposit) == stored)
local changed = { kind = "deposit", itemId = "copper_ore", count = 1, bankerId = "banker-a", requestId = "request-1" }
assert(select(2, vault.apply(stored, changed)) == "request_conflict")
local keepsake = { kind = "deposit", itemId = "keepsake", count = 1, bankerId = "banker-a", requestId = "request-2" }
assert(select(2, vault.apply(stored, keepsake)) == "item_permanent")
```

**State shape.** `State = { items, receipts, receiptOrder }`; requests identify direction, item, count, banker and
receipt.

**Operations.** Signatures: [vault](../api-signatures.md#corebankvault).

**Required host operations.** Supply profile read/write, permanent-item admission, capacity/fit and transfer callbacks.
Persist inventory and vault together.

**Runnable example.** `lute run tools/gate.luau --file src/core/bank/vault.verify.luau --name "refuses permanent carried items without moving or duplicating them"`

**Invariants.** A refused transfer moves nothing. Receipt replay cannot move an item twice. Permanent items remain
carried. A count is a whole number from one to `maxStack`. With `maxStack = math.huge`, a stored or requested count of
`math.huge` is accepted. The `vault` module table and every `vault(config)` result are frozen; the configuration is not.
