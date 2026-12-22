--!strict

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
local burn: Effects.TimedApplication = { durationSec = 6, tickInSec = 2 }
local burning, ticks = timed.advanceTicks(timed.application(nil, burn), 5, 2, 1e-6)
assert(ticks == 2 and burning.remainingSec == 1 and burning.tickInSec == 1)
local ended, last = timed.advanceTicks(burning, 5, 2, 1e-6)
assert(last == 1 and timed.expired(ended, 1e-6))
local after, none = timed.advanceTicks(ended, 5, 2, 1e-6)
assert(none == 0 and after.tickInSec == ended.tickInSec)

assert(applied.remainingSec == 6 and ticking.totalSec == 6)
local reset = timed.refresh(ticking, 3, "reset")
assert(reset.remainingSec == 3 and reset.totalSec == 3)
assert(timed.refresh(ticking, 3, "keep").remainingSec == 4)
local remaining, tick = timed.advanceTimes(1, nil, 5)
assert(remaining == 0 and tick == nil)
local rearmed, due = timed.advanceTicks(ticking, 0, 2)
assert(due == 1 and rearmed.tickInSec == 2 and rearmed.remainingSec == 4 and ticking.tickInSec == 0)
type Aura = { id: string, magic: boolean }
local auras: { Aura } = { { id = "a", magic = false }, { id = "b", magic = true }, { id = "c", magic = true } }
local kept, removed = timed.dispelFirst(auras, function(aura: Aura): boolean
	return aura.magic
end, table.clone)
assert(removed ~= nil and removed.id == "b" and #kept == 2 and kept[2].id == "c" and kept[1] ~= auras[1])
assert(#auras == 3 and timed.count({ a = applied }, { b = true, c = true }) == 3)
assert(timed.remainingFraction(110, 20, 100) == 0.5 and timed.remainingFraction(110, 0, 100) == 0)
assert(timed.remainingSec(110, 104) == 6 and timed.remainingSec(110, 120) == 0)
