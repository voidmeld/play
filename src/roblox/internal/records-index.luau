--!strict

local Read = require("../../core/internal/read")
local ResultEnvelope = require("../../kernel/result")
local StorePort = require("../../kernel/store")

type Store = StorePort.Port
export type IndexDependencies<Entry> = {
	store: Store,
	keyFor: (number) -> string,
	read: (unknown) -> Entry?,
	idOf: (Entry) -> string,
	owns: (Entry, number) -> boolean,
	same: (Entry, Entry) -> boolean,
	limit: number,
}
export type IndexListing<Entry> = { ok: boolean, entries: { [string]: Entry }?, reason: string? }
export type Index<Entry> = {
	read add: (number, Entry) -> (boolean, string?),
	read remove: (number, Entry) -> boolean,
	read list: (number) -> IndexListing<Entry>,
}
return function<Entry>(deps: IndexDependencies<Entry>)
	local function entriesOf(raw: unknown, userId: number): (boolean, { [string]: Entry })
		if raw == nil then
			return true, {}
		end
		if type(raw) ~= "table" or getmetatable(raw) ~= nil then
			return false, {}
		end
		local count = 0
		local entries: { [string]: Entry } = {}
		for id, candidate in raw do
			local entry = deps.read(candidate)
			count += 1
			if
				count > deps.limit
				or type(id) ~= "string"
				or entry == nil
				or deps.idOf(entry) ~= id
				or not deps.owns(entry, userId)
			then
				return false, {}
			end
			entries[id] = entry
		end
		return true, entries
	end

	local function change(userId: number, entry: Entry, remove: boolean): (boolean, string?)
		local valid = false
		local reason: string? = nil
		local id = deps.idOf(entry)
		local result = deps.store.update(deps.keyFor(userId), function(raw: unknown): unknown
			valid = false
			reason = nil
			local intact, entries = entriesOf(raw, userId)
			if not intact then
				return nil
			end
			local before = entries[id]
			if remove then
				entries[id] = nil
			elseif before == nil then
				if Read.count(entries) >= deps.limit then
					return nil
				end
				entries[id] = entry
			elseif not deps.same(before, entry) then
				reason = "request_conflict"
				return nil
			end
			valid = true
			return entries
		end)
		local function installed(outcome: ResultEnvelope.Result<unknown>): boolean
			if not outcome.ok then
				return false
			end
			local intact, entries = entriesOf(outcome.value, userId)
			local held = entries[id]
			return intact and (if remove then held == nil else valid and held ~= nil and deps.same(held, entry))
		end
		if valid and installed(result) then
			return true, nil
		end
		return installed(deps.store.read(deps.keyFor(userId))), reason
	end

	local function list(userId: number): IndexListing<Entry>
		local result = deps.store.read(deps.keyFor(userId))
		local intact, entries = false, {}
		if result.ok then
			intact, entries = entriesOf(result.value, userId)
		end
		return if intact
			then { ok = true, entries = entries, reason = nil }
			else { ok = false, entries = nil, reason = "inbox_unavailable" }
	end

	return {
		add = function(userId: number, entry: Entry): (boolean, string?)
			return change(userId, entry, false)
		end,
		remove = function(userId: number, entry: Entry): boolean
			return (change(userId, entry, true))
		end,
		list = list,
	}
end
