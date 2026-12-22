--!strict

local Codec = require("../../kernel/codec")
local SessionLock = require("./session-lock")
local Value = require("../../kernel/value")

export type Stored = {
	lock: SessionLock.LockState,
	revision: number?,
	data: unknown,
	ext: unknown,
}
export type Layout = {
	read read: (raw: unknown) -> (Stored?, string?),
	read write: (stored: Stored) -> unknown,
}
export type Inspection = { read kind: string, read version: number }

local KIND = "play.profile"
local FORMAT = 1
local MAX_REVISION = 9007199254740991
local FIELDS: { [string]: boolean } = {
	kind = true,
	version = true,
	lock = true,
	revision = true,
	data = true,
	ext = true,
}
table.freeze(FIELDS)

local function inspect(raw: unknown): Inspection?
	local row = if Value.hasMetatable(raw) then nil else Value.raw(raw)
	local version = if row ~= nil then Value.whole(row.version, 1, MAX_REVISION) else nil
	if row == nil or row.kind ~= KIND or version == nil then
		return nil
	end
	return table.freeze({ kind = KIND, version = version })
end

local function readEnvelope(raw: unknown): (Stored?, string?)
	local loose = if Value.hasMetatable(raw) then nil else Value.raw(raw)
	if loose == nil or loose.kind ~= KIND then
		return nil, "record_foreign"
	end
	local version = Value.whole(loose.version, 1, MAX_REVISION)
	if version ~= nil and version ~= FORMAT then
		return nil, "envelope_unsupported"
	end
	local row = Value.record(raw, FIELDS)
	local revision = if row ~= nil then Value.whole(row.revision, 1, MAX_REVISION) else nil
	if
		row == nil
		or version == nil
		or revision == nil
		or Value.raw(row.data) == nil
		or (row.ext ~= nil and Value.raw(row.ext) == nil)
	then
		return nil, "record_invalid"
	end
	return { lock = SessionLock.copy(row.lock), revision = revision, data = row.data, ext = row.ext }, nil
end

local function writeEnvelope(stored: Stored): unknown
	local lock: { [string]: unknown } = { sessionId = stored.lock.sessionId, lockExpiry = stored.lock.lockExpiry }
	local row: { [string]: unknown } = {
		kind = KIND,
		version = FORMAT,
		lock = lock,
		revision = stored.revision,
		data = stored.data,
		ext = stored.ext,
	}
	return row
end

local envelope: Layout = table.freeze({ read = readEnvelope, write = writeEnvelope })

local function open(layout: Layout, raw: unknown): (Stored?, string?)
	local ran, stored, refusal = pcall(layout.read, raw)
	if not ran then
		return nil, "layout_failed"
	end
	if stored == nil then
		return nil, refusal or "record_invalid"
	end
	local lock = SessionLock.copy(stored.lock)
	local revision = stored.revision
	if
		(revision ~= nil and Value.whole(revision, 1, MAX_REVISION) == nil)
		or Value.raw(stored.data) == nil
		or (stored.ext ~= nil and Value.raw(stored.ext) == nil)
	then
		return nil, "record_invalid"
	end
	return { lock = lock, revision = revision, data = stored.data, ext = stored.ext }, nil
end

local function seal(layout: Layout, stored: Stored): (unknown, string?)
	local ran, raw = pcall(layout.write, stored)
	if not ran or raw == nil then
		return nil, "layout_failed"
	end
	local back = open(layout, raw)
	if
		back == nil
		or back.lock.sessionId ~= stored.lock.sessionId
		or back.lock.lockExpiry ~= stored.lock.lockExpiry
		or (back.revision ~= nil and back.revision ~= stored.revision)
		or not Codec.equalData(back.data, stored.data)
		or not Codec.equalData(back.ext, stored.ext)
	then
		return nil, "layout_invalid"
	end
	return raw, nil
end

export type API = {
	read KIND: string,
	read FORMAT: number,
	read envelope: Layout,
	read inspect: typeof(inspect),
	read open: typeof(open),
	read seal: typeof(seal),
}
local api: API = { KIND = KIND, FORMAT = FORMAT, envelope = envelope, inspect = inspect, open = open, seal = seal }
return table.freeze(api)
