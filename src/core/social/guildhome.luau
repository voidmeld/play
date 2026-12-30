--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("./shape")
local Value = require("../../kernel/value")

export type Slot = { id: string, hubId: string, realmId: string, label: string }
export type Config = { maxIdLength: number, maxLabelLength: number, maxSlots: number, realms: { [string]: boolean } }

local SLOT_FIELDS = Fields.set("id", "hubId", "realmId", "label")

local Homes = {}

function Homes.guildhome(config: Config)
	local Core = {}
	function Core.slots(catalog: unknown): { Slot }?
		return Shape.freezeDeep(Read.from(Value.raw(catalog), function(raw): { Slot }
			local seen: { [string]: boolean } = {}
			return Read.records(raw.slots, config.maxSlots, SLOT_FIELDS, function(row): Slot
				local id = Read.need(Value.opaque(row.id, config.maxIdLength))
				Read.check(not seen[id])
				seen[id] = true
				return {
					id = id,
					hubId = Read.need(Value.opaque(row.hubId, config.maxIdLength)),
					realmId = Read.need(Read.known(config.realms, row.realmId)),
					label = Read.need(Value.opaque(row.label, config.maxLabelLength)),
				}
			end)
		end))
	end
	function Core.slotFor(catalog: unknown, realmId: unknown): Slot?
		for _, slot in Core.slots(catalog) or {} do
			if slot.realmId == realmId then
				return slot
			end
		end
		return nil
	end
	return table.freeze(Core)
end

return table.freeze(Homes)
