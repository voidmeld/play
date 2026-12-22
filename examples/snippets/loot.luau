--!strict

local Loot = require("@play/src/core/loot")

local tables = {
	{ id = "table-a", mobIds = { "mob-a" }, rolls = { { itemId = "helm", weight = 1, minCount = 1, maxCount = 1 } } },
}
local seats = { { userId = "player-1", needLegal = true }, { userId = "player-2", needLegal = false } }

local roll = Loot.roll.roll({ receiptPrefix = "loot", receiptSeparator = ":" })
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

assert(drop.tableId == "table-a" and drop.itemId == "helm" and drop.count == 1)
assert(receipt == "loot:table-a:mob-a:player-1:7")
assert(roll.receiptFor(drop, "mob-a", "player-1", 7, 2, 3) == "loot:epoch:2:table-a:mob-a:player-1:7:p3")
assert(not pcall(Loot.roll.roll, { receiptPrefix = "epoch", receiptSeparator = ":" }))
assert(receipt ~= roll.receiptFor(drop, "mob-a", "player-1", 8))
assert(roll.dropFor(tables, "mob-b", "player-1", 7) == nil)
assert(opened.deadline == 130 and next(opened.declarations) == nil and needed.result == nil)
assert(select(2, decisions.settle(needed, 129)) == "not_due")
assert(select(2, decisions.settle(settled, 131)) == "settled")
local passed = assert(decisions.settle(opened, 130))
local fallback = assert(passed.result)
assert(fallback.by == "round_robin" and fallback.winner == "player-1" and fallback.cursorAfter == 1)
