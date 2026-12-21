--!strict

local Threat = require("@play/src/core/threat")
local rules = Threat.table.rules({ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 })
local state = Threat.table.empty()
state = rules.add(state, "actor-a", 100, true)
state = rules.add(state, "actor-b", 120, false)
assert(state.targetActorId == "actor-a")
state = rules.add(state, "actor-b", 11, false)
assert(state.targetActorId == "actor-b")
