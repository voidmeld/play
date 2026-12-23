--!strict
--!native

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

local function freezePlaces(rows: { [string]: { Place } }): { [string]: { Place } }
	local out: { [string]: { Place } } = {}
	for zoneId, list in rows do
		local copied: { Place } = {}
		for _, row in list do
			table.insert(copied, table.clone(row))
		end
		out[zoneId] = table.freeze(copied)
	end
	return table.freeze(out)
end

local function freezePosts(rows: { [string]: { Post } }): { [string]: { Post } }
	local out: { [string]: { Post } } = {}
	for zoneId, list in rows do
		local copied: { Post } = {}
		for _, row in list do
			table.insert(copied, table.clone(row))
		end
		out[zoneId] = table.freeze(copied)
	end
	return table.freeze(out)
end

local System = {}

function System.places(config: Config): Places
	local PLACES = freezePlaces(config.places)
	local POSTS = freezePosts(config.posts)
	local ARRIVALS: { [string]: Place } = {}
	for zoneId, arrival in config.arrivals do
		ARRIVALS[zoneId] = table.clone(arrival)
	end
	table.freeze(ARRIVALS)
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
		if offset == nil then
			return anchor
		end
		return { x = anchor.x + offset.x, y = anchor.y, z = anchor.z + offset.z }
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
			if position == nil then
				continue
			end
			local away = if fellAt ~= nil then planar(fellAt, position) else 0
			if away < bestDistance then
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
		if atKeep and not supplied then
			for _, beacon in beacons do
				if beacon.holder == faction then
					supplied = true
					break
				end
			end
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
			local list = PLACES[zoneId]
			return if list ~= nil then table.clone(list) else {}
		end,
		arrivalFor = function(zoneId: string): Place?
			return ARRIVALS[zoneId]
		end,
		wakeOffsetFor = wakeOffsetFor,
		wakePointFor = wakePointFor,
		nameFor = nameFor,
		postsFor = function(zoneId: string): { Post }
			local list = POSTS[zoneId]
			return if list ~= nil then table.clone(list) else {}
		end,
		postFor = postFor,
		pick = pick,
		nearestBeacon = nearestBeacon,
		offers = offers,
		resolve = resolve,
	})
end

return table.freeze(System)
