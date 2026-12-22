--!strict

local Atomic = require("../../kernel/store")
local Codec = require("../../kernel/codec")

export type Store = Atomic.Port
export type Change<R> = (current: R?) -> (R?, string?)
export type Outcome<R> = {
	ok: boolean,
	reason: string?,
	key: string?,
	record: R?,
	projected: boolean,
	saved: boolean,
}
export type Config<R> = {
	read records: Store,
	read views: Store,
	read recordKey: (id: string) -> string,
	read decode: (raw: unknown) -> (R?, string?),
	read encode: (record: R) -> unknown,
	read viewKeys: (record: R) -> { string },
	read mark: (raw: unknown, key: string, id: string, token: string, record: R) -> (unknown, string?),
	read project: (raw: unknown, key: string, id: string, record: R?, token: string?) -> (unknown, string?),
}
export type API<R> = {
	read commit: (id: string, token: string, change: Change<R>) -> Outcome<R>,
	read repair: (id: string, token: string?, keys: { string }?) -> Outcome<R>,
}

type Step = { ok: boolean, reason: string?, key: string?, definite: boolean? }
type Transform = (current: unknown) -> (unknown, string?)
type Check = (readback: unknown, intended: unknown) -> boolean

local ROUNDS = 4

local function port(store: Store): boolean
	return type(store) == "table" and type(store.read) == "function" and type(store.update) == "function"
end

local function gather(seen: { [string]: boolean }, keys: { string }?)
	for _, key in keys or {} do
		seen[key] = true
	end
end

local function ordered(seen: { [string]: boolean }): { string }
	local keys: { string } = {}
	for key in seen do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local function write(target: Store, key: string, change: Transform, matches: Check): Step
	local intended: unknown, refusal: string? = nil, nil
	local unchanged = false
	local raised: unknown = nil
	local called, result = pcall(target.update, key, function(current: unknown): unknown
		intended, refusal, unchanged, raised = nil, nil, false, nil
		local ran, wanted, declined = pcall(change, current)
		if not ran then
			raised = if wanted == nil then "rule failed" else wanted
			return nil
		end
		intended, refusal = wanted, declined
		if refusal ~= nil then
			intended = nil
			return nil
		end
		if intended == nil then
			if current == nil then
				unchanged = true
				return nil
			end
			intended = current
		end
		return intended
	end)
	if raised ~= nil then
		error(raised, 0)
	end
	if refusal ~= nil then
		return { ok = false, reason = refusal, key = key, definite = true }
	end
	if unchanged then
		return { ok = true }
	end
	if not called or type(result) ~= "table" or result.ok ~= true then
		return { ok = false, reason = "store_failed", key = key }
	end
	if intended == nil or not matches(result.value, intended) then
		return { ok = false, reason = "readback_mismatch", key = key }
	end
	return { ok = true }
end

local function configure<R>(config: Config<R>): API<R>
	config = table.freeze(table.clone(config))
	assert(port(config.records), "invalid record store")
	assert(port(config.views), "invalid view store")
	assert(type(config.recordKey) == "function", "recordKey must be a function")
	assert(type(config.decode) == "function", "decode must be a function")
	assert(type(config.encode) == "function", "encode must be a function")
	assert(type(config.viewKeys) == "function", "viewKeys must be a function")
	assert(type(config.mark) == "function", "mark must be a function")
	assert(type(config.project) == "function", "project must be a function")
	local records, views = config.records, config.views

	local function keysOf(first: R?, second: R?, extra: { string }?): { string }
		local seen: { [string]: boolean } = {}
		if first ~= nil then
			gather(seen, config.viewKeys(first))
		end
		if second ~= nil then
			gather(seen, config.viewKeys(second))
		end
		gather(seen, extra)
		return ordered(seen)
	end

	local function encoded(record: R?): unknown
		if record == nil then
			return nil
		end
		return config.encode(record)
	end

	local function load(recordKey: string): (boolean, R?, string?)
		local read = records.read(recordKey)
		if not read.ok then
			return false, nil, "store_failed"
		end
		if read.value == nil then
			return true, nil, nil
		end
		local record, invalid = config.decode(read.value)
		if record == nil then
			return false, nil, invalid or "record_invalid"
		end
		return true, record, nil
	end

	local function derive(id: string, keys: { string }, record: R?, token: string?): Step
		local first: Step = { ok = true }
		for _, key in keys do
			local step = write(views, key, function(raw: unknown): (unknown, string?)
				return config.project(raw, key, id, record, token)
			end, Codec.equalData)
			if not step.ok and first.ok then
				first = step
			end
		end
		return first
	end

	local function refused(reason: string, key: string): Outcome<R>
		return { ok = false, reason = reason, key = key, record = nil, projected = false, saved = false }
	end

	local function finish(id: string, record: R?, token: string?, keys: { string }): Outcome<R>
		local step = derive(id, keys, record, token)
		return {
			ok = true,
			reason = step.reason,
			key = step.key,
			record = record,
			projected = step.ok,
			saved = record ~= nil,
		}
	end

	local function withdraw(id: string, recordKey: string, token: string, marked: { string })
		if #marked == 0 then
			return
		end
		local loaded, record = load(recordKey)
		if loaded then
			derive(id, marked, record, token)
		end
	end

	local function commit(id: string, token: string, change: Change<R>): Outcome<R>
		local recordKey = config.recordKey(id)
		local loaded, current, unread = load(recordKey)
		if not loaded then
			return refused(unread or "store_failed", recordKey)
		end
		local proposed, refusal = change(current)
		if refusal ~= nil then
			return refused(refusal, recordKey)
		end
		if proposed == nil then
			return finish(id, current, token, keysOf(current, nil, nil))
		end
		if current ~= nil and Codec.equalData(config.encode(proposed), config.encode(current)) then
			return finish(id, current, token, keysOf(current, nil, nil))
		end
		local candidate: R = proposed
		local wanted = keysOf(candidate, current, nil)
		local has: { [string]: boolean } = {}
		local marked: { string } = {}
		for _ = 1, ROUNDS do
			for _, key in wanted do
				if not has[key] then
					local subject = candidate
					local step = write(views, key, function(raw: unknown): (unknown, string?)
						return config.mark(raw, key, id, token, subject)
					end, Codec.equalData)
					if not step.ok then
						if step.definite then
							withdraw(id, recordKey, token, marked)
						end
						return refused(step.reason or "store_failed", key)
					end
					has[key] = true
					table.insert(marked, key)
				end
			end
			local stored: R? = nil
			local expected: unknown = nil
			local missing: { string }? = nil
			local replacement: R? = nil
			local step = write(records, recordKey, function(raw: unknown): (unknown, string?)
				expected, missing, replacement = nil, nil, nil
				local now: R? = nil
				if raw ~= nil then
					local decoded, invalid = config.decode(raw)
					if decoded == nil then
						return nil, invalid or "record_invalid"
					end
					now = decoded
				end
				local after, refuse = change(now)
				if refuse ~= nil then
					return nil, refuse
				end
				if after == nil then
					expected = encoded(now)
					return nil, nil
				end
				local needed = keysOf(after, now, nil)
				for _, key in needed do
					if not has[key] then
						missing, replacement = needed, after
						return nil, "views_changed"
					end
				end
				local replaced = config.encode(after)
				if replaced == nil then
					return nil, "record_invalid"
				end
				expected = replaced
				return replaced, nil
			end, function(readback: unknown, _intended: unknown): boolean
				if readback == nil then
					return false
				end
				local decoded = config.decode(readback)
				if decoded == nil or not Codec.equalData(config.encode(decoded), expected) then
					return false
				end
				stored = decoded
				return true
			end)
			if step.ok then
				return finish(id, stored, token, keysOf(stored, nil, marked))
			end
			local again, next = missing, replacement
			if again == nil or next == nil then
				if step.definite then
					withdraw(id, recordKey, token, marked)
				end
				return refused(step.reason or "store_failed", recordKey)
			end
			wanted, candidate = again, next
		end
		withdraw(id, recordKey, token, marked)
		return refused("views_changed", recordKey)
	end

	local function repair(id: string, token: string?, keys: { string }?): Outcome<R>
		local recordKey = config.recordKey(id)
		local loaded, record, unread = load(recordKey)
		if not loaded then
			return refused(unread or "store_failed", recordKey)
		end
		return finish(id, record, token, keysOf(record, nil, keys))
	end

	return table.freeze({ commit = commit, repair = repair })
end

return table.freeze({ configure = configure })
