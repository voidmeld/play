--!strict
--!native

local Exchange = require("./exchange")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type Record<K> = {
	tradeId: string,
	players: { number },
	offers: { [K]: Exchange.Offer },
	characters: { [K]: string },
	revision: number,
	expiresAt: number,
	phase: "prepared" | "committed" | "resolved" | "cancelled",
	grants: { [K]: boolean? },
}
export type Projected = Record<number>
export type Wire = Record<string>
export type Pointer = { tradeId: string, receipt: Wire }
export type Config = {
	offer: (unknown) -> Exchange.Offer?,
	tradeIdLimit: number,
	characterIdLimit: number,
	maxUserId: number,
	maxRevision: number,
	maxTimestamp: number,
	maxPointers: number,
}

local PHASES: { [string]: "prepared" | "committed" | "resolved" | "cancelled" } =
	{ prepared = "prepared", committed = "committed", resolved = "resolved", cancelled = "cancelled" }
local RECORD_FIELDS =
	Fields.set("tradeId", "players", "offers", "characters", "revision", "expiresAt", "phase", "grants")
local POINTER_FIELDS = Fields.set("tradeId", "receipt")

local need, check = Read.need, Read.check

local Receipts = {}

function Receipts.receipts(config: Config)
	local Receipt = {}
	function Receipt.project(value: unknown): Projected?
		return Read.from(Value.record(value, RECORD_FIELDS), function(raw): Projected
			local players = need(Value.dense(raw.players, 2, false))
			check(#players == 2 and players[1] ~= players[2])
			local record: Projected = {
				tradeId = need(Value.identifier(raw.tradeId, config.tradeIdLimit)),
				players = {},
				offers = {},
				characters = {},
				revision = need(Value.whole(raw.revision, 0, config.maxRevision)),
				expiresAt = need(Value.whole(raw.expiresAt, 1, config.maxTimestamp)),
				phase = need(Read.lookup(PHASES, raw.phase)),
				grants = {},
			}
			local offers, characters = need(Value.raw(raw.offers)), need(Value.raw(raw.characters))
			local grants = need(Value.raw(raw.grants))
			local allowed: { [unknown]: boolean } = {}
			for index, candidate in players do
				local userId = need(Value.whole(candidate, 1, config.maxUserId))
				local key = tostring(userId)
				record.players[index] = userId
				allowed[key], allowed[userId] = true, true
				for _, map in { offers, characters, grants } do
					check(map[key] == nil or map[userId] == nil)
				end
				local offer = config.offer(offers[key] or offers[userId])
				local grant = if grants[key] ~= nil then grants[key] else grants[userId]
				check(grant == nil or grant == true)
				record.offers[userId] = need(offer)
				record.characters[userId] =
					need(Value.opaque(characters[key] or characters[userId], config.characterIdLimit))
				record.grants[userId] = if grant == true then true else nil
			end
			for _, map in { offers, characters, grants } do
				for key in map do
					check(allowed[key] == true)
				end
			end
			return record
		end)
	end

	function Receipt.wire(raw: unknown): Wire?
		local value = Receipt.project(raw)
		if value == nil then
			return nil
		end
		local wire: Wire = {
			tradeId = value.tradeId,
			players = value.players,
			offers = {},
			characters = {},
			revision = value.revision,
			expiresAt = value.expiresAt,
			phase = value.phase,
			grants = {},
		}
		for _, userId in value.players do
			local key = tostring(userId)
			wire.offers[key], wire.characters[key], wire.grants[key] =
				value.offers[userId], value.characters[userId], value.grants[userId]
		end
		return wire
	end

	function Receipt.pointers(value: unknown): { [string]: Pointer }?
		if value == nil then
			return {}
		end
		return Read.from(
			if Value.hasMetatable(value) then nil else Value.raw(value),
			function(raw): { [string]: Pointer }
				local out: { [string]: Pointer } = {}
				local count = 0
				for key, entry in raw do
					count += 1
					local pointer = need(Value.record(entry, POINTER_FIELDS, false, false))
					check(count <= config.maxPointers and type(key) == "string" and pointer.tradeId == key)
					local receipt = need(Receipt.wire(pointer.receipt))
					check(receipt.tradeId == key)
					out[receipt.tradeId] = { tradeId = receipt.tradeId, receipt = receipt }
				end
				return out
			end
		)
	end
	return table.freeze(Receipt)
end

return table.freeze(Receipts)
