--!strict
--!native

local BookState = require("./book-state")
local Read = require("../../internal/read")

type Listing = BookState.Listing
type Listings = { Listing }

local Ranking = {}
local ranks: { [Listings]: Listings } = setmetatable({}, { __mode = "k" })

function Ranking.before(left: Listing, right: Listing): boolean
	if left.unitPrice ~= right.unitPrice then
		return left.unitPrice < right.unitPrice
	end
	if left.listedAtSec ~= right.listedAtSec then
		return left.listedAtSec < right.listedAtSec
	end
	return left.listingId < right.listingId
end

local function amend(rows: Listings, changes: { [Listing]: Listing | false }): Listings
	local out: Listings = {}
	for _, row in rows do
		local change = changes[row]
		if change == nil then
			table.insert(out, row)
		elseif change ~= false then
			table.insert(out, change)
		end
	end
	return out
end

function Ranking.of(listings: Listings): Listings
	local known = ranks[listings]
	if known ~= nil then
		return known
	end
	local rows = table.clone(listings)
	table.sort(rows, Ranking.before)
	ranks[listings] = rows
	return rows
end

function Ranking.amend(listings: Listings, changes: { [Listing]: Listing | false }): Listings
	local rows, known = table.freeze(amend(listings, changes)), ranks[listings]
	if known ~= nil then
		ranks[rows] = amend(known, changes)
	end
	return rows
end

function Ranking.insert(listings: Listings, listing: Listing): Listings
	local rows, known = table.clone(listings), ranks[listings]
	table.insert(rows, listing)
	if known ~= nil then
		local order = table.clone(known)
		local at = Read.indexOf(order, function(row: Listing): boolean
			return Ranking.before(listing, row)
		end)
		table.insert(order, at or #order + 1, listing)
		ranks[rows] = order
	end
	return table.freeze(rows)
end

return table.freeze(Ranking)
