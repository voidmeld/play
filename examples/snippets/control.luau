--!strict

local Control = require("@play/src/core/control")

local rules = Control.diminishing.rules({
	resetSec = 18,
	multipliers = { 1, 0.5, 0.25, 0 },
	categories = {
		stun = { family = "hard", durationCapSec = 6, immunityPrice = 0, immunityMinSec = 0, immunityMaxSec = 0 },
	},
})
local fresh = Control.diminishing.empty()
local first = rules.apply(fresh, "stun", 8, 100)
assert(first.step == "full" and first.grantedSec == 6)
local second = rules.apply(first.dr, "stun", 4, 105)
assert(second.step == "reduced" and second.grantedSec == 2 and second.dr.stun.windowExpiry == 118)
local third = rules.apply(second.dr, "stun", 4, 110)
local fourth = rules.apply(third.dr, "stun", 4, 117)
assert(third.grantedSec == 1 and fourth.immune and fourth.grantedSec == 0)
local reset = rules.apply(fourth.dr, "stun", 4, 118)
assert(reset.step == "full" and reset.grantedSec == 4 and reset.dr.stun.windowExpiry == 136)

assert(next(fresh) == nil and first.dr.stun.count == 1 and second.dr.stun.count == 2)
local unknown = rules.apply(first.dr, "sleep", 4, 100)
assert(unknown.immune and unknown.dr.stun.count == 1 and unknown.dr ~= first.dr)
local copy = Control.diminishing.clone(first.dr)
assert(copy ~= first.dr and copy.stun ~= first.dr.stun and copy.stun.windowExpiry == 118)
local guarded = Control.diminishing.rules({
	resetSec = 18,
	multipliers = { 1 },
	categories = {
		root = { family = "soft", durationCapSec = 10, immunityPrice = 2, immunityMinSec = 1, immunityMaxSec = 6 },
	},
})
local rooted = guarded.apply(Control.diminishing.empty(), "root", 2, 0)
assert(rooted.grantedSec == 2 and rooted.dr.soft.windowExpiry == 4)
assert(guarded.apply(rooted.dr, "root", 2, 3).immune and not guarded.apply(rooted.dr, "root", 2, 4).immune)
