--!strict
--!native

local Hearth = require("./hearth")

export type Point = { x: number, y: number, z: number }
export type Anchor<F> = { position: Point, frame: F }
export type Observation = { position: Point?, alive: boolean, inCombat: boolean }
export type Status = { bindName: string?, bindZoneId: string?, hearthReadyAt: number, returning: boolean }

export type Rules = {
	read destination: (zoneId: unknown, npcId: unknown) -> Hearth.Destination?,
	read homeZone: (faction: unknown) -> string?,
	read normalize: (raw: unknown) -> Hearth.State,
	read bind: (
		state: unknown,
		zoneId: unknown,
		npcId: unknown,
		distance: unknown,
		alive: boolean
	) -> (Hearth.BoundState?, string?),
	read hearth: (state: unknown, now: unknown, alive: boolean, inCombat: boolean) -> (Hearth.BoundState?, string?),
	read arrived: (state: unknown) -> Hearth.State,
}

export type Dependencies<P, C, R, B, F, S> = {
	rules: Rules,
	present: (P) -> boolean,
	context: (P) -> C?,
	record: (C) -> R?,
	body: (P) -> B?,
	admit: (R) -> string?,
	travel: (R) -> unknown,
	withTravel: (R, unknown) -> R,
	faction: (R) -> unknown,
	update: (C, (R) -> R) -> (),
	save: (C) -> boolean,
	zoneId: () -> string,
	observe: (P, B, zoneId: string) -> Observation?,
	restriction: ((P, zoneId: string) -> string?)?,
	departsFrom: ((zoneId: string) -> boolean)?,
	anchor: (zoneId: string, npcId: string) -> Anchor<F>?,
	place: (B, F) -> (),
	depart: (P, zoneId: string) -> boolean,
	clock: () -> number,
	resumes: ((departed: C, current: C, snapshot: S) -> boolean)?,
	notify: ((P, accepted: boolean, reason: string, remainingSec: number) -> ())?,
}

export type Host<P, S> = {
	read bind: (P, npcId: unknown) -> (boolean, string),
	read hearth: (P) -> (boolean, string),
	read resume: (P) -> (boolean, string),
	read status: (P) -> Status,
	read recover: (P, snapshot: S?) -> (),
	read forget: (P) -> (),
}

local function distance(a: Point, b: Point): number
	local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
	return math.sqrt(x * x + y * y + z * z)
end

local System = {}

function System.new<P, C, R, B, F, S>(deps: Dependencies<P, C, R, B, F, S>): Host<P, S>
	local rules = deps.rules
	local busy: { [P]: boolean } = {}
	local departures: { [P]: { context: C, travel: Hearth.State } } = {}

	local function current(subject: P): (C?, R?, B?, string?)
		if not deps.present(subject) then
			return nil, nil, nil, "player_absent"
		end
		local context = deps.context(subject)
		local record = if context ~= nil then deps.record(context) else nil
		local body = deps.body(subject)
		if context == nil or record == nil or body == nil then
			return nil, nil, nil, "character_unavailable"
		end
		local fault = deps.admit(record)
		if fault ~= nil then
			return nil, nil, nil, fault
		end
		return context, record, body, nil
	end

	local function setTravel(context: C, record: R, travel: unknown): boolean
		deps.update(context, function(source: R): R
			return deps.withTravel(source, travel)
		end)
		local accepted, saved = pcall(deps.save, context)
		if accepted and saved == true then
			return true
		end
		local prior = deps.travel(record)
		deps.update(context, function(source: R): R
			return deps.withTravel(source, prior)
		end)
		return false
	end

	local function status(subject: P): Status
		local context = if deps.present(subject) then deps.context(subject) else nil
		local record = if context ~= nil then deps.record(context) else nil
		local state = rules.normalize(if record ~= nil then deps.travel(record) else nil)
		local bound = state.bind
		local destination = if bound ~= nil then rules.destination(bound.zoneId, bound.npcId) else nil
		return {
			bindName = if destination ~= nil then destination.name else nil,
			bindZoneId = if bound ~= nil then bound.zoneId else nil,
			hearthReadyAt = state.hearthReadyAt,
			returning = state.returningTo ~= nil,
		}
	end

	local function bind(subject: P, npcId: unknown): (boolean, string)
		local context, record, body, fault = current(subject)
		if context == nil or record == nil or body == nil then
			return false, fault or "character_unavailable"
		end
		local zoneId = deps.zoneId()
		local destination = rules.destination(zoneId, npcId)
		if destination == nil or npcId ~= destination.npcId or rules.homeZone(deps.faction(record)) ~= zoneId then
			return false, "destination_invalid"
		end
		local anchor = deps.anchor(zoneId, destination.npcId)
		local seen = deps.observe(subject, body, zoneId)
		local position = if seen ~= nil then seen.position else nil
		if anchor == nil or seen == nil or position == nil then
			return false, "anchor_unavailable"
		end
		local prior = rules.normalize(deps.travel(record))
		local travel, reason = rules.bind(prior, zoneId, npcId, distance(position, anchor.position), seen.alive)
		if travel == nil then
			return false, reason or "destination_invalid"
		end
		if prior.bind ~= nil and prior.bind.zoneId == travel.bind.zoneId and prior.bind.npcId == travel.bind.npcId then
			return true, "already_bound"
		end
		if not setTravel(context, record, travel) then
			return false, "persistence_unavailable"
		end
		if not deps.present(subject) or deps.context(subject) ~= context then
			return false, "session_changed"
		end
		return true, "bound"
	end

	local function recover(subject: P, snapshot: S?)
		local departure = departures[subject]
		if departure == nil then
			return
		end
		local context, record = current(subject)
		if context == nil or record == nil then
			return
		end
		if snapshot == nil then
			if context ~= departure.context then
				return
			end
		else
			local resumes = deps.resumes
			if resumes == nil or not resumes(departure.context, context, snapshot) then
				return
			end
		end
		if setTravel(context, record, departure.travel) then
			departures[subject] = nil
		end
	end

	local function allowed(subject: P, record: R, body: B): string?
		local zoneId = deps.zoneId()
		local seen = deps.observe(subject, body, zoneId)
		if seen == nil then
			return "actor_unavailable"
		end
		local restriction = deps.restriction
		local restricted = if restriction ~= nil then restriction(subject, zoneId) else nil
		if restricted ~= nil then
			return restricted
		end
		if not seen.alive then
			return "not_alive"
		end
		if seen.inCombat then
			return "in_combat"
		end
		local travel = rules.normalize(deps.travel(record))
		local bound = travel.bind
		if bound == nil then
			return "bind_missing"
		end
		if bound.zoneId ~= rules.homeZone(deps.faction(record)) then
			return "destination_invalid"
		end
		local departsFrom = deps.departsFrom
		if zoneId ~= bound.zoneId and (departsFrom == nil or not departsFrom(zoneId)) then
			return "destination_unavailable"
		end
		return nil
	end

	local function finishReturn(subject: P, context: C, record: R, body: B): (boolean, string)
		local travel = rules.normalize(deps.travel(record))
		local destination = travel.returningTo
		if destination == nil then
			return false, "return_not_pending"
		end
		if destination.zoneId ~= deps.zoneId() then
			local accepted = deps.depart(subject, destination.zoneId)
			return accepted, if accepted then "departing" else "departure_unavailable"
		end
		local anchor = deps.anchor(destination.zoneId, destination.npcId)
		if anchor == nil then
			return false, "anchor_unavailable"
		end
		if deps.context(subject) ~= context or deps.body(subject) ~= body then
			return false, "session_changed"
		end
		local refusal = allowed(subject, record, body)
		if refusal ~= nil then
			return false, refusal
		end
		if not pcall(deps.place, body, anchor.frame) then
			return false, "return_pending"
		end
		if not setTravel(context, record, rules.arrived(travel)) then
			return false, "return_pending"
		end
		departures[subject] = nil
		return true, "arrived"
	end

	local function hearth(subject: P): (boolean, string)
		local context, record, body, fault = current(subject)
		if context == nil or record == nil or body == nil then
			return false, fault or "character_unavailable"
		end
		local refusal = allowed(subject, record, body)
		if refusal ~= nil then
			return false, refusal
		end
		local pending = rules.normalize(deps.travel(record)).returningTo
		if pending ~= nil then
			if pending.zoneId == deps.zoneId() then
				return finishReturn(subject, context, record, body)
			end
			return false, "return_pending"
		end
		local travel, reason = rules.hearth(deps.travel(record), deps.clock(), true, false)
		if travel == nil then
			return false, reason or "bind_missing"
		end
		if travel.bind.zoneId == deps.zoneId() and deps.anchor(travel.bind.zoneId, travel.bind.npcId) == nil then
			return false, "anchor_unavailable"
		end
		departures[subject] = { context = context, travel = rules.normalize(deps.travel(record)) }
		if not setTravel(context, record, travel) then
			departures[subject] = nil
			return false, "persistence_unavailable"
		end
		local updated = deps.record(context)
		if updated == nil then
			return false, "session_changed"
		end
		local ok, result = finishReturn(subject, context, updated, body)
		if not ok and result ~= "return_pending" then
			recover(subject, nil)
		end
		return ok, result
	end

	local function resume(subject: P): (boolean, string)
		local context, record, body, fault = current(subject)
		if context == nil or record == nil or body == nil then
			return false, fault or "character_unavailable"
		end
		local refusal = allowed(subject, record, body)
		if refusal ~= nil then
			return false, refusal
		end
		return finishReturn(subject, context, record, body)
	end

	local function request(subject: P, action: (P, unknown) -> (boolean, string), argument: unknown): (boolean, string)
		local notify = deps.notify
		if busy[subject] then
			if notify ~= nil then
				notify(subject, false, "request_pending", 0)
			end
			return false, "request_pending"
		end
		busy[subject] = true
		local accepted, ok, reason = pcall(action, subject, argument)
		busy[subject] = nil
		local done = accepted and ok == true
		local why = if accepted and type(reason) == "string" then reason else "request_failed"
		if notify ~= nil then
			notify(subject, done, why, math.max(0, status(subject).hearthReadyAt - deps.clock()))
		end
		return done, why
	end

	return table.freeze({
		bind = function(subject: P, npcId: unknown): (boolean, string)
			return request(subject, bind, npcId)
		end,
		hearth = function(subject: P): (boolean, string)
			return request(subject, function(target: P): (boolean, string)
				return hearth(target)
			end, nil)
		end,
		resume = function(subject: P): (boolean, string)
			return request(subject, function(target: P): (boolean, string)
				return resume(target)
			end, nil)
		end,
		status = status,
		recover = recover,
		forget = function(subject: P)
			busy[subject] = nil
			departures[subject] = nil
		end,
	})
end

function System.debounce<P>(intervalSec: number): (subject: P, now: number) -> boolean
	local last: { [P]: number } = {}
	return function(subject: P, now: number): boolean
		if now - (last[subject] or -math.huge) < intervalSec then
			return false
		end
		last[subject] = now
		return true
	end
end

return table.freeze(System)
