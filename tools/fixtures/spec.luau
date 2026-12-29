--!strict

local Ports = require("./ports")
local Result = require("../../src/kernel/result")
local Scene = require("./persistence/store")
local Store = require("../../src/kernel/store")
local Transfer = require("../../src/roblox/profile-transfer")
local Value = require("../../src/kernel/value")
local Verify = require("@verify/src/core")

local NIL = table.freeze({})
export type FaultHooks = {
	before: ((string, number) -> string?)?,
	lost: ((string, number) -> boolean)?,
	onRead: ((string, unknown) -> ())?,
}

local function count<K, V>(map: { [K]: V }): number
	local total = 0
	for _ in map do
		total += 1
	end
	return total
end
local function keys<V>(map: { [string]: V }): { string }
	local out: { string } = {}
	for key in map do
		table.insert(out, key)
	end
	table.sort(out)
	return out
end
local function deepFrozen(value: unknown, seen: { [unknown]: boolean }?): boolean
	if type(value) ~= "table" then
		return true
	end
	local visited: { [unknown]: boolean } = seen or {}
	if visited[value] then
		return true
	end
	visited[value] = true
	local raw = Value.raw(value)
	if not table.isfrozen(value) then
		return false
	end
	if raw == nil then
		return true
	end
	for key, child in raw do
		if not deepFrozen(key, visited) or not deepFrozen(child, visited) then
			return false
		end
	end
	return true
end
local function rawPatch(base: unknown, patch: { [string]: unknown }): { [unknown]: unknown }
	local out = table.clone(assert(Value.raw(base)))
	for key, value in patch do
		out[key] = if value == NIL then nil else value
	end
	return out
end
local function context(u: number, c: string?, a: string?, r: number?, s: string?): Transfer.Identity
	local cid = c or ("character-" .. u)
	return table.freeze({
		userId = u,
		characterId = cid,
		key = "profile-" .. cid,
		sessionId = s or ("session-" .. u),
		acquisitionId = a or ("acquisition-" .. u),
		leaseRevision = r or 1,
	})
end
local function faultStore(initial: { [string]: unknown }?, readClock: (() -> number)?)
	local values: { [string]: unknown } = initial or {}
	local scene = Scene.new(readClock or Ports.always(1000), nil, values)
	local reads: { string }, updates: { [string]: number }, faults: { string } = {}, {}, {}
	local unreadable: { [string]: boolean }, hooks: FaultHooks = {}, {}
	local store: Store.Port = {
		read = function(key: string): Result.Result<unknown>
			table.insert(reads, key)
			if unreadable[key] then
				return Result.fail("store_unavailable")
			end
			local out = scene.store.read(key)
			if hooks.onRead ~= nil then
				hooks.onRead(key, if out.ok then out.value else nil)
			end
			return out
		end,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			local n = (updates[key] or 0) + 1
			updates[key] = n
			local refused = if hooks.before ~= nil then hooks.before(key, n) else nil
			if refused ~= nil then
				return Result.fail(refused)
			end
			local fault = table.remove(faults, 1)
			if fault == "fail_before" then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, function(raw: unknown): unknown
				local value = transform(raw)
				return if fault == "retry" and value ~= nil then transform(raw) else value
			end)
			if written.ok and (fault == "commit_then_fail" or (hooks.lost ~= nil and hooks.lost(key, n))) then
				return Result.fail("reply_lost")
			end
			return written
		end,
	}
	return {
		values = values,
		scene = scene,
		store = store,
		reads = reads,
		updates = updates,
		faults = faults,
		unreadable = unreadable,
		hooks = hooks,
		writes = scene.writes,
	}
end
local function ok<T>(r: { ok: boolean, reason: string?, state: T? }): T
	assert(r.ok, r.reason or "expected ok")
	return assert(r.state)
end
local function reason(r: { ok: boolean, reason: string? }): string?
	assert(not r.ok, "expected refusal")
	return r.reason
end
local function is(...: unknown)
	for index = 1, select("#", ...), 2 do
		local actual, expected = select(index, ...)
		Verify.expect(actual):toBe(expected)
	end
end
local function equal(...: unknown)
	for index = 1, select("#", ...), 2 do
		local actual, expected = select(index, ...)
		Verify.expect(actual):toEqual(expected)
	end
end

return table.freeze({
	is = is,
	equal = equal,
	NIL = NIL,
	always = Ports.always,
	none = Ports.none,
	serial = Ports.serial,
	count = count,
	keys = keys,
	deepFrozen = deepFrozen,
	rawPatch = rawPatch,
	context = context,
	faultStore = faultStore,
	ok = ok,
	reason = reason,
})
