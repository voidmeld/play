--!strict
--!native

local Read = require("../internal/read")

export type Offset = { x: number, z: number }
export type Point = { x: number, y: number, z: number }
export type Place = { poiId: string, name: string, kind: string, wake: Offset? }
export type Post = { poiId: string, name: string, faction: string, wake: Offset? }
export type Beacon = { poiId: string, x: number, z: number, holder: string? }
export type Offer = { id: string, poiId: string, name: string, kind: "camp" | "post" }
export type Refusal = "no_camp_for_faction" | "post_unavailable" | "unknown_choice"

export type Config = {
	places: { [string]: { Place } },
	arrivals: { [string]: Place },
	posts: { [string]: { Post } },
	zones: { string },
}

export type Places = {
	read CAMP_CHOICE: "camp",
	read POST_CHOICE: "post",
	read zones: () -> { string },
	read forZone: (zoneId: string) -> { Place },
	read arrivalFor: (zoneId: string) -> Place?,
	read wakeOffsetFor: (zoneId: string, poiId: string) -> Offset?,
	read wakePointFor: (zoneId: string, poiId: string, anchor: Point) -> Point,
	read nameFor: (zoneId: string, poiId: string) -> string?,
	read postsFor: (zoneId: string) -> { Post },
	read postFor: (zoneId: string, faction: string) -> Post?,
	read pick: (zoneId: string, fellAt: Point?, positions: { [string]: Point }, arrivalAt: Point?) -> Place?,
	read nearestBeacon: (fellAt: Point?, beacons: { Beacon }) -> Beacon?,
	read offers: (
		zoneId: string,
		faction: string,
		campPoiId: string,
		fellAt: Point?,
		beacons: { Beacon },
		atKeep: boolean?
	) -> { Offer },
	read resolve: (offers: { Offer }, choice: string?) -> (Offer?, Refusal?),
}

local CAMP_CHOICE: "camp" = "camp"
local POST_CHOICE: "post" = "post"

local function planar(a: Point, b: Point): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

local function freezeRows<T>(rows: { [string]: { T } }): { [string]: { T } }
	local out: { [string]: { T } } = {}
	for zoneId, list in rows do
		local copied: { T } = {}
		for _, row in list do
			table.insert(copied, table.clone(row))
		end
		out[zoneId] = table.freeze(copied)
	end
	return table.freeze(out)
end

local function listed<T>(rows: { [string]: { T } }, zoneId: string): { T }
	return table.clone(rows[zoneId] or {})
end

local System = {}

function System.places(config: Config): Places
	local PLACES = freezeRows(config.places)
	local POSTS = freezeRows(config.posts)
	local ARRIVALS = Read.cloneMap(config.arrivals, table.clone)
	local ZONES = table.freeze(table.clone(config.zones))

	local function named(zoneId: string, poiId: string): (string?, Offset?)
		local arrival = ARRIVALS[zoneId]
		if arrival ~= nil and arrival.poiId == poiId then
			return arrival.name, arrival.wake
		end
		for _, place in PLACES[zoneId] or {} do
			if place.poiId == poiId then
				return place.name, place.wake
			end
		end
		for _, post in POSTS[zoneId] or {} do
			if post.poiId == poiId then
				return post.name, post.wake
			end
		end
		return nil, nil
	end

	local function wakeOffsetFor(zoneId: string, poiId: string): Offset?
		local _, offset = named(zoneId, poiId)
		return offset
	end

	local function wakePointFor(zoneId: string, poiId: string, anchor: Point): Point
		local offset = wakeOffsetFor(zoneId, poiId)
		return if offset == nil then anchor else { x = anchor.x + offset.x, y = anchor.y, z = anchor.z + offset.z }
	end

	local function nameFor(zoneId: string, poiId: string): string?
		return (named(zoneId, poiId))
	end

	local function postFor(zoneId: string, faction: string): Post?
		for _, post in POSTS[zoneId] or {} do
			if post.faction == faction then
				return post
			end
		end
		return nil
	end

	local function pick(zoneId: string, fellAt: Point?, positions: { [string]: Point }, arrivalAt: Point?): Place?
		local arrival = ARRIVALS[zoneId]
		local arrivalPosition = if arrival ~= nil then positions[arrival.poiId] or arrivalAt else arrivalAt
		local best: Place? = nil
		local bestDistance = math.huge
		if arrivalPosition ~= nil then
			best = arrival
			bestDistance = if fellAt ~= nil then planar(fellAt, arrivalPosition) else 0
		end
		for _, place in PLACES[zoneId] or {} do
			local position = positions[place.poiId]
			local away = if position ~= nil and fellAt ~= nil then planar(fellAt, position) else 0
			if position ~= nil and away < bestDistance then
				best, bestDistance = place, away
			end
		end
		return best
	end

	local function nearestBeacon(fellAt: Point?, beacons: { Beacon }): Beacon?
		if fellAt == nil then
			return nil
		end
		local best: Beacon? = nil
		local bestDistance = math.huge
		for _, beacon in beacons do
			local away = planar(fellAt, { x = beacon.x, y = 0, z = beacon.z })
			if away < bestDistance then
				best, bestDistance = beacon, away
			end
		end
		return best
	end

	local function offers(
		zoneId: string,
		faction: string,
		campPoiId: string,
		fellAt: Point?,
		beacons: { Beacon },
		atKeep: boolean?
	): { Offer }
		local result: { Offer } = {}
		local campName = nameFor(zoneId, campPoiId)
		if campName ~= nil then
			table.insert(result, { id = CAMP_CHOICE, poiId = campPoiId, name = campName, kind = CAMP_CHOICE })
		end
		local post = postFor(zoneId, faction)
		local nearest = nearestBeacon(fellAt, beacons)
		local supplied = nearest ~= nil and nearest.holder == faction
		for _, beacon in if atKeep then beacons else {} do
			supplied = supplied or beacon.holder == faction
		end
		if post ~= nil and supplied then
			table.insert(result, { id = POST_CHOICE, poiId = post.poiId, name = post.name, kind = POST_CHOICE })
		end
		return result
	end

	local function resolve(list: { Offer }, choice: string?): (Offer?, Refusal?)
		local wanted = if choice == nil or choice == "" then CAMP_CHOICE else choice
		for _, offer in list do
			if offer.id == wanted then
				return offer, nil
			end
		end
		if wanted == CAMP_CHOICE then
			return nil, "no_camp_for_faction"
		end
		return nil, if wanted == POST_CHOICE then "post_unavailable" else "unknown_choice"
	end

	return table.freeze({
		CAMP_CHOICE = CAMP_CHOICE,
		POST_CHOICE = POST_CHOICE,
		zones = function(): { string }
			return table.clone(ZONES)
		end,
		forZone = function(zoneId: string): { Place }
			return listed(PLACES, zoneId)
		end,
		arrivalFor = function(zoneId: string): Place?
			return ARRIVALS[zoneId]
		end,
		wakeOffsetFor = wakeOffsetFor,
		wakePointFor = wakePointFor,
		nameFor = nameFor,
		postsFor = function(zoneId: string): { Post }
			return listed(POSTS, zoneId)
		end,
		postFor = postFor,
		pick = pick,
		nearestBeacon = nearestBeacon,
		offers = offers,
		resolve = resolve,
	})
end

return table.freeze(System)
