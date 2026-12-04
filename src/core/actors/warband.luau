--!strict

local Path = require("./route")

export type Point = Path.Point
export type Station = Path.Station

export type Ground = (x: number, z: number) -> number?

export type BandSpec = {
	read id: string,
	read realm: string,
	read departDelaySec: number,
	read soldierMobId: string,
	read captainMobId: string,
	read menderMobId: string?,
	read veteranMobId: string?,
	read path: { Point },
	read length: number,
	read stations: { Station },
	read skirmishFor: string?,
	read scoutFor: string?,
	read scoutMobId: string?,
	read marchStudsPerSec: number?,
}

export type Scout = {
	read size: number,
	read watchSec: number,
	read studsPerSec: number,
	read watch: { read [string]: Point },
}

export type Skirmish = {
	read size: number,
	read fromStuds: number,
	read meetStuds: number,
	read holdSec: number,
	read studsPerSec: number,
	read rivals: { read [string]: string },
}

export type Fill = {
	read battleTarget: number,
	read floor: number,
	read ceiling: number,
	read budget: number,
	read menderEvery: number,
	read veteranEvery: number?,
}

export type Mend = { read rangeStuds: number, read amount: number, read everySec: number }

export type Battle = {
	read frontShare: number,
	read frontGapStuds: number,
	read reachStuds: number,
	read bodyGapStuds: number,
	read partStudsPerSec: number,
	read leaderStuds: number,
	read reserveStuds: number,
	read restStuds: number,
	read restShare: number,
	read rejoinShare: number,
	read flankStuds: number,
	read strikeScale: number,
	read tempoScale: number,
	read heavyEvery: number,
	read heavyScale: number,
	read swaySec: number,
	read swayStuds: number,
	read wheelSec: number,
	read wheelDeg: number,
	read breakSec: number,
	read breakForSec: number,
	read breakStuds: number,
}

export type Front = { center: Point, heading: Point, gapStuds: number, breaking: boolean }

export type Line = {
	read columns: number,
	read spacingStuds: number,
	read gapStuds: number,
	read formSlackStuds: number,
	read formSec: number,
	read lateralWeight: number,
	read battle: Battle?,
}

export type Reinforce = {
	read waveSize: number,
	read maxWaves: number,
	read backStuds: number,
	read clearStuds: number,
}

export type Content = {
	read fill: Fill,
	read mend: Mend,
	read columns: number,
	read spacingStuds: number,
	read marchStudsPerSec: number,
	read returnStudsPerSec: number,
	read senseStuds: number,
	read lagStuds: number,
	read arriveStuds: number,
	read musterSec: number,
	read cadenceSec: number,
	read arrivalSortieSec: number,
	read homeWatchStuds: number,
	read arrivalClearStuds: number,
	read regroupSec: number,
	read corpseSec: number,
	read standDownSec: number,
	read contestPatienceSec: number,
	read riteScale: number,
	read riteMinMembers: number,
	read routFraction: number,
	read witnessSenseStuds: number,
	read engageReachFraction: number,
	read pairGapStuds: number,
	read huntersPerPlayer: number,
	read siegeSec: number?,
	read siegeStrokeHp: number?,
	read bands: { BandSpec },
	read skirmish: Skirmish?,
	read skirmishes: { BandSpec }?,
	read scout: Scout?,
	read scouts: { BandSpec }?,
	read ground: Ground?,
	read roads: Path.Roads?,
	read outOfSightStuds: number?,
	read line: Line?,
	read reinforce: Reinforce?,
}

export type Config = Content

export type After = {
	read kind: "beacon" | "keep" | "camp",
	read lampId: string?,
	read pos: Point,
	read marching: boolean,
}

export type Result = {
	read atSec: number,
	read outcome: "won" | "lost" | "held",
	read foeRealm: string,
	read foeFell: number,
	read share: { read [string]: number },
	read at: Point,
	read lampId: string?,
	read after: After,
}

export type Clash = {
	foe: string,
	foeRealm: string,
	foeFell: number,
	struck: boolean,
	share: { [string]: number },
	apartSinceSec: number?,
}

export type BandState = {
	id: string,
	realm: string,
	phase: string,
	sortie: number,
	size: number,
	progress: number,
	station: number,
	stationSec: number,
	riteSec: number,
	phaseSinceSec: number,
	readyAtSec: number?,
	emptySinceSec: number?,
	wipedAtSec: number?,
	standingDown: boolean,
	routed: boolean,
	members: { string },
	fell: { [string]: number },
	watching: { [string]: boolean },
	foe: string?,
	anchor: Point,
	trail: { Point }?,
	trailS: number?,
	lingering: boolean?,
	waves: number?,
	deployedSec: number?,
	clash: Clash?,
	result: Result?,
}

export type States = { [string]: BandState }

export type Pending = {
	abilityId: string,
	remainingSec: number,
	totalSec: number,
	targetActorId: string,
	aimOrigin: Point?,
	aimTarget: Point?,
}

export type Mob = {
	id: string,
	mobId: string,
	pos: Point,
	origin: Point?,
	hp: number,
	maxHp: number,
	attackCooldownSec: number?,
	pendingAbility: Pending?,
	targetActorId: string,
	engagedMobId: string?,
	damageByActor: { [string]: number }?,
}

export type Stats = { meleeRange: number, meleeDamage: number, meleeWindupSec: number, attackEverySec: number }

export type Person = { id: string, realm: string, pos: Point, alive: boolean, protected: boolean }

export type Beacon = {
	pos: Point,
	active: boolean,
	holder: string?,
	stage: number,
	radius: number,
	riteSec: number,
	ritualOpen: boolean,
}

export type SiegePad = { id: string, operatorAt: Point, loaderAt: Point }

export type SiegeEngine = { padId: string, operatorId: string?, loaderId: string? }

export type Siege = {
	open: boolean,
	standAt: Point,
	wardens: { Mob },
	pads: { SiegePad },
	engine: SiegeEngine?,
}

export type View = {
	siege: ((realm: string) -> Siege?)?,
	ram: ((kind: string, padId: string, crewId: string, role: string?) -> boolean)?,
	mob: (id: string) -> Mob?,
	people: { Person },
	stats: (mobId: string) -> Stats,
	beacon: (lampId: string) -> Beacon?,
	spawn: (id: string, bandId: string, mobId: string, realm: string, at: Point) -> (),
	remove: (id: string) -> (),
	light: (lampId: string, realm: string, witnessId: string) -> (),
	emit: (line: string) -> (),
}

local WarBand = {}

local EPSILON = 1e-6

WarBand.WITNESS_PREFIX = "band|"

local COMBATANT: { [string]: boolean } = { march = true, contest = true, hold = true, siege = true }
local CREW_REACH_STUDS = 2
local CLASH_PLACE_STUDS = 120

WarBand.CLASH_APART_SEC = 8

function WarBand.witnessId(bandId: string): string
	return WarBand.WITNESS_PREFIX .. bandId
end

function WarBand.rankOf(memberId: string): number?
	return if WarBand.isBandWitness(memberId) then tonumber(string.match(memberId, "|(%d+)$")) else nil
end

function WarBand.isBandWitness(actorId: unknown): boolean
	return type(actorId) == "string" and string.sub(actorId, 1, #WarBand.WITNESS_PREFIX) == WarBand.WITNESS_PREFIX
end

local function groundAt(config: Config, x: number, z: number): number?
	local ground = config.ground
	return if ground ~= nil then ground(x, z) else nil
end

local dist = Path.distance

local function sortedKeys<T>(map: { [string]: T }): { string }
	local keys: { string } = {}
	for key in map do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	return keys
end

local function stretch(points: { Point }, from: number, to: number): { Point }
	local out: { Point } = { Path.pointAt(points, from) }
	local walked = 0
	for index = 2, #points do
		walked += dist(points[index - 1], points[index])
		if walked > from + EPSILON and walked < to - EPSILON then
			out[#out + 1] = { x = points[index].x, z = points[index].z }
		end
	end
	out[#out + 1] = Path.pointAt(points, to)
	return out
end

function WarBand.skirmishesFor(skirmish: Skirmish?, bands: { BandSpec }): { BandSpec }
	local out: { BandSpec } = {}
	if skirmish == nil then
		return out
	end
	local byId: { [string]: BandSpec } = {}
	for _, spec in bands do
		byId[spec.id] = spec
	end
	for _, target in bands do
		local rivalId = skirmish.rivals[target.id]
		local rival = if rivalId ~= nil then byId[rivalId] else nil
		local crossingS = math.huge
		for _, station in target.stations do
			if station.kind == "contest" then
				crossingS = math.min(crossingS, station.atS)
			end
		end
		if rival == nil or rival.realm == target.realm or crossingS == math.huge then
			continue
		end
		local from = math.min(crossingS, skirmish.fromStuds)
		local meet = math.min(skirmish.meetStuds, from)
		if from - meet <= EPSILON then
			continue
		end
		local road = stretch(target.path, meet, from)
		local reversed: { Point } = {}
		for index = #road, 1, -1 do
			reversed[#reversed + 1] = road[index]
		end
		local built = Path.build({
			{ routes = { { points = reversed } } },
			{ holdAt = reversed[#reversed], holdSec = skirmish.holdSec },
		})
		out[#out + 1] = table.freeze({
			id = ("%s_on_%s"):format(rival.id, target.id),
			realm = rival.realm,
			departDelaySec = 0,
			soldierMobId = rival.soldierMobId,
			captainMobId = rival.captainMobId,
			menderMobId = rival.menderMobId,
			veteranMobId = rival.veteranMobId,
			path = built.path,
			length = built.length,
			stations = built.stations,
			skirmishFor = target.id,
			marchStudsPerSec = skirmish.studsPerSec,
		})
	end
	return out
end

function WarBand.scoutsFor(scout: Scout?, bands: { BandSpec }): { BandSpec }
	local out: { BandSpec } = {}
	if scout == nil then
		return out
	end
	for _, band in bands do
		local watch = scout.watch[band.id]
		local mobId = band.scoutMobId
		if watch == nil or mobId == nil then
			continue
		end
		local built = Path.build({
			{ routes = { { points = band.path } }, toward = watch },
			{ holdAt = watch, holdSec = scout.watchSec },
		})
		out[#out + 1] = table.freeze({
			id = band.id .. "_scout",
			realm = band.realm,
			departDelaySec = 0,
			soldierMobId = mobId,
			captainMobId = mobId,
			path = built.path,
			length = built.length,
			stations = built.stations,
			scoutFor = band.id,
			marchStudsPerSec = scout.studsPerSec,
		})
	end
	return out
end

function WarBand.assemble(
	content: Content,
	bands: { BandSpec },
	ground: Ground?,
	cadenceSec: number?,
	musterSec: number?,
	arrivalClearStuds: number?,
	fill: Fill?
): Config
	return table.freeze({
		fill = table.freeze(table.clone(fill or content.fill)),
		mend = content.mend,
		columns = content.columns,
		spacingStuds = content.spacingStuds,
		marchStudsPerSec = content.marchStudsPerSec,
		returnStudsPerSec = content.returnStudsPerSec,
		senseStuds = content.senseStuds,
		lagStuds = content.lagStuds,
		arriveStuds = content.arriveStuds,
		musterSec = musterSec or content.musterSec,
		cadenceSec = cadenceSec or content.cadenceSec,
		arrivalSortieSec = content.arrivalSortieSec,
		homeWatchStuds = content.homeWatchStuds,
		arrivalClearStuds = arrivalClearStuds or content.arrivalClearStuds,
		regroupSec = content.regroupSec,
		corpseSec = content.corpseSec,
		standDownSec = content.standDownSec,
		contestPatienceSec = content.contestPatienceSec,
		riteScale = content.riteScale,
		riteMinMembers = content.riteMinMembers,
		routFraction = content.routFraction,
		witnessSenseStuds = content.witnessSenseStuds,
		engageReachFraction = content.engageReachFraction,
		pairGapStuds = content.pairGapStuds,
		huntersPerPlayer = content.huntersPerPlayer,
		siegeSec = content.siegeSec,
		siegeStrokeHp = content.siegeStrokeHp,
		bands = bands,
		skirmish = content.skirmish,
		skirmishes = WarBand.skirmishesFor(content.skirmish, bands),
		scout = content.scout,
		scouts = WarBand.scoutsFor(content.scout, bands),
		ground = ground or content.ground,
		roads = content.roads,
		outOfSightStuds = content.outOfSightStuds,
		line = content.line,
		reinforce = content.reinforce,
	})
end

function WarBand.withGround(content: Content, ground: Ground): Config
	return WarBand.assemble(content, content.bands, ground, nil, nil)
end

function WarBand.withFill(config: Config, fill: Fill): Config
	return WarBand.assemble(config, config.bands, config.ground, nil, nil, nil, fill)
end

function WarBand.fixedSize(config: Config, size: number): Config
	return WarBand.withFill(config, {
		battleTarget = config.fill.battleTarget,
		floor = size,
		ceiling = size,
		budget = size * math.max(1, #config.bands),
		menderEvery = config.fill.menderEvery,
		veteranEvery = config.fill.veteranEvery,
	})
end

WarBand.MEET_SPREAD_STUDS = 50
WarBand.MEET_HOLD_SEC = 600
WarBand.MEET_DELAY_SEC = 120

function WarBand.stagedMeeting(config: Config, point: Point, spread: number, holdSec: number, delaySec: number): Config
	local rivals: { BandSpec } = {}
	for _, spec in config.bands do
		if #rivals == 0 or (#rivals == 1 and spec.realm ~= rivals[1].realm) then
			rivals[#rivals + 1] = spec
		end
	end
	local staged: { BandSpec } = {}
	for index, spec in rivals do
		local side = if index == 1 then -1 else 1
		local start = { x = point.x + side * spread, y = point.y, z = point.z }
		local built = Path.build({
			{ routes = { { points = { start, point } } }, toward = point },
			{ holdAt = point, holdSec = holdSec },
		})
		staged[index] = table.freeze({
			id = spec.id,
			realm = spec.realm,
			departDelaySec = 0,
			soldierMobId = spec.soldierMobId,
			captainMobId = spec.captainMobId,
			menderMobId = spec.menderMobId,
			veteranMobId = spec.veteranMobId,
			path = built.path,
			length = built.length,
			stations = built.stations,
		})
	end
	return WarBand.assemble(config, staged, config.ground, nil, math.max(0, delaySec), 0)
end

local function allSpecs(config: Config): { BandSpec }
	local specs = table.clone(config.bands)
	for _, spec in config.skirmishes or {} do
		specs[#specs + 1] = spec
	end
	for _, spec in config.scouts or {} do
		specs[#specs + 1] = spec
	end
	return specs
end

function WarBand.initial(config: Config): States
	local states: States = {}
	for _, spec in allSpecs(config) do
		local home = spec.path[1]
		states[spec.id] = {
			id = spec.id,
			realm = spec.realm,
			phase = "dormant",
			sortie = 0,
			size = 0,
			progress = 0,
			station = 1,
			stationSec = 0,
			riteSec = 0,
			phaseSinceSec = 0,
			standingDown = false,
			routed = false,
			members = {},
			fell = {},
			watching = {},
			anchor = { x = home.x, z = home.z },
		}
	end
	return states
end

function WarBand.clone(states: States): States
	local out: States = {}
	for id, band in states do
		local copy = table.clone(band)
		copy.members = table.clone(band.members)
		copy.fell = table.clone(band.fell)
		copy.watching = table.clone(band.watching)
		copy.anchor = { x = band.anchor.x, z = band.anchor.z }
		local clash = band.clash
		if clash ~= nil then
			local fought = table.clone(clash)
			fought.share = table.clone(clash.share)
			copy.clash = fought
		end
		out[id] = copy
	end
	return out
end

function WarBand.livingIds(band: BandState, view: View): { string }
	local alive: { string } = {}
	for _, id in band.members do
		local mob = view.mob(id)
		if mob ~= nil and mob.hp > 0 then
			alive[#alive + 1] = id
		end
	end
	return alive
end

local function specOf(config: Config, id: string): BandSpec
	for _, spec in config.bands do
		if spec.id == id then
			return spec
		end
	end
	for _, spec in config.skirmishes or {} do
		if spec.id == id then
			return spec
		end
	end
	for _, spec in config.scouts or {} do
		if spec.id == id then
			return spec
		end
	end
	error("war band has no authored spec: " .. id)
end

local function musterProgress(config: Config, spec: BandSpec, size: number): number
	local rows = math.max(0, math.ceil((size - 1) / config.columns) - 1)
	return math.clamp(config.arrivalClearStuds + rows * config.spacingStuds, 0, spec.length)
end

function WarBand.fillSize(config: Config, people: { Person }, realm: string): number
	local fill = config.fill
	local own = 0
	for _, person in people do
		if person.realm == realm then
			own += 1
		end
	end
	local bands = math.max(1, #config.bands)
	local perBand = math.ceil(math.max(0, fill.battleTarget - #people) / bands)
	local size = math.clamp(perBand - own, fill.floor, fill.ceiling)
	return math.min(size, math.max(fill.floor, math.floor(fill.budget / bands)))
end

function WarBand.roleAt(config: Config, spec: BandSpec, index: number): string
	if index == 1 then
		return spec.captainMobId
	end
	local every = config.fill.menderEvery
	if spec.menderMobId ~= nil and every > 0 and index % every == 0 then
		return spec.menderMobId
	end
	local veteran = config.fill.veteranEvery
	if spec.veteranMobId ~= nil and veteran ~= nil and veteran > 0 and index % veteran == 0 then
		return spec.veteranMobId
	end
	return spec.soldierMobId
end

local function sortie(config: Config, spec: BandSpec, band: BandState, view: View, nowSec: number, size: number?)
	band.sortie += 1
	band.size = size or WarBand.fillSize(config, view.people, band.realm)
	band.phase = if spec.skirmishFor ~= nil or spec.scoutFor ~= nil then "march" else "muster"
	band.phaseSinceSec = nowSec
	band.progress = musterProgress(config, spec, band.size)
	band.station = 1
	band.stationSec = 0
	band.riteSec = 0
	band.fell = {}
	band.members = {}
	band.foe = nil
	band.routed = false
	band.standingDown = false
	band.wipedAtSec = nil
	band.readyAtSec = nowSec + config.cadenceSec
	band.anchor = Path.pointAt(spec.path, band.progress)
	band.trail = nil
	band.trailS = nil
	band.waves = 0
	band.deployedSec = nil
	band.clash = nil
	local heading = Path.headingAt(spec.path, band.progress)
	for index = 1, band.size do
		local slot = Path.slot(band.anchor, heading, index, config.columns, config.spacingStuds)
		local id = ("%s%s|%d|%d"):format(WarBand.WITNESS_PREFIX, band.id, band.sortie, index)
		local mobId = WarBand.roleAt(config, spec, index)
		view.spawn(id, band.id, mobId, band.realm, { x = slot.x, y = groundAt(config, slot.x, slot.z), z = slot.z })
		band.members[index] = id
	end
	view.emit(("band_sortie:%s:%s:%d"):format(band.id, band.realm, band.size))
end

function WarBand.scoutSize(config: Config, people: { Person }, realm: string): number
	local scout = config.scout
	local fill = WarBand.fillSize(config, people, realm)
	if scout == nil or fill <= config.fill.floor then
		return 0
	end
	return math.min(scout.size, fill - config.fill.floor)
end

local function sendScouts(config: Config, states: States, band: BandSpec, view: View, nowSec: number, size: number)
	if size <= 0 then
		return
	end
	for _, spec in config.scouts or {} do
		local scouts = states[spec.id]
		if spec.scoutFor == band.id and scouts ~= nil and scouts.phase == "dormant" then
			sortie(config, spec, scouts, view, nowSec, size)
			view.emit("band_scout:" .. spec.id .. ":" .. band.id)
		end
	end
end

local function scoutsReady(config: Config, states: States, band: BandSpec): boolean
	for _, spec in config.scouts or {} do
		local scouts = states[spec.id]
		if spec.scoutFor == band.id and scouts ~= nil and scouts.phase == "dormant" then
			return true
		end
	end
	return false
end

function WarBand.skirmishSize(config: Config, people: { Person }, realm: string): number
	local skirmish = config.skirmish
	local rivalFill = WarBand.fillSize(config, people, realm)
	if skirmish == nil or rivalFill <= config.fill.floor then
		return 0
	end
	return math.min(skirmish.size, rivalFill)
end

local function sendSkirmish(config: Config, states: States, target: BandSpec, view: View, nowSec: number)
	local home = target.path[1]
	local watched = false
	for _, person in view.people do
		if person.realm == target.realm and person.alive and dist(person.pos, home) <= config.homeWatchStuds then
			watched = true
		end
	end
	if not watched then
		return
	end
	for _, spec in config.skirmishes or {} do
		local band = states[spec.id]
		if spec.skirmishFor == target.id and band ~= nil and band.phase == "dormant" then
			local size = WarBand.skirmishSize(config, view.people, spec.realm)
			if size >= config.riteMinMembers then
				sortie(config, spec, band, view, nowSec, size)
				view.emit("band_skirmish:" .. spec.id .. ":" .. target.id)
			end
		end
	end
end

local THINNING: { [string]: boolean } = { muster = true, march = true, hold = true }

local function thin(config: Config, band: BandState, view: View, alive: { string }): { string }
	if not THINNING[band.phase] or band.foe ~= nil then
		return alive
	end
	local target = WarBand.fillSize(config, view.people, band.realm)
	local surplus = #alive - target
	if surplus <= 0 then
		return alive
	end
	local leaving: { [string]: boolean } = {}
	for index = #band.members, 2, -1 do
		if surplus <= 0 then
			break
		end
		local id = band.members[index]
		local mob = view.mob(id)
		if mob ~= nil and mob.hp > 0 and mob.targetActorId == "" then
			leaving[id] = true
			surplus -= 1
		end
	end
	if next(leaving) == nil then
		return alive
	end
	local kept: { string } = {}
	for _, id in band.members do
		if leaving[id] then
			view.remove(id)
		else
			kept[#kept + 1] = id
		end
	end
	band.members = kept
	band.size = math.max(target, #WarBand.livingIds(band, view))
	view.emit(("band_thinned:%s:%d"):format(band.id, band.size))
	return WarBand.livingIds(band, view)
end

local function stand(band: BandState, view: View)
	for _, id in band.members do
		view.remove(id)
	end
	band.members = {}
	band.fell = {}
	band.foe = nil
	band.trail = nil
	band.trailS = nil
	band.lingering = nil
	band.phase = "dormant"
end

local function fights(config: Config, band: BandState): boolean
	return COMBATANT[band.phase] == true and specOf(config, band.id).scoutFor == nil
end

local function rivalsOf(config: Config, view: View, band: BandState, bands: States): { Mob }
	local out: { Mob } = {}
	for _, otherId in sortedKeys(bands) do
		local other = bands[otherId]
		if other.realm ~= band.realm and fights(config, other) then
			for _, id in other.members do
				local rival = view.mob(id)
				if rival ~= nil and rival.hp > 0 then
					out[#out + 1] = rival
				end
			end
		end
	end
	return out
end

function WarBand.pairOff(
	attackers: { Mob },
	rivals: { Mob },
	senseStuds: number,
	across: Point?,
	lateralWeight: number?
): { [string]: string }
	local picks: { [string]: string } = {}
	if #rivals == 0 then
		return picks
	end
	local cap = math.ceil(#attackers / #rivals)
	local load: { [string]: number } = {}
	local byId: { [string]: Mob } = {}
	for _, rival in rivals do
		load[rival.id] = 0
		byId[rival.id] = rival
	end
	local ordered = table.clone(attackers)
	table.sort(ordered, function(a: Mob, b: Mob): boolean
		return a.id < b.id
	end)
	local function claim(mob: Mob, rival: Mob)
		picks[mob.id] = rival.id
		load[rival.id] += 1
	end
	local pending: { Mob } = {}
	for _, mob in ordered do
		local suitor: Mob? = nil
		for _, rival in rivals do
			if
				rival.engagedMobId == mob.id
				and load[rival.id] < cap
				and dist(mob.pos, rival.pos) < senseStuds
				and (suitor == nil or dist(mob.pos, rival.pos) < dist(mob.pos, suitor.pos))
			then
				suitor = rival
			end
		end
		local current = if mob.engagedMobId ~= nil then byId[mob.engagedMobId] else nil
		if suitor ~= nil then
			claim(mob, suitor)
		elseif current ~= nil and dist(mob.pos, current.pos) < senseStuds and load[current.id] < cap then
			claim(mob, current)
		else
			pending[#pending + 1] = mob
		end
	end
	for _, mob in pending do
		local best: Mob? = nil
		local bestScore = math.huge
		for _, rival in rivals do
			local away = dist(mob.pos, rival.pos)
			if away < senseStuds then
				local mutual = rival.engagedMobId == mob.id
				local full = load[rival.id] >= cap
				local skew = if across ~= nil
					then math.abs((mob.pos.x - rival.pos.x) * across.x + (mob.pos.z - rival.pos.z) * across.z)
					else 0
				local score = away
					+ skew * (lateralWeight or 0)
					+ (if full then senseStuds * 2 else 0)
					- (if mutual then senseStuds else 0)
				if
					score < bestScore - EPSILON
					or (math.abs(score - bestScore) <= EPSILON and best ~= nil and rival.id < best.id)
				then
					best = rival
					bestScore = score
				end
			end
		end
		if best ~= nil then
			claim(mob, best)
		end
	end
	return picks
end

function WarBand.awaitsBlow(mob: Mob, target: Mob): boolean
	local incoming = target.pendingAbility
	return incoming ~= nil and incoming.targetActorId == mob.id
end

function WarBand.standPoint(mob: Point, target: Point, reach: number, others: { Point }, gap: number): Point
	local function onRing(x: number, z: number, fallbackX: number, fallbackZ: number): (number, number)
		local dx, dz = x - target.x, z - target.z
		local away = math.sqrt(dx * dx + dz * dz)
		if away <= EPSILON then
			return target.x + fallbackX * reach, target.z + fallbackZ * reach
		end
		return target.x + dx / away * reach, target.z + dz / away * reach
	end
	local away = dist(mob, target)
	local ux, uz =
		if away > EPSILON then (mob.x - target.x) / away else 1, if away > EPSILON then (mob.z - target.z) / away else 0
	local x, z = target.x + ux * reach, target.z + uz * reach
	for _ = 1, 4 do
		local moved = false
		for _, other in others do
			local dx, dz = x - other.x, z - other.z
			local apart = math.sqrt(dx * dx + dz * dz)
			if apart < gap then
				local push = gap - apart
				if apart <= EPSILON then
					dx, dz, apart = -uz, ux, 1
				end
				x += dx / apart * push
				z += dz / apart * push
				moved = true
			end
		end
		x, z = onRing(x, z, ux, uz)
		if not moved then
			break
		end
	end
	return { x = x, z = z }
end

local function mend(config: Config, band: BandState, view: View, mender: Mob, dt: number)
	local cooldown = math.max(0, (mender.attackCooldownSec or 0) - dt)
	mender.attackCooldownSec = cooldown
	if cooldown > 0 then
		return
	end
	local worst: Mob? = nil
	local worstShare = 1
	for _, id in band.members do
		local ally = view.mob(id)
		if
			ally ~= nil
			and ally.hp > 0
			and ally.hp < ally.maxHp
			and dist(ally.pos, mender.pos) <= config.mend.rangeStuds
		then
			local share = ally.hp / ally.maxHp
			if share < worstShare - EPSILON then
				worst = ally
				worstShare = share
			end
		end
	end
	if worst == nil then
		return
	end
	mender.attackCooldownSec = config.mend.everySec
	worst.hp = math.min(worst.maxHp, worst.hp + config.mend.amount)
	view.emit(("band_mend:%s:%s:%d:%d"):format(mender.id, worst.id, config.mend.amount, worst.hp))
end

local function headingFor(spec: BandSpec, band: BandState, foeAnchor: Point?): Point
	if foeAnchor ~= nil and dist(foeAnchor, band.anchor) > EPSILON then
		local away = dist(foeAnchor, band.anchor)
		return { x = (foeAnchor.x - band.anchor.x) / away, z = (foeAnchor.z - band.anchor.z) / away }
	end
	local trail = band.trail
	local ahead = if trail ~= nil
		then Path.headingAt(trail, band.trailS or 0)
		else Path.headingAt(spec.path, band.progress)
	if band.phase == "return" then
		return { x = -ahead.x, z = -ahead.z }
	end
	return ahead
end

local function advanceStation(band: BandState, nowSec: number)
	band.station += 1
	band.stationSec = 0
	band.riteSec = 0
	band.phase = "march"
	band.phaseSinceSec = nowSec
end

local function hostileNear(view: View, at: Point, radius: number, realm: string): boolean
	for _, person in view.people do
		if person.alive and not person.protected and person.realm ~= realm and dist(person.pos, at) <= radius then
			return true
		end
	end
	return false
end

local function witnessed(view: View, at: Point, radius: number): boolean
	for _, person in view.people do
		if person.alive and dist(person.pos, at) <= radius then
			return true
		end
	end
	return false
end

function WarBand.inSight(config: Config, band: BandState, view: View): boolean
	local reach = config.outOfSightStuds or config.witnessSenseStuds
	for _, id in band.members do
		local mob = view.mob(id)
		if mob ~= nil and mob.hp > 0 and witnessed(view, mob.pos, reach) then
			return true
		end
	end
	return false
end

local function arrivals(band: BandState, view: View): { Person }
	local watching: { [string]: boolean } = {}
	local arrived: { Person } = {}
	for _, person in view.people do
		if person.realm == band.realm and person.alive then
			watching[person.id] = true
			if not band.watching[person.id] then
				arrived[#arrived + 1] = person
			end
		end
	end
	band.watching = watching
	return arrived
end

local function escorted(config: Config, band: BandState, view: View, arrivedIds: { [string]: boolean }): boolean
	for _, person in view.people do
		if
			person.realm == band.realm
			and person.alive
			and not arrivedIds[person.id]
			and dist(person.pos, band.anchor) <= config.witnessSenseStuds
		then
			return true
		end
	end
	return false
end

local function pressable(config: Config, spec: BandSpec, view: View, realm: string): Siege?
	local probe = view.siege
	if spec.skirmishFor ~= nil or spec.scoutFor ~= nil or probe == nil or (config.siegeSec or 0) <= 0 then
		return nil
	end
	local siege = probe(realm)
	return if siege ~= nil and siege.open then siege else nil
end

local function releaseCrew(band: BandState, view: View)
	local ram = view.ram
	local siege = if view.siege ~= nil then view.siege(band.realm) else nil
	local engine = if siege ~= nil then siege.engine else nil
	if ram == nil or engine == nil then
		return
	end
	for _, crewId in { engine.operatorId, engine.loaderId } do
		if crewId ~= nil and table.find(band.members, crewId) ~= nil then
			ram("leave", engine.padId, crewId, nil)
		end
	end
end

function WarBand.siegeCrew(band: BandState, view: View, spec: BandSpec): (string?, string?)
	local picked: { string } = {}
	for index, id in band.members do
		local mob = view.mob(id)
		if index > 1 and mob ~= nil and mob.hp > 0 and mob.mobId ~= spec.menderMobId then
			picked[#picked + 1] = id
			if #picked == 2 then
				break
			end
		end
	end
	return picked[1], picked[2]
end

local function workRam(siege: Siege, band: BandState, view: View, operatorId: string, loaderId: string)
	local ram = view.ram
	local pad = siege.pads[1]
	local engine = siege.engine
	if ram == nil or pad == nil then
		return
	end
	local padId = if engine ~= nil then engine.padId else pad.id
	if engine == nil then
		if ram("deploy", padId, operatorId, nil) then
			view.emit(("band_ram:%s:deploy:%s"):format(band.id, padId))
		end
		return
	end
	if engine.operatorId == nil and ram("join", padId, operatorId, "operator") then
		view.emit(("band_ram:%s:operator:%s"):format(band.id, padId))
	end
	if engine.loaderId == nil and ram("join", padId, loaderId, "loader") then
		view.emit(("band_ram:%s:loader:%s"):format(band.id, padId))
	end
	ram("load", padId, loaderId, nil)
	if ram("swing", padId, operatorId, nil) then
		view.emit(("band_ram:%s:swing:%s"):format(band.id, padId))
	end
end

function WarBand.lineSlot(center: Point, heading: Point, index: number, line: Line): Point
	local spacing = line.spacingStuds
	if index <= 1 then
		return { x = center.x + heading.x * spacing, z = center.z + heading.z * spacing }
	end
	local offset = index - 2
	local row = offset // line.columns
	local column = offset % line.columns
	local stagger = if row % 2 == 1 then 0.5 else 0
	local lateral = (column + stagger - (line.columns - 1) / 2) * spacing
	local perpX, perpZ = -heading.z, heading.x
	return {
		x = center.x - heading.x * row * spacing + perpX * lateral,
		z = center.z - heading.z * row * spacing + perpZ * lateral,
	}
end

local function lineCenter(band: BandState, foeBand: BandState, heading: Point, line: Line): Point
	local shift = math.max(0, (dist(band.anchor, foeBand.anchor) - line.gapStuds) / 2)
	return { x = band.anchor.x + heading.x * shift, z = band.anchor.z + heading.z * shift }
end

local function formation(config: Config, band: BandState, foeBand: BandState?, heading: Point, index: number): Point
	local line = config.line
	if line ~= nil and foeBand ~= nil then
		return WarBand.lineSlot(lineCenter(band, foeBand, heading, line), heading, index, line)
	end
	return Path.slot(band.anchor, heading, index, config.columns, config.spacingStuds)
end

local function battleOf(config: Config): Battle?
	return if config.line ~= nil then config.line.battle else nil
end

function WarBand.frontFor(band: BandState, foeBand: BandState, battle: Battle, nowSec: number): Front?
	local away = dist(band.anchor, foeBand.anchor)
	if foeBand.foe ~= band.id or away <= EPSILON then
		return nil
	end
	local first, second = band, foeBand
	if foeBand.id < band.id then
		first, second = foeBand, band
	end
	local ux, uz = (second.anchor.x - first.anchor.x) / away, (second.anchor.z - first.anchor.z) / away
	local sway = math.sin(nowSec / battle.swaySec * math.pi * 2) * battle.swayStuds
	local wheel = math.rad(battle.wheelDeg) * math.sin(nowSec / battle.wheelSec * math.pi * 2)
	local sin, cos = math.sin(wheel), math.cos(wheel)
	local side = if first == band then 1 else -1
	local since = nowSec - math.max(band.deployedSec or nowSec, foeBand.deployedSec or nowSec)
	local breaking = since >= battle.breakSec and since % battle.breakSec < battle.breakForSec
	return {
		center = {
			x = (first.anchor.x + second.anchor.x) / 2 + ux * sway,
			z = (first.anchor.z + second.anchor.z) / 2 + uz * sway,
		},
		heading = { x = (ux * cos - uz * sin) * side, z = (ux * sin + uz * cos) * side },
		gapStuds = battle.frontGapStuds + (if breaking then battle.breakStuds else 0),
		breaking = breaking,
	}
end

local function rankPoint(front: Front, lateral: number, depth: number): Point
	local forward = -front.gapStuds / 2 - depth
	return {
		x = front.center.x + front.heading.x * forward - front.heading.z * lateral,
		z = front.center.z + front.heading.z * forward + front.heading.x * lateral,
	}
end

local function depthOf(front: Front, at: Point): number
	return -((at.x - front.center.x) * front.heading.x + (at.z - front.center.z) * front.heading.z) - front.gapStuds / 2
end

local function lateralOf(front: Front, at: Point): number
	return -(at.x - front.center.x) * front.heading.z + (at.z - front.center.z) * front.heading.x
end

function WarBand.ranks(
	spec: BandSpec,
	fighters: { Mob },
	menders: { Mob },
	front: Front,
	line: Line,
	battle: Battle
): ({ [string]: Point }, { [string]: boolean })
	local ready: { Mob } = {}
	local resting: { Mob } = {}
	for _, mob in fighters do
		local back = depthOf(front, mob.pos) > battle.restStuds - line.spacingStuds
		local share = if back then battle.rejoinShare else battle.restShare
		if mob.mobId ~= spec.captainMobId and mob.hp < mob.maxHp * share then
			resting[#resting + 1] = mob
		else
			ready[#ready + 1] = mob
		end
	end
	if #ready == 0 then
		ready, resting = resting, {}
	end
	local width = math.clamp(math.ceil(#fighters * battle.frontShare), math.min(3, #ready), line.columns)
	width = math.min(width, #ready)
	local slots: { [string]: Point } = {}
	local fronts: { [string]: boolean } = {}
	local function form(row: { Mob }, depth: number, spacing: number)
		table.sort(row, function(a: Mob, b: Mob): boolean
			local left, right = lateralOf(front, a.pos), lateralOf(front, b.pos)
			if math.abs(left - right) > EPSILON then
				return left < right
			end
			return a.id < b.id
		end)
		for index, mob in row do
			local lead = if mob.mobId == spec.captainMobId then battle.leaderStuds else 0
			slots[mob.id] = rankPoint(front, (index - (#row + 1) / 2) * spacing, depth - lead)
		end
	end
	local first: { Mob } = {}
	local second: { Mob } = {}
	for index, mob in ready do
		if index <= width then
			first[#first + 1] = mob
			fronts[mob.id] = true
		else
			second[#second + 1] = mob
		end
	end
	form(first, 0, line.spacingStuds)
	form(second, battle.reserveStuds, line.spacingStuds)
	local rear: { Mob } = {}
	for _, mob in resting do
		rear[#rear + 1] = mob
	end
	for _, mob in menders do
		rear[#rear + 1] = mob
	end
	form(rear, battle.restStuds, line.spacingStuds)
	return slots, fronts
end

function WarBand.blowAmount(battle: Battle?, mobId: string, damage: number, nowSec: number): number
	if battle == nil then
		return damage
	end
	local roll = math.floor(nowSec * 2)
	for index = 1, #mobId do
		roll = (roll * 31 + string.byte(mobId, index)) % 100003
	end
	local heavy = roll % battle.heavyEvery == 0
	return math.floor(damage * battle.strikeScale * (if heavy then battle.heavyScale else 1) + 0.5)
end

local FACE_LOAD_STUDS = 4
local FACE_KEEP_STUDS = 2

function WarBand.faceOff(fighters: { Mob }, slots: { [string]: Point }, rivals: { Mob }): { [string]: string }
	local picks: { [string]: string } = {}
	local load: { [string]: number } = {}
	for _, mob in fighters do
		local slot = slots[mob.id]
		local best: Mob? = nil
		local bestScore = math.huge
		for _, rival in rivals do
			local score = dist(slot, rival.pos) + (load[rival.id] or 0) * FACE_LOAD_STUDS
			if rival.id == mob.engagedMobId then
				score -= FACE_KEEP_STUDS
			end
			if score < bestScore - EPSILON then
				best, bestScore = rival, score
			end
		end
		if best ~= nil then
			picks[mob.id] = best.id
			load[best.id] = (load[best.id] or 0) + 1
		end
	end
	return picks
end

local function part(states: States, view: View, battle: Battle, dt: number)
	local bodies: { Mob } = {}
	for _, id in sortedKeys(states) do
		for _, memberId in states[id].members do
			local mob = view.mob(memberId)
			if mob ~= nil and mob.hp > 0 then
				bodies[#bodies + 1] = mob
			end
		end
	end
	local step = battle.partStudsPerSec * dt
	local pushX: { [string]: number } = {}
	local pushZ: { [string]: number } = {}
	for index, mob in bodies do
		for other = index + 1, #bodies do
			local rival = bodies[other]
			local dx, dz = mob.pos.x - rival.pos.x, mob.pos.z - rival.pos.z
			local apart = math.sqrt(dx * dx + dz * dz)
			if apart < battle.bodyGapStuds then
				if apart <= EPSILON then
					local angle = index * 2.399
					dx, dz, apart = math.cos(angle), math.sin(angle), 1
				end
				local push = math.min(step, (battle.bodyGapStuds - apart) / 2)
				pushX[mob.id] = (pushX[mob.id] or 0) + dx / apart * push
				pushZ[mob.id] = (pushZ[mob.id] or 0) + dz / apart * push
				pushX[rival.id] = (pushX[rival.id] or 0) - dx / apart * push
				pushZ[rival.id] = (pushZ[rival.id] or 0) - dz / apart * push
			end
		end
		for _, person in view.people do
			local dx, dz = mob.pos.x - person.pos.x, mob.pos.z - person.pos.z
			local apart = math.sqrt(dx * dx + dz * dz)
			if person.alive and apart < battle.bodyGapStuds and apart > EPSILON then
				local push = math.min(step, battle.bodyGapStuds - apart)
				pushX[mob.id] = (pushX[mob.id] or 0) + dx / apart * push
				pushZ[mob.id] = (pushZ[mob.id] or 0) + dz / apart * push
			end
		end
	end
	for _, mob in bodies do
		local x, z = pushX[mob.id], pushZ[mob.id]
		if x ~= nil and z ~= nil then
			local length = math.sqrt(x * x + z * z)
			if length > EPSILON then
				local share = math.min(step, length) / length
				mob.pos = { x = mob.pos.x + x * share, y = mob.pos.y, z = mob.pos.z + z * share }
			end
		end
	end
end

local function reinforce(
	config: Config,
	spec: BandSpec,
	band: BandState,
	view: View,
	living: { [string]: { string } }
): { string }?
	local rule = config.reinforce
	if rule == nil or band.foe == nil or band.phase == "return" or spec.scoutFor ~= nil then
		return nil
	end
	local waves = band.waves or 0
	if waves >= rule.maxWaves or not witnessed(view, band.anchor, config.witnessSenseStuds) then
		return nil
	end
	local cap = if spec.skirmishFor ~= nil
		then WarBand.skirmishSize(config, view.people, band.realm)
		else WarBand.fillSize(config, view.people, band.realm)
	local total = 0
	for _, ids in living do
		total += #ids
	end
	local alive = #living[band.id]
	local count = math.min(math.min(band.size, cap) - alive, config.fill.budget - total, rule.waveSize * 2)
	if count < rule.waveSize or alive <= math.floor(band.size * config.routFraction) then
		return nil
	end
	local floor = musterProgress(config, spec, band.size)
	local at: Point? = nil
	for step = 0, 2 do
		local back = rule.backStuds * (1 + step / 2)
		local trail = band.trail
		local point = if trail ~= nil
			then Path.pointAt(trail, math.max(0, (band.trailS or 0) - back))
			else Path.pointAt(spec.path, math.max(floor, band.progress - back))
		if not witnessed(view, point, rule.clearStuds) then
			at = point
			break
		end
	end
	if at == nil then
		return nil
	end
	band.waves = waves + 1
	local heading = headingFor(spec, band, nil)
	for wave = 1, count do
		local index = #band.members + 1
		local slot = Path.slot(at, heading, wave + 1, config.columns, config.spacingStuds)
		local id = ("%s%s|%d|%d"):format(WarBand.WITNESS_PREFIX, band.id, band.sortie, index)
		local y = groundAt(config, slot.x, slot.z)
		view.spawn(id, band.id, spec.soldierMobId, band.realm, { x = slot.x, y = y, z = slot.z })
		band.members[index] = id
	end
	view.emit(("band_reinforce:%s:%d"):format(band.id, count))
	return WarBand.livingIds(band, view)
end

local function routeSpec(config: Config, spec: BandSpec): BandSpec
	local roadOf = spec.skirmishFor
	return if roadOf ~= nil then specOf(config, roadOf) else spec
end

local function afterClash(config: Config, spec: BandSpec, band: BandState, view: View, outcome: string): After
	local road = routeSpec(config, spec)
	if outcome ~= "lost" and COMBATANT[band.phase] == true then
		for index = if road == spec then band.station else 1, #road.stations do
			local station = road.stations[index]
			local lampId = station.lampId
			local lamp = if station.kind == "contest" and lampId ~= nil then view.beacon(lampId) else nil
			if lamp ~= nil then
				return { kind = "beacon", lampId = lampId, pos = lamp.pos, marching = road == spec }
			end
		end
		local siege = pressable(config, spec, view, band.realm)
		if siege ~= nil then
			return { kind = "keep", pos = siege.standAt, marching = road == spec }
		end
	end
	local home = spec.path[1]
	for _, other in config.bands do
		if other.realm == band.realm then
			home = other.path[1]
		end
	end
	return { kind = "camp", pos = { x = home.x, z = home.z }, marching = false }
end

local function settle(
	config: Config,
	band: BandState,
	clash: Clash,
	view: View,
	outcome: "won" | "lost" | "held",
	nowSec: number
)
	band.clash = nil
	if not clash.struck then
		return
	end
	local spec = specOf(config, band.id)
	local lampId: string? = nil
	for _, station in routeSpec(config, spec).stations do
		local lamp = if station.lampId ~= nil then view.beacon(station.lampId) else nil
		if lamp ~= nil and dist(lamp.pos, band.anchor) <= CLASH_PLACE_STUDS then
			lampId = station.lampId
		end
	end
	local result: Result = {
		atSec = nowSec,
		outcome = outcome,
		foeRealm = clash.foeRealm,
		foeFell = clash.foeFell,
		share = clash.share,
		at = { x = band.anchor.x, z = band.anchor.z },
		lampId = lampId,
		after = afterClash(config, spec, band, view, outcome),
	}
	band.result = result
	view.emit(("band_clash:%s:%s:%s"):format(band.id, outcome, clash.foeRealm))
end

function WarBand.broken(config: Config, band: BandState, living: number): boolean
	return band.routed
		or COMBATANT[band.phase] ~= true
		or living <= math.max(1, math.floor(band.size * config.routFraction))
end

local function countFallen(states: States, config: Config, fallen: BandState, mob: Mob)
	for _, other in states do
		local clash = other.clash
		if
			clash ~= nil
			and other.realm ~= fallen.realm
			and (clash.foe == fallen.id or dist(other.anchor, fallen.anchor) <= config.senseStuds)
		then
			clash.struck = true
			clash.foeFell += 1
			for actorId, damage in mob.damageByActor or {} do
				if damage > 0 then
					clash.share[actorId] = (clash.share[actorId] or 0) + 1
				end
			end
		end
	end
end

function WarBand.marchLook(bands: { BandSpec }, at: Point, ahead: number): Point?
	local nearest: BandSpec? = nil
	local reach = ahead
	for _, spec in bands do
		local away = dist(spec.path[1], at)
		if away <= reach then
			nearest = spec
			reach = away
		end
	end
	if nearest == nil then
		return nil
	end
	local toward = Path.pointAt(nearest.path, math.min(nearest.length, ahead))
	local away = dist(toward, at)
	if away <= EPSILON then
		return nil
	end
	return { x = (toward.x - at.x) / away, z = (toward.z - at.z) / away }
end

function WarBand.advance(config: Config, states: States, view: View, nowSec: number, dt: number, meleeAbilityId: string)
	local present = #view.people > 0
	local living: { [string]: { string } } = {}
	local arrived: { [string]: { Person } } = {}
	for _, id in sortedKeys(states) do
		local band = states[id]
		arrived[id] = arrivals(band, view)
		for _, memberId in sortedKeys(band.fell) do
			if nowSec - band.fell[memberId] >= config.corpseSec - EPSILON then
				view.remove(memberId)
			end
		end
		for _, memberId in band.members do
			local mob = view.mob(memberId)
			if mob ~= nil and mob.hp <= 0 and band.fell[memberId] == nil then
				band.fell[memberId] = nowSec
				view.emit(("band_fell:%s:%s"):format(band.id, memberId))
				countFallen(states, config, band, mob)
			end
		end
		living[id] = WarBand.livingIds(band, view)
		if present then
			band.emptySinceSec = nil
		elseif band.emptySinceSec == nil then
			band.emptySinceSec = nowSec
		end
	end

	for _, id in sortedKeys(states) do
		local band = states[id]
		local spec = specOf(config, id)
		local alive = living[id]
		local newcomers = arrived[id]
		if
			spec.skirmishFor == nil
			and spec.scoutFor == nil
			and #newcomers > 0
			and band.phase ~= "dormant"
			and band.phase ~= "muster"
		then
			local home = spec.path[1]
			local newcomerIds: { [string]: boolean } = {}
			for _, person in newcomers do
				newcomerIds[person.id] = true
			end
			if dist(band.anchor, home) > config.homeWatchStuds and not escorted(config, band, view, newcomerIds) then
				stand(band, view)
				band.phaseSinceSec = nowSec
				band.readyAtSec = nowSec + config.arrivalSortieSec
				band.wipedAtSec = nil
				band.standingDown = false
				band.routed = false
				alive = {}
				living[id] = alive
				view.emit(("band_recalled:%s:%s"):format(band.id, band.realm))
			end
		end
		if band.phase == "dormant" and (spec.skirmishFor ~= nil or spec.scoutFor ~= nil) then
			band.readyAtSec = nil
			continue
		end
		if band.phase == "dormant" then
			if present and band.readyAtSec == nil then
				band.readyAtSec = nowSec + spec.departDelaySec
			end
			local readyAt = band.readyAtSec
			if #newcomers > 0 and readyAt ~= nil and readyAt > nowSec + config.arrivalSortieSec then
				band.readyAtSec = nowSec + config.arrivalSortieSec
				view.emit(("band_called:%s:%s"):format(band.id, band.realm))
			end
			if present and band.readyAtSec ~= nil and nowSec >= band.readyAtSec - EPSILON then
				local scouting = if scoutsReady(config, states, spec)
					then WarBand.scoutSize(config, view.people, band.realm)
					else 0
				sortie(config, spec, band, view, nowSec, WarBand.fillSize(config, view.people, band.realm) - scouting)
				sendScouts(config, states, spec, view, nowSec, scouting)
				sendSkirmish(config, states, spec, view, nowSec)
				alive = WarBand.livingIds(band, view)
				living[id] = alive
			end
			continue
		end
		if #band.members > 0 and #alive == 0 then
			local wipedAt = band.wipedAtSec or nowSec
			band.wipedAtSec = wipedAt
			if nowSec - wipedAt >= config.corpseSec - EPSILON then
				stand(band, view)
				band.readyAtSec = math.max(band.readyAtSec or 0, nowSec + config.regroupSec)
				band.wipedAtSec = nil
				view.emit(("band_wiped:%s"):format(band.id))
			end
			continue
		end
		if
			band.phase ~= "return"
			and band.emptySinceSec ~= nil
			and nowSec - band.emptySinceSec >= config.standDownSec - EPSILON
		then
			band.phase = "return"
			band.standingDown = true
			band.foe = nil
			view.emit(("band_standdown:%s"):format(band.id))
		end
	end

	for _, id in sortedKeys(states) do
		local band = states[id]
		if not fights(config, band) or #living[id] == 0 then
			local broken = band.clash
			if broken ~= nil then
				local left = band.phase == "return" or (#band.members > 0 and #living[id] == 0)
				local foeGone = WarBand.broken(config, states[broken.foe], #living[broken.foe])
				band.clash = nil
				if left then
					settle(config, band, broken, view, if foeGone then "held" else "lost", nowSec)
				end
			end
			band.foe = nil
			band.deployedSec = nil
			continue
		end
		local previous = band.foe
		local best: string? = nil
		local bestDistance = config.senseStuds
		for _, otherId in sortedKeys(states) do
			local other = states[otherId]
			if other.realm ~= band.realm and fights(config, other) and #living[otherId] > 0 then
				local away = dist(band.anchor, other.anchor)
				if away < bestDistance - EPSILON then
					best = otherId
					bestDistance = away
				end
			end
		end
		band.foe = best
		band.deployedSec = if best == nil then nil else band.deployedSec or nowSec
		local clash = band.clash
		if best ~= nil then
			local foeRealm = states[best].realm
			if clash == nil then
				band.clash = { foe = best, foeRealm = foeRealm, foeFell = 0, struck = false, share = {} }
			else
				clash.foe = best
				clash.foeRealm = foeRealm
				clash.apartSinceSec = nil
			end
		elseif clash ~= nil then
			local foe = states[clash.foe]
			local apartSince = clash.apartSinceSec or nowSec
			clash.apartSinceSec = apartSince
			local beaten = WarBand.broken(config, foe, #living[clash.foe])
			local spent = WarBand.broken(config, band, #living[id])
			if beaten and not spent then
				settle(config, band, clash, view, "won", nowSec)
			elseif spent and not beaten then
				settle(config, band, clash, view, "lost", nowSec)
			elseif nowSec - apartSince >= WarBand.CLASH_APART_SEC - EPSILON then
				settle(config, band, clash, view, "held", nowSec)
			end
		end
		if best ~= nil and best ~= previous then
			view.emit(("band_contact:%s:%s"):format(band.id, best))
		end
	end

	for _, id in sortedKeys(states) do
		local band = states[id]
		local spec = specOf(config, id)
		local alive = living[id]
		if band.phase == "dormant" or #alive == 0 then
			continue
		end
		alive = thin(config, band, view, alive)
		living[id] = alive
		local fresh = reinforce(config, spec, band, view, living)
		if fresh ~= nil then
			alive = fresh
			living[id] = alive
		end
		if
			spec.scoutFor ~= nil
			and band.phase ~= "return"
			and WarBand.scoutSize(config, view.people, band.realm) <= 0
		then
			band.phase = "return"
			band.standingDown = true
			view.emit(("band_scout_recalled:%s"):format(band.id))
		end
		if band.foe ~= nil and band.phase ~= "return" and #alive <= math.floor(band.size * config.routFraction) then
			band.phase = "return"
			band.routed = true
			band.foe = nil
			view.emit(("band_routed:%s"):format(band.id))
		end
		local foeBand = if band.foe ~= nil then states[band.foe] else nil
		if band.phase == "muster" then
			if nowSec - band.phaseSinceSec >= config.musterSec - EPSILON then
				band.phase = "march"
				band.phaseSinceSec = nowSec
			end
		elseif band.phase == "march" then
			local station = spec.stations[band.station]
			local target = if station ~= nil then station.atS else spec.length
			local lagging = false
			local heading = headingFor(spec, band, nil)
			for index, memberId in band.members do
				local mob = view.mob(memberId)
				if mob ~= nil and mob.hp > 0 then
					local slot = Path.slot(band.anchor, heading, index, config.columns, config.spacingStuds)
					if dist(mob.pos, slot) > config.lagStuds then
						lagging = true
					end
				end
			end
			if foeBand == nil and not lagging then
				band.progress =
					math.min(target, band.progress + (spec.marchStudsPerSec or config.marchStudsPerSec) * dt)
			end
			band.anchor = Path.pointAt(spec.path, band.progress)
			if band.progress >= target - EPSILON then
				if station == nil then
					local siege = pressable(config, spec, view, band.realm)
					band.phase = if siege ~= nil then "siege" else "return"
					if siege ~= nil then
						local roads = config.roads
						band.trail = if roads ~= nil
							then Path.alongRoads(roads, band.anchor, siege.standAt)
							else { band.anchor, siege.standAt }
						band.trailS = 0
						view.emit(("band_siege:%s:%s"):format(band.id, band.realm))
					end
				else
					band.phase = station.kind
				end
				band.stationSec = 0
				band.riteSec = 0
				band.phaseSinceSec = nowSec
			end
		elseif band.phase == "contest" then
			local station = spec.stations[band.station]
			local lamp = if station ~= nil and station.lampId ~= nil then view.beacon(station.lampId) else nil
			if station == nil or lamp == nil or not lamp.active then
				advanceStation(band, nowSec)
			elseif lamp.holder == band.realm and lamp.stage <= 1 then
				advanceStation(band, nowSec)
			else
				if foeBand == nil then
					band.stationSec += dt
				end
				local steady = #alive >= config.riteMinMembers
					and foeBand == nil
					and not lamp.ritualOpen
					and not hostileNear(view, lamp.pos, lamp.radius, band.realm)
					and witnessed(view, lamp.pos, config.witnessSenseStuds)
				if steady then
					band.riteSec += dt
				end
				if band.riteSec >= lamp.riteSec * config.riteScale - EPSILON then
					view.light(assert(station.lampId), band.realm, WarBand.witnessId(band.id))
					advanceStation(band, nowSec)
				elseif band.stationSec >= config.contestPatienceSec - EPSILON then
					advanceStation(band, nowSec)
				end
			end
		elseif band.phase == "hold" then
			local station = spec.stations[band.station]
			if station == nil then
				band.phase = "return"
			else
				if foeBand == nil then
					band.stationSec += dt
				end
				if band.stationSec >= (station.sec or 0) - EPSILON then
					advanceStation(band, nowSec)
				end
			end
		elseif band.phase == "siege" then
			local siege = pressable(config, spec, view, band.realm)
			if foeBand == nil then
				band.stationSec += dt
			end
			if siege == nil or band.stationSec >= (config.siegeSec or 0) - EPSILON then
				releaseCrew(band, view)
				band.phase = "return"
				band.phaseSinceSec = nowSec
				view.emit(("band_siege_end:%s:%s"):format(band.id, if siege == nil then "stood_down" else "timed_out"))
			else
				local trail = band.trail or { band.anchor, siege.standAt }
				band.trail = trail
				band.trailS = math.min(Path.length(trail), (band.trailS or 0) + config.marchStudsPerSec * dt)
				band.anchor = Path.pointAt(trail, band.trailS or 0)
			end
		elseif band.phase == "return" and band.trail ~= nil then
			local trail = band.trail
			assert(trail ~= nil, "a returning band with a trail has one")
			band.trailS = math.max(0, (band.trailS or 0) - config.returnStudsPerSec * dt)
			band.anchor = Path.pointAt(trail, band.trailS or 0)
			if (band.trailS or 0) <= EPSILON then
				band.trail = nil
				band.trailS = nil
			end
		elseif band.phase == "return" then
			band.progress = math.max(0, band.progress - config.returnStudsPerSec * dt)
			band.anchor = Path.pointAt(spec.path, band.progress)
			local home = band.progress <= musterProgress(config, spec, band.size) + config.arriveStuds
			if home and spec.skirmishFor ~= nil and WarBand.inSight(config, band, view) then
				if not band.lingering then
					band.lingering = true
					view.emit(("band_unseen_wait:%s"):format(band.id))
				end
			elseif home then
				stand(band, view)
				band.phaseSinceSec = nowSec
				band.readyAtSec = if band.standingDown then nil else band.readyAtSec
				band.standingDown = false
				band.routed = false
				view.emit(("band_home:%s"):format(band.id))
			end
		end
	end

	for _, id in sortedKeys(states) do
		local band = states[id]
		local spec = specOf(config, id)
		if band.phase == "dormant" then
			continue
		end
		local foeBand = if band.foe ~= nil then states[band.foe] else nil
		local heading = headingFor(spec, band, if foeBand ~= nil then foeBand.anchor else nil)
		local picks: { [string]: string } = {}
		local siege = if band.phase == "siege" and foeBand == nil
			then pressable(config, spec, view, band.realm)
			else nil
		local rivals: { Mob } = if foeBand ~= nil
			then rivalsOf(config, view, band, states)
			elseif siege ~= nil then siege.wardens
			else {}
		local operatorId, loaderId = nil, nil
		local crewPad: SiegePad? = nil
		if siege ~= nil and #siege.wardens == 0 then
			operatorId, loaderId = WarBand.siegeCrew(band, view, spec)
			crewPad = siege.pads[1]
			for _, pad in siege.pads do
				if siege.engine ~= nil and pad.id == siege.engine.padId then
					crewPad = pad
				end
			end
		end
		if #rivals > 0 then
			local free: { Mob } = {}
			for _, memberId in band.members do
				local mob = view.mob(memberId)
				if mob ~= nil and mob.hp > 0 and mob.targetActorId == "" and mob.mobId ~= spec.menderMobId then
					free[#free + 1] = mob
				end
			end
			local line = if foeBand ~= nil then config.line else nil
			picks = WarBand.pairOff(
				free,
				rivals,
				config.senseStuds,
				{ x = -heading.z, z = heading.x },
				if line ~= nil then line.lateralWeight else 0
			)
		end
		local deployed = band.deployedSec
		local line = config.line
		local battle = battleOf(config)
		local front = if battle ~= nil and foeBand ~= nil then WarBand.frontFor(band, foeBand, battle, nowSec) else nil
		local slots: { [string]: Point } = {}
		local fronts: { [string]: boolean } = {}
		if front ~= nil and battle ~= nil and line ~= nil then
			local fighters: { Mob } = {}
			local menders: { Mob } = {}
			for _, memberId in band.members do
				local mob = view.mob(memberId)
				if mob ~= nil and mob.hp > 0 and mob.targetActorId == "" then
					local row = if mob.mobId == spec.menderMobId then menders else fighters
					row[#row + 1] = mob
				end
			end
			slots, fronts = WarBand.ranks(spec, fighters, menders, front, line, battle)
			local facing: { Mob } = {}
			for _, mob in fighters do
				if fronts[mob.id] then
					facing[#facing + 1] = mob
				end
			end
			picks = WarBand.faceOff(facing, slots, rivals)
		end
		local formSlack = if line ~= nil
				and foeBand ~= nil
				and deployed ~= nil
				and nowSec - deployed < line.formSec
			then line.formSlackStuds
			else nil
		for index, memberId in band.members do
			local mob = view.mob(memberId)
			if mob ~= nil and mob.hp > 0 then
				mob.pos.y = groundAt(config, mob.pos.x, mob.pos.z) or mob.pos.y
			end
			if mob == nil or mob.hp <= 0 or mob.targetActorId ~= "" then
				continue
			end
			if mob.mobId == spec.menderMobId then
				mob.engagedMobId = nil
				local slot = formation(config, band, foeBand, heading, index)
				local behind = if foeBand ~= nil and config.line ~= nil then config.line.spacingStuds * 2 else 0
				mob.origin = slots[mob.id] or { x = slot.x - heading.x * behind, z = slot.z - heading.z * behind }
				mend(config, band, view, mob, dt)
				continue
			end
			local stats = view.stats(mob.mobId)
			local strikeReach = if battle ~= nil and foeBand ~= nil then battle.reachStuds else stats.meleeRange
			local pending = mob.pendingAbility
			if pending ~= nil then
				local victim = view.mob(pending.targetActorId)
				if victim == nil or victim.hp <= 0 or dist(mob.pos, victim.pos) > strikeReach + 3 then
					mob.pendingAbility = nil
				else
					mob.origin = { x = mob.pos.x, z = mob.pos.z }
					pending.remainingSec -= dt
					if pending.remainingSec <= EPSILON then
						mob.pendingAbility = nil
						local blow = WarBand.blowAmount(battle, mob.id, stats.meleeDamage, nowSec)
						victim.hp = math.max(0, victim.hp - blow)
						view.emit(("melee:%s:%s:%d:%d"):format(mob.id, victim.id, blow, victim.hp))
						view.emit(("band_strike:%s:%s"):format(mob.id, victim.id))
						for _, party in { band.clash, if foeBand ~= nil then foeBand.clash else nil } do
							party.struck = true
						end
					end
					continue
				end
			end
			local pickedId = picks[mob.id]
			local target = if pickedId ~= nil then view.mob(pickedId) else nil
			local ranked = slots[mob.id]
			local slot = ranked or formation(config, band, foeBand, heading, index)
			local reach = strikeReach * config.engageReachFraction
			local holds = false
			if ranked ~= nil and battle ~= nil and front ~= nil and target ~= nil then
				local gap = dist(ranked, target.pos)
				if not fronts[mob.id] or gap > strikeReach + battle.flankStuds then
					target = nil
				else
					holds = front.breaking or gap <= strikeReach + 0.4
				end
			end
			if target ~= nil and formSlack ~= nil and mob.engagedMobId ~= target.id then
				local formed = dist(mob.pos, slot) <= formSlack
				if not formed and dist(mob.pos, target.pos) > strikeReach * 3 then
					target = nil
				end
			end
			if target == nil then
				mob.engagedMobId = nil
				local station = if crewPad == nil
					then nil
					elseif memberId == operatorId then crewPad.operatorAt
					elseif memberId == loaderId then crewPad.loaderAt
					else nil
				mob.origin = if station ~= nil then { x = station.x, z = station.z } else { x = slot.x, z = slot.z }
				continue
			end
			mob.engagedMobId = target.id
			local away = dist(mob.pos, target.pos)
			local others: { Point } = {}
			for _, allyId in band.members do
				local ally = view.mob(allyId)
				if allyId ~= mob.id and ally ~= nil and ally.hp > 0 then
					others[#others + 1] = ally.origin or ally.pos
				end
			end
			for _, rival in rivals do
				if rival.id ~= target.id then
					others[#others + 1] = rival.origin or rival.pos
				end
			end
			mob.origin = if holds
				then { x = slot.x, z = slot.z }
				else WarBand.standPoint(mob.pos, target.pos, reach, others, config.pairGapStuds)
			local cooldown = math.max(0, (mob.attackCooldownSec or 0) - dt)
			mob.attackCooldownSec = cooldown
			if away <= strikeReach + 0.5 and cooldown <= 0 and not WarBand.awaitsBlow(mob, target) then
				mob.attackCooldownSec = stats.attackEverySec * (if battle ~= nil then battle.tempoScale else 1)
				local windup = math.max(0.1, stats.meleeWindupSec)
				mob.pendingAbility =
					{ abilityId = meleeAbilityId, remainingSec = windup, totalSec = windup, targetActorId = target.id }
				view.emit(("melee_windup:%s:%s"):format(mob.id, target.id))
			end
		end
		if siege ~= nil and crewPad ~= nil and operatorId ~= nil and loaderId ~= nil then
			local operator, loader = view.mob(operatorId), view.mob(loaderId)
			if
				operator ~= nil
				and loader ~= nil
				and dist(operator.pos, crewPad.operatorAt) <= CREW_REACH_STUDS
				and dist(loader.pos, crewPad.loaderAt) <= CREW_REACH_STUDS
			then
				workRam(siege, band, view, operatorId, loaderId)
			end
		end
	end
	local battle = battleOf(config)
	if battle ~= nil then
		part(states, view, battle, dt)
	end
end

return table.freeze(WarBand)
