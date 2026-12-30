--!strict

local Books = require("../../core/market/book")
local Ranking = require("../../core/market/internal/book-ranking")
local Sessions = require("./market-sessions")
local Types = require("./market-types")
local Value = require("../../kernel/value")

type Material = Types.Material
type Catalog = Types.Catalog
type Query = { read materialId: string?, read ceilingUnitPrice: number? }
type Search = (unknown, unknown, unknown) -> { Books.Listing }?
type BookAt = (string, string) -> Books.State?

local function materialsById(raw: Catalog, maxUnitPrice: number, maxSearchLimit: number): { [string]: Material }?
	if
		type(raw) ~= "table"
		or type(raw.materials) ~= "table"
		or Value.whole(raw.maxUnitPrice, 1, maxUnitPrice) == nil
		or Value.whole(raw.searchLimit, 1, maxSearchLimit) == nil
	then
		return nil
	end
	local byId: { [string]: Material } = {}
	for _, material in raw.materials do
		if
			type(material) ~= "table"
			or type(material.id) ~= "string"
			or type(material.label) ~= "string"
			or Value.whole(material.npcFloor, 1, raw.maxUnitPrice) == nil
			or Value.whole(material.npcCeiling, material.npcFloor + 1, raw.maxUnitPrice) == nil
		then
			return nil
		end
		byId[material.id] = material
	end
	return byId
end

local function open(catalog: Catalog, byId: { [string]: Material }, search: Search, bookAt: BookAt)
	local queries: { [number]: Query } = {}

	local function filter(userId: number, materialId: unknown, ceilingUnitPrice: unknown)
		local ceiling = Value.whole(ceilingUnitPrice, 0, catalog.maxUnitPrice)
		if type(materialId) ~= "string" or ceiling == nil or (materialId ~= "" and byId[materialId] == nil) then
			return Sessions.refused("market_request_invalid")
		end
		queries[userId] = {
			materialId = if materialId == "" then nil else materialId,
			ceilingUnitPrice = if ceiling == 0 then nil else ceiling,
		}
		return Sessions.accepted()
	end

	local function searched(userId: number, realmId: string, nowSec: number)
		local query: Query = queries[userId] or {}
		local limit = catalog.searchLimit
		local found: { { material: Material, listing: Books.Listing } } = {}
		for _, material in catalog.materials do
			local book = bookAt(realmId, material.id)
			if book ~= nil and (query.materialId == nil or query.materialId == material.id) then
				local page = search(book, { ceilingUnitPrice = query.ceilingUnitPrice, limit = limit }, nowSec)
				for _, listing in page or {} do
					table.insert(found, { material = material, listing = listing })
				end
			end
		end
		table.sort(found, function(left, right): boolean
			return Ranking.before(left.listing, right.listing)
		end)
		local rows = {}
		for index = 1, math.min(#found, limit) do
			local material, listing = found[index].material, found[index].listing
			rows[index] = table.freeze({
				materialId = material.id,
				label = material.label,
				count = listing.count,
				unitPrice = listing.unitPrice,
				own = listing.sellerId == userId,
			})
		end
		return table.freeze({
			materialId = query.materialId or "",
			ceilingUnitPrice = query.ceilingUnitPrice or 0,
			rows = table.freeze(rows),
		})
	end

	local function materials(
		userId: number,
		characterId: string?,
		realmId: string,
		goods: { [string]: number },
		nowSec: number
	): { Types.MaterialProjection }
		local rows: { Types.MaterialProjection } = {}
		local query: Books.Search = { sellerId = userId, sellerCharacterId = characterId }
		for _, material in catalog.materials do
			local book = bookAt(realmId, material.id)
			local listings: { Types.MaterialListing } = {}
			local own: { Types.OwnListing } = {}
			for _, listing in if book ~= nil then search(book, {}, nowSec) or {} else {} do
				if listing.sellerId ~= userId and #listings < catalog.visibleListings then
					table.insert(listings, table.freeze({ count = listing.count, unitPrice = listing.unitPrice }))
				end
			end
			for _, listing in if book ~= nil then search(book, query, nowSec) or {} else {} do
				local row = {
					listingId = listing.listingId,
					count = listing.count,
					unitPrice = listing.unitPrice,
					expiresAtSec = listing.expiresAtSec,
				}
				table.insert(own, table.freeze(row))
			end
			local row = {
				materialId = material.id,
				label = material.label,
				held = goods[material.id] or 0,
				npcFloor = material.npcFloor,
				npcCeiling = material.npcCeiling,
				loaded = book ~= nil,
				listings = table.freeze(listings),
				own = table.freeze(own),
			}
			table.insert(rows, table.freeze(row))
		end
		return table.freeze(rows)
	end

	return {
		filter = filter,
		searched = searched,
		materials = materials,
		forget = function(userId: number)
			queries[userId] = nil
		end,
	}
end

return table.freeze({ open = open, materialsById = materialsById })
