--!strict

local Value = require("../../kernel/value")

export type Calendar = (now: number) -> (number, number)
export type Schedule = { length: number?, offset: number?, calendar: Calendar? }
export type Activity = { schedule: Schedule?, scheduleId: string?, limit: number, partyLimit: number? }
export type Config = {
	activities: { [string]: Activity },
	schedules: { [string]: Schedule }?,
	maxEntries: number,
	maxRuns: number,
}
export type Entry = { periodStart: number, resetsAt: number, runIds: { string } }
export type Record = { entries: { [string]: Entry } }
export type Scope = "character" | "party"
export type Window = { periodStart: number, resetsAt: number }
export type Status = {
	used: number,
	limit: number,
	remaining: number,
	periodStart: number,
	resetsAt: number,
	saved: boolean,
}
export type Subject = { id: string, record: Record }
export type Request = {
	activityId: string,
	runId: string,
	now: number,
	roster: { string },
	members: { [string]: Record },
	party: Subject?,
}
export type Admitted = {
	ok: true,
	periodStart: number,
	resetsAt: number,
	spends: { string },
	partySpends: boolean,
}
export type Refused = { ok: false, reason: string, subjectId: string?, resetsAt: number? }
export type Admission = Admitted | Refused

type Resolved = { schedule: Schedule, limit: number, partyLimit: number? }

local ID_LIMIT = 128
local MAX_WHOLE = 9007199254740991
local ENTRY_FIELDS: { [string]: boolean } = Value.freezeDeep({ periodStart = true, resetsAt = true, runIds = true })

local Lockout = {}

local function checkSchedule(schedule: Schedule, name: string)
	local calendar, length, offset = schedule.calendar, schedule.length, schedule.offset
	if calendar ~= nil then
		assert(type(calendar) == "function" and length == nil and offset == nil, "invalid " .. name)
	else
		assert(Value.finite(length) and length ~= nil and length > 0 and Value.finite(offset), "invalid " .. name)
	end
end

local function duplicate(entry: Entry): Entry
	return { periodStart = entry.periodStart, resetsAt = entry.resetsAt, runIds = table.clone(entry.runIds) }
end

local function clone(record: Record): Record
	local entries: { [string]: Entry } = {}
	for id, entry in record.entries do
		entries[id] = duplicate(entry)
	end
	return { entries = entries }
end

local function size(record: Record): number
	local count = 0
	for _ in record.entries do
		count += 1
	end
	return count
end

local function span(periodStart: number, resetsAt: number): Window
	return Value.freezeDeep({ periodStart = periodStart, resetsAt = resetsAt })
end

function Lockout.empty(): Record
	return Value.freezeDeep({ entries = {} })
end

function Lockout.window(schedule: Schedule, now: number): (Window?, string?)
	checkSchedule(schedule, "schedule")
	if not Value.finite(now) then
		return nil, "clock_invalid"
	end
	local calendar = schedule.calendar
	if calendar ~= nil then
		local periodStart, resetsAt = calendar(now)
		if not Value.finite(periodStart) or not Value.finite(resetsAt) or periodStart > now or now >= resetsAt then
			return nil, "calendar_invalid"
		end
		return span(periodStart, resetsAt), nil
	end
	local length, offset = schedule.length or 0, schedule.offset or 0
	local periodStart = offset + math.floor((now - offset) / length) * length
	local resetsAt = periodStart + length
	if not Value.finite(periodStart) or periodStart > now or now >= resetsAt then
		return nil, "clock_invalid"
	end
	return span(periodStart, resetsAt), nil
end

function Lockout.rules(config: Config)
	local maxEntries, maxRuns = config.maxEntries, config.maxRuns
	assert(Value.whole(maxEntries, 1, MAX_WHOLE) ~= nil, "invalid entry bound")
	assert(Value.whole(maxRuns, 1, MAX_WHOLE) ~= nil, "invalid run bound")

	local schedules: { [string]: Schedule } = {}
	for id, schedule in config.schedules or {} do
		assert(Value.identifier(id, ID_LIMIT) ~= nil, "invalid schedule id")
		checkSchedule(schedule, "schedule " .. id)
		schedules[id] = table.clone(schedule)
	end

	local function scheduleOf(id: string, activity: Activity): Schedule
		local own, shared = activity.schedule, activity.scheduleId
		assert((own == nil) ~= (shared == nil), "activity " .. id .. " needs one schedule")
		if own ~= nil then
			checkSchedule(own, "schedule of activity " .. id)
			return table.clone(own)
		end
		local found = if shared ~= nil then schedules[shared] else nil
		assert(found ~= nil, "unknown schedule of activity " .. id)
		return found
	end

	local activities: { [string]: Resolved } = {}
	for id, activity in config.activities do
		assert(Value.identifier(id, ID_LIMIT) ~= nil, "invalid activity id")
		assert(Value.whole(activity.limit, 1, maxRuns) ~= nil, "invalid limit of activity " .. id)
		local partyLimit = activity.partyLimit
		assert(
			partyLimit == nil or Value.whole(partyLimit, 1, maxRuns) ~= nil,
			"invalid party limit of activity " .. id
		)
		activities[id] = { schedule = scheduleOf(id, activity), limit = activity.limit, partyLimit = partyLimit }
	end

	local function windowOf(activityId: string, now: number): (Window?, string?)
		local activity = activities[activityId]
		if activity == nil then
			return nil, "activity_unknown"
		end
		return Lockout.window(activity.schedule, now)
	end

	local function sweep(record: Record, now: number): Record
		local timed = Value.finite(now)
		local out: Record = { entries = {} }
		for id, entry in record.entries do
			if #entry.runIds > 0 and not (timed and now >= entry.resetsAt) then
				out.entries[id] = duplicate(entry)
			end
		end
		return out
	end

	local function prune(record: Record, now: number): Record
		return Value.freezeDeep(sweep(record, now))
	end

	local function place(
		record: Record,
		activityId: string,
		runId: string,
		now: number,
		scope: Scope?
	): (Record?, string?, Window?, boolean)
		if Value.opaque(runId, ID_LIMIT) == nil then
			return nil, "run_invalid", nil, false
		end
		local activity = activities[activityId]
		if activity == nil then
			return nil, "activity_unknown", nil, false
		end
		local limit = if scope == "party" then activity.partyLimit else activity.limit
		if limit == nil then
			return nil, "party_unlimited", nil, false
		end
		local window, reason = Lockout.window(activity.schedule, now)
		if window == nil then
			return nil, reason, nil, false
		end
		local out = clone(record)
		local entry = out.entries[activityId]
		if entry ~= nil and #entry.runIds > 0 then
			if table.find(entry.runIds, runId) ~= nil then
				return Value.freezeDeep(out), nil, nil, false
			end
			if now < entry.periodStart then
				return nil, "period_ahead", span(entry.periodStart, entry.resetsAt), false
			end
			if now < entry.resetsAt then
				if #entry.runIds >= limit then
					return nil, "locked", span(entry.periodStart, entry.resetsAt), false
				end
				table.insert(entry.runIds, runId)
				return Value.freezeDeep(out), nil, nil, true
			end
		end
		out.entries[activityId] = { periodStart = window.periodStart, resetsAt = window.resetsAt, runIds = { runId } }
		if size(out) > maxEntries then
			out = sweep(out, now)
			if size(out) > maxEntries then
				return nil, "entries_full", window, false
			end
		end
		return Value.freezeDeep(out), nil, nil, true
	end

	local function copy(raw: unknown): (Record?, string?)
		local data = Value.record(raw, { entries = true }, true)
		if data == nil or Value.hasMetatable(data.entries) then
			return nil, "record_invalid"
		end
		local source = Value.raw(data.entries)
		if source == nil then
			return nil, "record_invalid"
		end
		local entries: { [string]: Entry } = {}
		local count = 0
		for id, rawEntry in source do
			local activityId = Value.identifier(id, ID_LIMIT)
			local entry = Value.record(rawEntry, ENTRY_FIELDS, true)
			if activityId == nil or entry == nil then
				return nil, "entry_invalid"
			end
			count += 1
			if count > maxEntries then
				return nil, "entries_full"
			end
			local periodStart, resetsAt = entry.periodStart, entry.resetsAt
			local runs = Value.dense(entry.runIds, maxRuns)
			if
				type(periodStart) ~= "number"
				or type(resetsAt) ~= "number"
				or not Value.finite(periodStart)
				or not Value.finite(resetsAt)
				or resetsAt <= periodStart
				or runs == nil
			then
				return nil, "entry_invalid"
			end
			local runIds: { string } = {}
			for _, rawRun in runs do
				local runId = Value.opaque(rawRun, ID_LIMIT)
				if runId == nil or table.find(runIds, runId) ~= nil then
					return nil, "entry_invalid"
				end
				table.insert(runIds, runId)
			end
			entries[activityId] = { periodStart = periodStart, resetsAt = resetsAt, runIds = runIds }
		end
		return Value.freezeDeep({ entries = entries }), nil
	end

	local function status(
		record: Record,
		activityId: string,
		runId: string?,
		now: number,
		scope: Scope?
	): (Status?, string?)
		local activity = activities[activityId]
		if activity == nil then
			return nil, "activity_unknown"
		end
		local limit = if scope == "party" then activity.partyLimit else activity.limit
		if limit == nil then
			return nil, "party_unlimited"
		end
		local window, reason = Lockout.window(activity.schedule, now)
		if window == nil then
			return nil, reason
		end
		local used, saved = 0, false
		local entry = record.entries[activityId]
		if entry ~= nil and #entry.runIds > 0 then
			if now < entry.periodStart then
				return nil, "period_ahead"
			end
			saved = runId ~= nil and table.find(entry.runIds, runId) ~= nil
			if now < entry.resetsAt then
				used = #entry.runIds
				window = span(entry.periodStart, entry.resetsAt)
			end
		end
		return Value.freezeDeep({
			used = used,
			limit = limit,
			remaining = math.max(0, limit - used),
			periodStart = window.periodStart,
			resetsAt = window.resetsAt,
			saved = saved,
		}),
			nil
	end

	local function commit(
		record: Record,
		activityId: string,
		runId: string,
		now: number,
		scope: Scope?
	): (Record?, string?)
		local out, reason = place(record, activityId, runId, now, scope)
		return out, reason
	end

	local function release(record: Record, activityId: string, runId: string, now: number): (Record?, string?)
		local window, reason = windowOf(activityId, now)
		if window == nil then
			return nil, reason
		end
		local out = clone(record)
		local entry = out.entries[activityId]
		if entry ~= nil then
			if #entry.runIds > 0 and now < entry.periodStart then
				return nil, "period_ahead"
			end
			local index = table.find(entry.runIds, runId)
			if index ~= nil then
				table.remove(entry.runIds, index)
			end
			if #entry.runIds == 0 then
				out.entries[activityId] = nil
			end
		end
		return Value.freezeDeep(out), nil
	end

	local function refuse(reason: string, subjectId: string?, window: Window?): Refused
		local refused: Refused = {
			ok = false,
			reason = reason,
			subjectId = subjectId,
			resetsAt = if window ~= nil then window.resetsAt else nil,
		}
		return Value.freezeDeep(refused)
	end

	local function admit(request: Request): Admission
		local activityId, runId, now = request.activityId, request.runId, request.now
		if Value.opaque(runId, ID_LIMIT) == nil then
			return refuse("run_invalid", nil, nil)
		end
		local activity = activities[activityId]
		if activity == nil then
			return refuse("activity_unknown", nil, nil)
		end
		local window, windowReason = Lockout.window(activity.schedule, now)
		if window == nil then
			return refuse(windowReason or "clock_invalid", nil, nil)
		end
		local roster = Value.dense(request.roster, MAX_WHOLE)
		if roster == nil or #roster == 0 then
			return refuse("roster_invalid", nil, window)
		end
		local seen: { [string]: boolean } = {}
		local subjectIds: { string } = {}
		for _, rawId in roster do
			local subjectId = Value.opaque(rawId, ID_LIMIT)
			if subjectId == nil or seen[subjectId] then
				return refuse("roster_invalid", nil, window)
			end
			seen[subjectId] = true
			table.insert(subjectIds, subjectId)
		end
		local party = request.party
		if activity.partyLimit ~= nil and party == nil then
			return refuse("party_missing", nil, window)
		end
		local spends: { string } = {}
		for _, subjectId in subjectIds do
			local record = request.members[subjectId]
			if record == nil then
				return refuse("member_missing", subjectId, window)
			end
			local placed, reason, own, spent = place(record, activityId, runId, now, "character")
			if placed == nil then
				return refuse(reason or "locked", subjectId, own or window)
			end
			if spent then
				table.insert(spends, subjectId)
			end
		end
		local partySpends = false
		if party ~= nil and activity.partyLimit ~= nil then
			local placed, reason, own, spent = place(party.record, activityId, runId, now, "party")
			if placed == nil then
				return refuse(
					if reason == "locked" then "party_locked" else reason or "party_locked",
					party.id,
					own or window
				)
			end
			partySpends = spent
		end
		local admitted: Admitted = {
			ok = true,
			periodStart = window.periodStart,
			resetsAt = window.resetsAt,
			spends = spends,
			partySpends = partySpends,
		}
		return Value.freezeDeep(admitted)
	end

	return table.freeze({
		empty = Lockout.empty,
		copy = copy,
		prune = prune,
		window = windowOf,
		status = status,
		admit = admit,
		commit = commit,
		release = release,
	})
end

return table.freeze(Lockout)
