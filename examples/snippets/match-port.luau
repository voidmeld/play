--!strict

local Match = require("@play/src/core/match")
local Result = require("@play/src/kernel/result")
local Store = require("@play/src/kernel/store")
local Value = require("@play/src/kernel/value")

local values: { [string]: unknown } = {}
local port: Store.Port = {
	read = function(key: string): Result.Result<unknown>
		return Result.ok(values[key])
	end,
	update = function(key: string, transform: Store.Transform): Result.Result<unknown>
		local nextValue = transform(values[key])
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = nextValue
		return Result.ok(nextValue)
	end,
}

local progress = Match.port.fromKernel(port, function(id: string): string
	return "progress:" .. id
end)
local saved, cursor = progress.update("match-1", function(current: unknown): unknown
	return math.max(if type(current) == "number" then current else 0, 4)
end)
assert(saved and cursor == 4)
local kept, unchanged = progress.update("match-1", function(_current: unknown): unknown
	return nil
end)
assert(kept and unchanged == 4)
local found, missing = progress.get("match-2")
assert(found and missing == nil)
local kernel = Match.port.toKernel(progress)
assert(Result.unwrap(kernel.read("match-1")) == 4)

assert(values["progress:match-1"] == 4)
local cancelled = kernel.update("match-1", function(_current: unknown): unknown
	return nil
end)
assert(Result.reason(cancelled) == "callback_cancelled")

type Row = { schemaVersion: number, points: number }
local function decode(stored: unknown): Row?
	local fields = Value.record(stored, { schemaVersion = true, points = true }, true)
	if fields == nil or fields.schemaVersion ~= 1 or type(fields.points) ~= "number" then
		return nil
	end
	return { schemaVersion = 1, points = fields.points }
end
local rows = Match.port.pairing(Match.port.fromKernel(port), decode)
local wrote, row = rows.update("row-1", function(old: Row?): Row?
	return { schemaVersion = 1, points = (if old ~= nil then old.points else 0) + 2 }
end)
assert(wrote and row ~= nil and row.points == 2)
values["row-2"] = { schemaVersion = 9, points = 1 }
assert(not rows.get("row-2"))

type Box = { schemaVersion: number, allowed: boolean }
local boxes = Match.port.invitations(Match.port.fromKernel(port), function(_owner: number, stored: unknown): Box?
	if stored == nil then
		return { schemaVersion = 1, allowed = true }
	end
	local fields = Value.record(stored, { schemaVersion = true, allowed = true }, true)
	if fields == nil or fields.schemaVersion ~= 1 or type(fields.allowed) ~= "boolean" then
		return nil
	end
	return { schemaVersion = 1, allowed = fields.allowed }
end)
local box, code = boxes.change(7, function(data: Box): string?
	data.allowed = false
	return nil
end)
assert(box ~= nil and box.allowed == false and code == "SAVED")
local refused, reason = boxes.change(7, function(_data: Box): string?
	return "CLOSED"
end)
assert(refused == nil and reason == "CLOSED")
