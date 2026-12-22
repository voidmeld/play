--!strict

local Codec = require("@play/src/kernel/codec")
local Persistence = require("@play/src/core/persistence")
local Result = require("@play/src/kernel/result")
local Value = require("@play/src/kernel/value")

type House = { revision: number, members: { string }, receipts: { [string]: boolean } }
type Shelf = { houses: { [string]: number }, pending: { [string]: string } }

local values: { [string]: unknown } = {}
local store: Persistence.ProjectedWriteStore = {
	read = function(key: string): Result.Result<unknown>
		return Codec.copyData(values[key])
	end,
	update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
		local nextValue = transform(Result.unwrap(Codec.copyData(values[key])))
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = nextValue
		return Codec.copyData(nextValue)
	end,
}

local function decode(raw: unknown): (House?, string?)
	local fields = Value.record(raw, { revision = true, members = true, receipts = true }, true)
	local revision = if fields ~= nil then Value.whole(fields.revision, 1, 1000000) else nil
	local listed = if fields ~= nil then Value.dense(fields.members, 2) else nil
	local held = if fields ~= nil then Value.raw(fields.receipts) else nil
	if revision == nil or listed == nil or held == nil then
		return nil, "house_invalid"
	end
	local house: House = { revision = revision, members = {}, receipts = {} }
	for _, member in listed do
		if type(member) ~= "string" then
			return nil, "house_invalid"
		end
		table.insert(house.members, member)
	end
	for token in held do
		if type(token) ~= "string" then
			return nil, "house_invalid"
		end
		house.receipts[token] = true
	end
	return house, nil
end

local function encode(house: House): unknown
	return { revision = house.revision, members = house.members, receipts = house.receipts }
end

local function shelf(raw: unknown): (Shelf?, string?)
	local row: Shelf = { houses = {}, pending = {} }
	if raw == nil then
		return row, nil
	end
	local fields = Value.record(raw, { houses = true, pending = true }, true)
	local listed = if fields ~= nil then Value.raw(fields.houses) else nil
	local waiting = if fields ~= nil then Value.raw(fields.pending) else nil
	if listed == nil or waiting == nil then
		return nil, "shelf_invalid"
	end
	for id, revision in listed do
		if type(id) ~= "string" or type(revision) ~= "number" then
			return nil, "shelf_invalid"
		end
		row.houses[id] = revision
	end
	for id, token in waiting do
		if type(id) ~= "string" or type(token) ~= "string" then
			return nil, "shelf_invalid"
		end
		row.pending[id] = token
	end
	return row, nil
end

local function viewKeys(house: House): { string }
	local keys: { string } = {}
	for _, member in house.members do
		table.insert(keys, "houses:" .. member)
	end
	return keys
end

local function mark(raw: unknown, _key: string, id: string, token: string, _house: House): (unknown, string?)
	local row, invalid = shelf(raw)
	if row == nil then
		return nil, invalid
	end
	row.pending[id] = token
	return row, nil
end

local function project(raw: unknown, key: string, id: string, house: House?, token: string?): (unknown, string?)
	local row, invalid = shelf(raw)
	if row == nil then
		return nil, invalid
	end
	if house == nil or table.find(house.members, string.sub(key, 8)) == nil then
		row.houses[id] = nil
	elseif (row.houses[id] or 0) < house.revision then
		row.houses[id] = house.revision
	end
	if token ~= nil and row.pending[id] == token then
		row.pending[id] = nil
	end
	return row, nil
end

local function admit(token: string, member: string): Persistence.ProjectedWriteChange<House>
	return function(current: House?): (House?, string?)
		local house: House = current or { revision = 0, members = {}, receipts = {} }
		if house.receipts[token] then
			return current, nil
		end
		if #house.members >= 2 then
			return nil, "house_full"
		end
		local members, receipts = table.clone(house.members), table.clone(house.receipts)
		table.insert(members, member)
		receipts[token] = true
		return { revision = house.revision + 1, members = members, receipts = receipts }, nil
	end
end

local writes = Persistence.projected_write.configure({
	records = store,
	views = store,
	recordKey = function(id: string): string
		return "house:" .. id
	end,
	decode = decode,
	encode = encode,
	viewKeys = viewKeys,
	mark = mark,
	project = project,
})
local outcome = writes.commit("oak", "admit-1", admit("admit-1", "ash"))
assert(outcome.ok and outcome.saved and outcome.projected)

local joined = writes.commit("oak", "admit-2", admit("admit-2", "birch"))
assert(joined.ok and assert(joined.record).revision == 2)
assert(Codec.equalData(values["houses:birch"], { houses = { oak = 2 }, pending = {} }))
local replayed = writes.commit("oak", "admit-2", admit("admit-2", "birch"))
assert(replayed.ok and replayed.saved and assert(replayed.record).revision == 2)
local full = writes.commit("oak", "admit-3", admit("admit-3", "cedar"))
assert(not full.ok and full.reason == "house_full" and values["houses:cedar"] == nil)

values["houses:ash"] = { houses = { oak = 1, elm = 4 }, pending = { elm = "admit-9" } }
local repaired = writes.repair("oak")
assert(repaired.ok and repaired.saved and repaired.projected)
local cleared = writes.repair("elm", "admit-9", { "houses:ash" })
assert(cleared.ok and not cleared.saved and cleared.projected)
assert(Codec.equalData(values["houses:ash"], { houses = { oak = 2 }, pending = {} }))
