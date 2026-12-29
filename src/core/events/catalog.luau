--!strict
--!native

local Codec = require("../../kernel/codec")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type Flag = string | boolean | number
export type Rollout = { mode: string, percent: number?, salt: string? }
export type Schedule = { startUnix: number, endUnix: number }
export type Event = {
	id: string,
	title: string,
	realm: string,
	priority: number?,
	schedule: Schedule,
	rollout: Rollout?,
	rewards: { [string]: number }?,
	contentScale: { [string]: { string } },
	flags: { [string]: Flag }?,
}
export type Catalog = { schemaVersion: number, events: { Event } }
export type Config = { schemaVersion: number, contentKeys: { string } }

local function finite(value: unknown): number?
	return Read.finite(value)
end

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local MODES: { [string]: string } = { all = "all", bucket = "bucket" }

local System = {}
function System.catalog(config: Config)
	local function projectEvent(value: unknown): (Event?, string?)
		return Codec.project(Value.raw(value), "event must be a table", function(raw, need): Event
			local id = need(text(raw.id), "event id is required")
			local function required<V>(field: V?, problem: string): V
				if field ~= nil then
					return field
				end
				return need(field, ("event %s %s"):format(id, problem))
			end
			local title = required(text(raw.title), "title is required")
			local realm = required(text(raw.realm), "realm is required")
			local schedule = required(Value.raw(raw.schedule), "schedule is required")
			local startUnix = required(finite(schedule.startUnix), "schedule must use finite unix seconds")
			local endUnix = required(finite(schedule.endUnix), "schedule must use finite unix seconds")
			required(if startUnix < endUnix then true else nil, "schedule must end after it starts")
			local rollout: Rollout? = nil
			if raw.rollout ~= nil then
				local fields = required(Value.raw(raw.rollout), "rollout must be a table")
				local mode = required(Read.lookup(MODES, fields.mode), "rollout mode is unsupported")
				local percent = finite(fields.percent)
				if mode == "bucket" then
					local share = required(percent, "rollout percent is required")
					required(if share >= 0 and share <= 100 then true else nil, "rollout percent must be 0..100")
				end
				rollout = {
					mode = mode,
					percent = percent,
					salt = if type(fields.salt) == "string" then fields.salt else nil,
				}
			end
			local contentScale: { [string]: { string } } = {}
			local content = Value.raw(raw.contentScale) or {}
			local found: boolean? = nil
			for _, key in config.contentKeys do
				local list = content[key]
				if type(list) == "table" then
					local entries: { string } = {}
					found = found or #list > 0 or nil
					for _, entry in list do
						if type(entry) == "string" then
							table.insert(entries, entry)
						end
					end
					contentScale[key] = entries
				end
			end
			required(found, "must declare at least one contentScale hook")
			local rewards: { [string]: number } = {}
			for key, amount in Value.raw(raw.rewards) or {} do
				if type(key) == "string" and type(amount) == "number" and Value.finite(amount) then
					rewards[key] = amount
				end
			end
			local flags: { [string]: Flag } = {}
			for key, flag in Value.raw(raw.flags) or {} do
				if
					type(key) == "string"
					and key ~= ""
					and (type(flag) == "string" or type(flag) == "boolean" or type(flag) == "number")
				then
					flags[key] = flag
				end
			end
			return {
				id = id,
				title = title,
				realm = realm,
				priority = finite(raw.priority),
				schedule = { startUnix = startUnix, endUnix = endUnix },
				rollout = rollout,
				rewards = rewards,
				contentScale = contentScale,
				flags = flags,
			}
		end)
	end
	local function validateCatalog(value: unknown): (boolean, { string })
		local raw = Value.raw(value)
		if raw == nil then
			return false, { "catalog must be a table" }
		end
		local errors: { string } = {}
		if raw.schemaVersion ~= config.schemaVersion then
			table.insert(
				errors,
				("schema mismatch: got v%s expected v%d"):format(tostring(raw.schemaVersion), config.schemaVersion)
			)
		end
		local events = Value.raw(raw.events)
		if events == nil then
			table.insert(errors, "catalog events must be a table")
			return false, errors
		end
		local ids: { [string]: boolean } = {}
		for _, entry in events do
			local event, reason = projectEvent(entry)
			if event == nil then
				table.insert(errors, assert(reason))
			elseif ids[event.id] then
				table.insert(errors, "duplicate event id: " .. event.id)
			else
				ids[event.id] = true
			end
		end
		return #errors == 0, errors
	end
	return table.freeze({
		projectEvent = projectEvent,
		validateCatalog = validateCatalog,
		SCHEMA_VERSION = config.schemaVersion,
	})
end
System.finite = finite
return table.freeze(System)
