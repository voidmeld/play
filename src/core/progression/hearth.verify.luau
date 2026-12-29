--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./hearth")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local Core = Module.hearth({
	cooldownSec = 600,
	bindRange = 12,
	homeZones = { team = "zone_a" },
	destinations = {
		zone_a = { { npcId = "keeper_a", name = "First" }, { npcId = "keeper_b", name = "Second" } },
		zone_b = { { npcId = "keeper_c", name = "Third" }, { npcId = "keeper_d", name = "Fourth" } },
		zone_c = { { npcId = "keeper_e", name = "Fifth" }, { npcId = "keeper_f", name = "Sixth" } },
	},
})
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("bind and hearth law", function()
		it("keeps the saved keeper and its configured destination name", function()
			local destination = assert(Core.destination("zone_b", "keeper_d"))
			Spec.is(destination.npcId, "keeper_d", destination.name, "Fourth")
			local saved = { bind = { zoneId = "zone_b", npcId = "keeper_d" }, hearthReadyAt = 50 }
			local restored = Core.normalize(saved)
			expect(restored.bind):toEqual(saved.bind)
			expect(restored.hearthReadyAt):toBe(50)
		end)

		it("preserves both keeper identities through normalization and hearth", function()
			for _, zoneId in { "zone_a", "zone_b", "zone_c" } do
				local primary = assert(Core.destination(zoneId))
				local secondaryId = if zoneId == "zone_a"
					then "keeper_b"
					elseif zoneId == "zone_b" then "keeper_d"
					else "keeper_f"
				for _, npcId in { primary.npcId, secondaryId } do
					local saved = { bind = { zoneId = zoneId, npcId = npcId }, hearthReadyAt = 17 }
					expect(Core.normalize(saved).bind):toEqual(saved.bind)
					expect(Core.normalize(saved).hearthReadyAt):toBe(17)
					local arrived = assert(Core.hearth(saved, 18, true, false))
					expect(arrived.bind):toEqual(saved.bind)
					expect((Core.bind(saved, zoneId, npcId, 2, true)) ~= nil):toBe(true)
				end
			end
			Spec.is(Core.destination("zone_b", "missing"), nil, Core.bind(nil, "zone_b", nil, 1, true), nil)
			expect(Core.normalize({ bind = { zoneId = "zone_b", npcId = "missing" } }).bind):toBeNil()
		end)

		it("sets an authored keeper, returns once, enforces cooldown and refuses combat", function()
			expect(Core.normalize(nil).bind):toBeNil()
			local bound, bindReason = Core.bind(nil, "zone_a", "keeper_a", 8, true)
			Spec.is(bindReason, nil, assert(bound).bind.zoneId, "zone_a")
			expect((Core.bind(bound, "zone_a", "keeper_a", 20, true))):toBeNil()
			expect((Core.bind(bound, "zone_b", "keeper_a", 2, true))):toBeNil()
			local blocked, combatReason = Core.hearth(bound, 100, true, true)
			Spec.is(blocked, nil, combatReason, "in_combat")
			local used, useReason = Core.hearth(bound, 100, true, false)
			expect(useReason):toBeNil()
			expect(assert(used).bind):toEqual(assert(bound).bind)
			expect(assert(used).returningTo):toEqual(assert(bound).bind)
			local pending, pendingReason = Core.hearth(used, 101, true, false)
			Spec.is(pending, nil, pendingReason, "return_pending")
			local arrived = Core.arrived(used)
			local cooldown, cooldownReason = Core.hearth(arrived, 101, true, false)
			Spec.is(cooldown, nil, cooldownReason, "cooldown")
			expect((Core.hearth(arrived, 100 + Core.HEARTH_COOLDOWN_SEC, true, false)) ~= nil):toBe(true)
		end)

		it("preserves one exact pending destination through rejoin and rejects a substituted return", function()
			local bound = assert(Core.bind(nil, "zone_b", "keeper_d", 3, true))
			local used = assert(Core.hearth(bound, 1000, true, false))
			local rejoined = Core.normalize(used)
			expect(rejoined.returningTo):toEqual(bound.bind)
			expect(rejoined.hearthReadyAt):toBe(1600)
			local substituted = table.clone(used)
			substituted.returningTo = { zoneId = "zone_a", npcId = "keeper_a" }
			Spec.is(pcall(Core.normalize, substituted), false, Core.arrived(rejoined).returningTo, nil)
			expect(Core.arrived(rejoined).hearthReadyAt):toBe(1600)
		end)
	end)
	it("uses supplied destinations, home mappings, reach and cooldown", function()
		local law = Module.hearth({
			cooldownSec = 9,
			bindRange = 2,
			homeZones = { team = "place" },
			destinations = { place = { { npcId = "keeper", name = "Home" } } },
		})
		Spec.is(law.homeZone("team"), "place", law.homeZone("other"), nil)
		Spec.is(assert(law.destination("place")).name, "Home", law.bind(nil, "place", "keeper", 3, true), nil)
		local bound = assert(law.bind(nil, "place", "keeper", 2, true))
		local used = assert(law.hearth(bound, 10, true, false))
		Spec.is(used.hearthReadyAt, 19, (law.hearth(law.arrived(used), 19, true, false)) ~= nil, true)
	end)
end
