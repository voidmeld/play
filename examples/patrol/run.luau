--!strict

local Route = require("../../src/core/actors/route")
local Warband = require("../../src/core/actors/warband")
local path = Route.build({ { routes = { { points = { { x = 0, z = 0 }, { x = 50, z = 0 } } } } } })
local config: Warband.Config = {
	bands = {
		{
			id = "patrol",
			realm = "north",
			departDelaySec = 0,
			soldierMobId = "guard",
			captainMobId = "leader",
			path = path.path,
			length = path.length,
			stations = path.stations,
		},
	},
	fill = { battleTarget = 4, floor = 2, ceiling = 2, budget = 2, menderEvery = 0 },
	mend = { rangeStuds = 4, amount = 1, everySec = 2 },
	columns = 2,
	spacingStuds = 2,
	marchStudsPerSec = 5,
	returnStudsPerSec = 5,
	senseStuds = 10,
	lagStuds = 10,
	arriveStuds = 1,
	musterSec = 1,
	cadenceSec = 30,
	arrivalSortieSec = 1,
	homeWatchStuds = 10,
	arrivalClearStuds = 2,
	regroupSec = 1,
	corpseSec = 1,
	standDownSec = 10,
	contestPatienceSec = 5,
	riteScale = 1,
	riteMinMembers = 1,
	routFraction = 0.5,
	witnessSenseStuds = 4,
	engageReachFraction = 0.8,
	pairGapStuds = 1,
	huntersPerPlayer = 1,
}
local mobs: { [string]: Warband.Mob } = {}
local view: Warband.View = {
	people = { { id = "visitor", realm = "north", pos = { x = 0, z = 0 }, alive = true, protected = false } },
	mob = function(id)
		return mobs[id]
	end,
	stats = function()
		return { meleeRange = 3, meleeDamage = 2, meleeWindupSec = 0.4, attackEverySec = 1 }
	end,
	beacon = function()
		return nil
	end,
	spawn = function(id, _band, mobId, _realm, pos)
		mobs[id] = { id = id, mobId = mobId, pos = pos, hp = 10, maxHp = 10, targetActorId = "" }
	end,
	remove = function(id)
		mobs[id] = nil
	end,
	light = function() end,
	emit = function(line)
		print(line)
	end,
}
local states = Warband.initial(config)
Warband.advance(config, states, view, 0, 0.1, "strike")
local band = states.patrol
assert(band.phase == "muster" and #band.members == 2)
assert(mobs[band.members[1]].mobId == "leader" and mobs[band.members[2]].mobId == "guard")
