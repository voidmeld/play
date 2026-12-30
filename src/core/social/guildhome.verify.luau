--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./guildhome")
local Tuned = require("./internal/specs/tuned")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local settings =
		{ maxIdLength = 128, maxLabelLength = 64, maxSlots = 16, realms = { north = true, south = true, east = true } }
	local GuildHomeCore = Module.guildhome(settings)

	local function zone(land: string, realmId: string)
		local courtyard = land .. ".village_courtyard"
		return {
			banners = {
				slots = { { id = land .. ".banner", hubId = courtyard, realmId = realmId, label = "Gate" } },
			},
			hubs = {
				hubs = {
					{ id = courtyard, tier = "primary" },
					{ id = land .. ".ruin_road_approach", tier = "secondary" },
				},
			},
			realmId = realmId,
		}
	end
	local ZONES = { zone("woodland", "north"), zone("marsh", "south"), zone("highland", "east") }

	local function primaryHubSlotRefusal(catalog: unknown, hubCatalog: typeof(ZONES[1].hubs)): string?
		local slots = GuildHomeCore.slots(catalog)
		if slots == nil then
			return "catalog_invalid"
		end
		local realms: { [string]: boolean } = {}
		for _, slot in slots do
			if realms[slot.realmId] then
				return "realm_duplicated"
			end
			realms[slot.realmId] = true
			local primary = false
			for _, hub in hubCatalog.hubs do
				if hub.id == slot.hubId and hub.tier == "primary" then
					primary = true
				end
			end
			if not primary then
				return "hub_not_primary"
			end
		end
		return nil
	end

	describe("GuildHomeCore authored banner slots", function()
		it("places exactly one home banner slot for each realm on its zone's primary hub", function()
			local seen: { [string]: string } = {}
			for _, zone in ZONES do
				expect((primaryHubSlotRefusal(zone.banners, zone.hubs))):toBeNil()
				local slot = GuildHomeCore.slotFor(zone.banners, zone.realmId)
				expect((slot ~= nil)):toBe(true)
				assert(slot ~= nil)
				expect(seen[slot.id]):toBeNil()
				seen[slot.id] = zone.realmId
			end
		end)

		it("offers no home slot to a realm whose hub is not in this zone", function()
			expect((GuildHomeCore.slotFor(ZONES[1].banners, "south"))):toBeNil()
			expect((GuildHomeCore.slotFor(ZONES[2].banners, "north"))):toBeNil()
			expect((GuildHomeCore.slotFor(ZONES[1].banners, "contested"))):toBeNil()
		end)

		it("refuses a slot bound to a secondary hub or an unknown field", function()
			local secondary = {
				slots = {
					{ id = "x.guild_banner", hubId = "woodland.ruin_road_approach", realmId = "north", label = "Road" },
				},
			}
			expect((primaryHubSlotRefusal(secondary, ZONES[1].hubs))):toBe("hub_not_primary")
			local extra = {
				slots = {
					{
						id = "x.guild_banner",
						hubId = "woodland.village_courtyard",
						realmId = "north",
						label = "Gate",
						power = 3,
					},
				},
			}
			expect((GuildHomeCore.slots(extra))):toBeNil()
			expect((GuildHomeCore.slotFor(extra, "north"))):toBeNil()
		end)

		it("refuses two slots for one realm in one zone", function()
			local doubled = {
				slots = {
					{ id = "a", hubId = "woodland.village_courtyard", realmId = "north", label = "A" },
					{ id = "b", hubId = "woodland.village_courtyard", realmId = "north", label = "B" },
				},
			}
			expect((primaryHubSlotRefusal(doubled, ZONES[1].hubs))):toBe("realm_duplicated")
		end)
	end)

	it("uses configured realm, slot, identifier and label bounds", function()
		local patches: { { [string]: unknown } } =
			{ { maxSlots = 0 }, { maxIdLength = 1 }, { maxLabelLength = 1 }, { realms = { other = true } } }
		for _, patch in patches do
			expect(Module.guildhome(Tuned(settings, patch)).slots(ZONES[1].banners)):toBeNil()
		end
	end)

	it("returns a frozen guild home rule set without freezing its configuration", function()
		expect(table.isfrozen(GuildHomeCore)):toBe(true)
		expect(table.isfrozen(settings)):toBe(false)
	end)
end
