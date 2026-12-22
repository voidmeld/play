--!strict

local Atomic = require("../../kernel/store")
local Codec = require("../../kernel/codec")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

export type Store = Atomic.Port
export type Entry = { read key: string, read value: unknown }
export type Transaction = {
	read id: string,
	read owner: string,
	read recordKey: string,
	read found: boolean,
	read expected: unknown,
	read desired: unknown,
	read set: { Entry }?,
	read clear: { string }?,
}
export type Fence = () -> boolean
export type Committed = { ok: true, record: unknown, replayed: boolean, repaired: boolean, superseded: boolean }
export type Refused = {
	ok: false,
	reason: string,
	pending: boolean,
	key: string?,
	blocker: string?,
	detail: string?,
}
export type Outcome = Committed | Refused
export type Repair = {
	ok: boolean,
	repaired: boolean,
	outcome: string?,
	reason: string?,
	pending: boolean,
	key: string?,
	blocker: string?,
}
export type Holder = { read owner: string, read value: unknown }
export type Remove = (key: string) -> Result.Result<unknown>
export type Inspection = {
	read kind: string,
	read version: number,
	read id: string?,
	read owner: string?,
	read recordKey: string?,
	read keys: { string },
}
export type Config = {
	read store: Store,
	read intents: Store?,
	read intentKey: (recordKey: string) -> string,
	read maxIndexes: number,
	read maxIdBytes: number,
	read maxKeyBytes: number?,
	read maxHistory: number,
	read limits: Codec.Limits?,
	read unfenced: boolean?,
	read applied: ((record: unknown, id: string) -> boolean)?,
	read remove: Remove?,
}
export type API = {
	read commit: (transaction: Transaction, fence: Fence?) -> Outcome,
	read repair: (recordKey: string, fence: Fence?) -> Repair,
	read lookup: (indexKey: string) -> Result.Result<Holder?>,
	read pending: (recordKey: string) -> Result.Result<string?>,
	read record: (recordKey: string) -> Result.Result<unknown>,
	read erase: (recordKey: string, indexKeys: { string }, fence: Fence?) -> Result.Result<{ string }>,
}

type Intent = {
	id: string,
	digest: string,
	owner: string,
	recordKey: string,
	found: boolean,
	expected: unknown,
	desired: unknown,
	delete: boolean,
	set: { Entry },
	clear: { string },
	seq: number,
	ready: boolean,
}
type Closed = { id: string, digest: string, outcome: string, reason: string?, key: string? }
type IntentRow = { seq: number, recent: { Closed }, pending: Intent? }
type Reserve = { intent: string, owner: string, record: string, seq: number, value: unknown }
type IndexRow = { owner: string?, value: unknown, record: string?, seq: number?, reserve: Reserve? }
type Step = { ok: boolean, reason: string?, key: string?, definite: boolean?, blocker: string? }
type Change = (current: unknown) -> (unknown, string?, string?)
type Final = {
	status: "committed" | "rolled_back" | "pending" | "refused",
	reason: string?,
	key: string?,
	blocker: string?,
	superseded: boolean,
}

local FORMAT = 1
local INTENT_KIND = "play.intent"
local INDEX_KIND = "play.index"
local DELETED_KIND = "play.deleted"
local MAX_SEQ = 9007199254740991
local WORD = 4294967296
local HALF = 65536
local STORE_KEY_BYTES = 50
local UNTOUCHED = "untouched"
local DEFAULT_LIMITS: Codec.Limits = {
	maxEntries = 100000,
	maxDepth = 32,
	maxString = 1000000,
	maxKey = 1000000,
	maxBytes = 1000000,
}

local INTENT_FIELDS: { [string]: boolean } = {
	kind = true,
	version = true,
	state = true,
	seq = true,
	recent = true,
	id = true,
	digest = true,
	owner = true,
	recordKey = true,
	found = true,
	expected = true,
	desired = true,
	delete = true,
	set = true,
	clear = true,
	ready = true,
}
local CLOSED_FIELDS: { [string]: boolean } = { id = true, digest = true, outcome = true, reason = true, key = true }
local ENTRY_FIELDS: { [string]: boolean } = { key = true, value = true }
local INDEX_FIELDS: { [string]: boolean } = {
	kind = true,
	version = true,
	owner = true,
	value = true,
	record = true,
	seq = true,
	reserve = true,
}
local RESERVE_FIELDS: { [string]: boolean } = { intent = true, owner = true, record = true, seq = true, value = true }
local DELETED_FIELDS: { [string]: boolean } = { kind = true, version = true, id = true, seq = true }
table.freeze(INTENT_FIELDS)
table.freeze(CLOSED_FIELDS)
table.freeze(ENTRY_FIELDS)
table.freeze(INDEX_FIELDS)
table.freeze(RESERVE_FIELDS)
table.freeze(DELETED_FIELDS)

local function multiply(left: number, right: number): number
	local low = left % HALF
	local high = (left - low) / HALF
	return (low * right + (high * right % HALF) * HALF) % WORD
end

local function canonical(value: unknown, out: { string })
	if value == nil then
		table.insert(out, "z")
	elseif type(value) == "boolean" then
		table.insert(out, if value then "t" else "f")
	elseif type(value) == "number" then
		table.insert(out, string.format("n%.17g;", value))
	elseif type(value) == "string" then
		table.insert(out, string.format("s%d:", #value))
		table.insert(out, value)
	else
		local row = Value.raw(value)
		if row == nil then
			table.insert(out, "?")
			return
		end
		local numbers: { number } = {}
		local names: { string } = {}
		for key in row do
			if type(key) == "number" then
				table.insert(numbers, key)
			elseif type(key) == "string" then
				table.insert(names, key)
			end
		end
		table.sort(numbers)
		table.sort(names)
		table.insert(out, "{")
		for _, key in numbers do
			canonical(key, out)
			canonical(row[key], out)
		end
		for _, key in names do
			canonical(key, out)
			canonical(row[key], out)
		end
		table.insert(out, "}")
	end
end

local function digestOf(value: unknown): string
	local parts: { string } = {}
	canonical(value, parts)
	local text = table.concat(parts)
	local first, second = 2166136261, 3339675911
	for index = 1, #text do
		local byte = string.byte(text, index)
		first = multiply(bit32.bxor(first, byte), 16777619)
		second = multiply(bit32.bxor(second, byte), 2246822519)
	end
	return string.format("%08x%08x", first, second)
end

local function kindOf(value: unknown): unknown
	local row = if Value.hasMetatable(value) then nil else Value.raw(value)
	return if row ~= nil then row.kind else nil
end

local function versionOf(value: unknown): number?
	local row = if Value.hasMetatable(value) then nil else Value.raw(value)
	return if row ~= nil then Value.whole(row.version, 1, MAX_SEQ) else nil
end

local function reserved(value: unknown): boolean
	local kind = kindOf(value)
	return kind == DELETED_KIND or kind == INTENT_KIND or kind == INDEX_KIND
end

local function deletedRow(value: unknown): (Value.Raw?, string?)
	if kindOf(value) ~= DELETED_KIND then
		return nil, nil
	end
	local version = versionOf(value)
	if version ~= nil and version ~= FORMAT then
		return nil, "record_unsupported"
	end
	local row = Value.record(value, DELETED_FIELDS, true)
	if row == nil or version == nil or type(row.id) ~= "string" or Value.whole(row.seq, 1, MAX_SEQ) == nil then
		return nil, "record_invalid"
	end
	return row, nil
end

local function deleted(value: unknown): boolean
	return kindOf(value) == DELETED_KIND
end

local function text(value: unknown): string?
	return if type(value) == "string" then value else nil
end

local function push(list: { string }, value: unknown)
	if type(value) == "string" then
		table.insert(list, value)
	end
end

local function inspect(value: unknown): Inspection?
	local kind = kindOf(value)
	local version = versionOf(value)
	local row = Value.raw(value)
	if row == nil or version == nil or (kind ~= INTENT_KIND and kind ~= INDEX_KIND and kind ~= DELETED_KIND) then
		return nil
	end
	local keys: { string } = {}
	if kind == INTENT_KIND then
		for _, item in Value.dense(row.set, 4096) or {} do
			local entry = Value.raw(item)
			push(keys, if entry ~= nil then entry.key else nil)
		end
		for _, item in Value.dense(row.clear, 4096) or {} do
			push(keys, item)
		end
		return table.freeze({
			kind = INTENT_KIND,
			version = version,
			id = text(row.id),
			owner = text(row.owner),
			recordKey = text(row.recordKey),
			keys = table.freeze(keys),
		})
	elseif kind == INDEX_KIND then
		local held = Value.raw(row.reserve)
		return table.freeze({
			kind = INDEX_KIND,
			version = version,
			id = if held ~= nil then text(held.intent) else nil,
			owner = text(row.owner) or (if held ~= nil then text(held.owner) else nil),
			recordKey = text(row.record) or (if held ~= nil then text(held.record) else nil),
			keys = table.freeze(keys),
		})
	end
	return table.freeze({ kind = DELETED_KIND, version = version, id = text(row.id), keys = table.freeze(keys) })
end

local function configure(config: Config): API
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.maxIndexes, 0, 4096) ~= nil, "invalid index limit")
	assert(Value.whole(config.maxIdBytes, 1, 1024) ~= nil, "invalid id limit")
	assert(Value.whole(config.maxHistory, 1, 256) ~= nil, "invalid history limit")
	local maxKeyBytes = config.maxKeyBytes or STORE_KEY_BYTES
	assert(Value.whole(maxKeyBytes, 1, 1024) ~= nil, "invalid key limit")
	local store = config.store
	local intents = config.intents or store
	local proves = config.applied
	local storable = Codec.storable(config.limits or DEFAULT_LIMITS)
	local unfenced = config.unfenced == true

	local function identifier(value: unknown): string?
		return Value.opaque(value, config.maxIdBytes)
	end

	local function keyed(value: unknown): string?
		return Value.opaque(value, maxKeyBytes)
	end

	local function proved(current: unknown, id: string): boolean
		return proves ~= nil and current ~= nil and not deleted(current) and proves(current, id) == true
	end

	local function admit(transaction: Transaction): (Intent?, string?, string?)
		local id, owner = identifier(transaction.id), identifier(transaction.owner)
		if id == nil or owner == nil then
			return nil, "transaction_invalid", "id"
		end
		local recordKey = keyed(transaction.recordKey)
		if recordKey == nil or keyed(config.intentKey(recordKey)) == nil then
			return nil, "transaction_invalid", "key_length"
		end
		local desired = storable(transaction.desired)
		local expected = storable(transaction.expected)
		if not desired.ok then
			return nil, "transaction_invalid", "desired:" .. desired.reason
		end
		if not expected.ok then
			return nil, "transaction_invalid", "expected:" .. expected.reason
		end
		local delete = desired.value == nil
		if transaction.found ~= (expected.value ~= nil) or (delete and not transaction.found) then
			return nil, "transaction_invalid", "found"
		end
		if reserved(expected.value) or reserved(desired.value) then
			return nil, "transaction_invalid", "kind"
		end
		local seen: { [string]: boolean } = { [recordKey] = true, [config.intentKey(recordKey)] = true }
		local set: { Entry } = {}
		for _, entry in transaction.set or {} do
			local key = keyed(entry.key)
			local value = storable(entry.value)
			if key == nil then
				return nil, "transaction_invalid", "key_length"
			end
			if seen[key] or not value.ok or value.value == nil then
				return nil, "transaction_invalid", "set"
			end
			seen[key] = true
			table.insert(set, { key = key, value = value.value })
		end
		local clear: { string } = {}
		for _, raw in transaction.clear or {} do
			local key = keyed(raw)
			if key == nil then
				return nil, "transaction_invalid", "key_length"
			end
			if seen[key] then
				return nil, "transaction_invalid", "clear"
			end
			seen[key] = true
			table.insert(clear, key)
		end
		if #set + #clear > config.maxIndexes then
			return nil, "indexes_exceeded", nil
		end
		local described: { unknown } = {}
		for _, entry in set do
			table.insert(described, entry.key)
			table.insert(described, entry.value)
		end
		local digest = digestOf({
			owner = owner,
			recordKey = recordKey,
			found = transaction.found,
			expected = expected.value,
			desired = desired.value,
			set = described,
			clear = clear,
		})
		return {
			id = id,
			digest = digest,
			owner = owner,
			recordKey = recordKey,
			found = transaction.found,
			expected = expected.value,
			desired = desired.value,
			delete = delete,
			set = set,
			clear = clear,
			seq = 0,
			ready = false,
		},
			nil,
			nil
	end

	local function decodeClosed(raw: unknown): Closed?
		local row = Value.record(raw, CLOSED_FIELDS)
		if row == nil then
			return nil
		end
		local id, digest, outcome, reason, key = row.id, row.digest, row.outcome, row.reason, row.key
		if
			type(id) ~= "string"
			or type(digest) ~= "string"
			or (outcome ~= "committed" and outcome ~= "rolled_back")
			or (reason ~= nil and type(reason) ~= "string")
			or (key ~= nil and type(key) ~= "string")
		then
			return nil
		end
		return {
			id = id,
			digest = digest,
			outcome = if outcome == "committed" then "committed" else "rolled_back",
			reason = if type(reason) == "string" then reason else nil,
			key = if type(key) == "string" then key else nil,
		}
	end

	local function decodeIntent(raw: unknown): (IntentRow?, string?)
		if raw == nil then
			return { seq = 0, recent = {}, pending = nil }, nil
		end
		if kindOf(raw) ~= INTENT_KIND then
			return nil, "intent_invalid"
		end
		local version = versionOf(raw)
		if version ~= nil and version ~= FORMAT then
			return nil, "intent_unsupported"
		end
		local row = Value.record(raw, INTENT_FIELDS)
		if row == nil or version == nil then
			return nil, "intent_invalid"
		end
		local seq = Value.whole(row.seq, 1, MAX_SEQ)
		local listed = Value.dense(row.recent, 256)
		if seq == nil or listed == nil then
			return nil, "intent_invalid"
		end
		local recent: { Closed } = {}
		for _, item in listed do
			local closed = decodeClosed(item)
			if closed == nil then
				return nil, "intent_invalid"
			end
			table.insert(recent, closed)
		end
		if row.state == "closed" then
			return { seq = seq, recent = recent, pending = nil }, nil
		end
		local sets = Value.dense(row.set, 4096)
		local clears = Value.dense(row.clear, 4096)
		local id, digest, owner, recordKey, found, delete =
			row.id, row.digest, row.owner, row.recordKey, row.found, row.delete
		if
			row.state ~= "pending"
			or sets == nil
			or clears == nil
			or type(id) ~= "string"
			or type(digest) ~= "string"
			or type(owner) ~= "string"
			or type(recordKey) ~= "string"
			or type(found) ~= "boolean"
			or type(delete) ~= "boolean"
			or found ~= (row.expected ~= nil)
			or delete ~= (row.desired == nil)
			or (row.ready ~= nil and row.ready ~= true)
		then
			return nil, "intent_invalid"
		end
		local set: { Entry } = {}
		for _, item in sets do
			local entry = Value.record(item, ENTRY_FIELDS, true)
			local key = if entry ~= nil then entry.key else nil
			if entry == nil or type(key) ~= "string" then
				return nil, "intent_invalid"
			end
			table.insert(set, { key = key, value = entry.value })
		end
		local clear: { string } = {}
		for _, key in clears do
			if type(key) ~= "string" then
				return nil, "intent_invalid"
			end
			table.insert(clear, key)
		end
		return {
			seq = seq,
			recent = recent,
			pending = {
				id = id,
				digest = digest,
				owner = owner,
				recordKey = recordKey,
				found = found,
				expected = row.expected,
				desired = row.desired,
				delete = delete,
				set = set,
				clear = clear,
				seq = seq,
				ready = row.ready == true,
			},
		},
			nil
	end

	local function encodeRecent(recent: { Closed }): { unknown }
		local out: { unknown } = {}
		for _, closed in recent do
			local row: { [string]: unknown } = {
				id = closed.id,
				digest = closed.digest,
				outcome = closed.outcome,
				reason = closed.reason,
				key = closed.key,
			}
			table.insert(out, row)
		end
		return out
	end

	local function encodePending(intent: Intent, seq: number, recent: { Closed }): { [string]: unknown }
		local set: { unknown } = {}
		for _, entry in intent.set do
			local row: { [string]: unknown } = { key = entry.key, value = entry.value }
			table.insert(set, row)
		end
		return {
			kind = INTENT_KIND,
			version = FORMAT,
			state = "pending",
			seq = seq,
			recent = encodeRecent(recent),
			id = intent.id,
			digest = intent.digest,
			owner = intent.owner,
			recordKey = intent.recordKey,
			found = intent.found,
			expected = intent.expected,
			desired = intent.desired,
			delete = intent.delete,
			set = set,
			clear = table.clone(intent.clear),
			ready = if intent.ready then true else nil,
		}
	end

	local function encodeClosed(seq: number, recent: { Closed }): { [string]: unknown }
		return { kind = INTENT_KIND, version = FORMAT, state = "closed", seq = seq, recent = encodeRecent(recent) }
	end

	local function decodeIndex(raw: unknown): (IndexRow?, string?)
		if raw == nil then
			return { owner = nil, value = nil, record = nil, seq = nil, reserve = nil }, nil
		end
		if kindOf(raw) ~= INDEX_KIND then
			return nil, "index_invalid"
		end
		local version = versionOf(raw)
		if version ~= nil and version ~= FORMAT then
			return nil, "index_unsupported"
		end
		local row = Value.record(raw, INDEX_FIELDS)
		if row == nil or version == nil then
			return nil, "index_invalid"
		end
		local owner, record, seq = row.owner, row.record, row.seq
		if
			(owner ~= nil and type(owner) ~= "string")
			or (owner ~= nil) ~= (row.value ~= nil)
			or (record ~= nil and type(record) ~= "string")
			or (seq ~= nil and Value.whole(seq, 1, MAX_SEQ) == nil)
		then
			return nil, "index_invalid"
		end
		local reserve: Reserve? = nil
		if row.reserve ~= nil then
			local held = Value.record(row.reserve, RESERVE_FIELDS, true)
			if held == nil then
				return nil, "index_invalid"
			end
			local intent, reserver, from, at = held.intent, held.owner, held.record, Value.whole(held.seq, 1, MAX_SEQ)
			if type(intent) ~= "string" or type(reserver) ~= "string" or type(from) ~= "string" or at == nil then
				return nil, "index_invalid"
			end
			reserve = { intent = intent, owner = reserver, record = from, seq = at, value = held.value }
		end
		return {
			owner = if type(owner) == "string" then owner else nil,
			value = row.value,
			record = if type(record) == "string" then record else nil,
			seq = if type(seq) == "number" then seq else nil,
			reserve = reserve,
		},
			nil
	end

	local function encodeIndex(row: IndexRow): { [string]: unknown }
		local reserve = row.reserve
		local held: { [string]: unknown }? = nil
		if reserve ~= nil then
			held = {
				intent = reserve.intent,
				owner = reserve.owner,
				record = reserve.record,
				seq = reserve.seq,
				value = reserve.value,
			}
		end
		return {
			kind = INDEX_KIND,
			version = FORMAT,
			owner = row.owner,
			value = row.value,
			record = row.record,
			seq = row.seq,
			reserve = held,
		}
	end

	local function writeTo(target: Store, key: string, fence: Fence?, change: Change): Step
		if fence ~= nil and not fence() then
			return { ok = false, reason = "fence_lost", key = key }
		end
		local intended: unknown, refusal: string?, blocker: string? = nil, nil, nil
		local fenced, unchanged = false, false
		local produced: unknown = nil
		local called, result = pcall(target.update, key, function(current: unknown): unknown
			intended, refusal, blocker, fenced, unchanged = nil, nil, nil, false, false
			if fence ~= nil and not fence() then
				fenced = true
				return nil
			end
			intended, refusal, blocker = change(current)
			if refusal == UNTOUCHED then
				refusal = nil
				if produced ~= nil and Codec.equalData(current, produced) then
					intended = current
					return intended
				end
				intended, unchanged = nil, true
				return nil
			end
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
			produced = intended
			return intended
		end)
		if fenced then
			return { ok = false, reason = "fence_lost", key = key }
		end
		if refusal ~= nil then
			return { ok = false, reason = refusal, key = key, definite = true, blocker = blocker }
		end
		if unchanged then
			return { ok = true }
		end
		if not called or type(result) ~= "table" or result.ok ~= true then
			return { ok = false, reason = "store_failed", key = key }
		end
		if intended == nil or not Codec.equalData(result.value, intended) then
			return { ok = false, reason = "readback_mismatch", key = key }
		end
		return { ok = true }
	end

	local function write(key: string, fence: Fence?, change: Change): Step
		return writeTo(store, key, fence, change)
	end

	local function stale(row: IndexRow, intent: Intent): boolean
		local seq = row.seq
		return row.record == intent.recordKey and seq ~= nil and seq > intent.seq
	end

	local function reserve(intent: Intent, entry: Entry, fence: Fence?): Step
		return write(entry.key, fence, function(current: unknown): (unknown, string?, string?)
			local row, invalid = decodeIndex(current)
			if row == nil then
				return nil, invalid or "index_invalid", nil
			end
			if stale(row, intent) then
				return nil, "intent_superseded", nil
			end
			local held = row.reserve
			if held ~= nil then
				if held.intent == intent.id then
					return nil, nil, nil
				end
				if held.owner ~= intent.owner then
					return nil, "index_taken", nil
				end
				return nil, "index_reserved", held.record
			end
			if row.owner ~= nil and row.owner ~= intent.owner then
				return nil, "index_taken", nil
			end
			if row.owner == intent.owner and row.record == intent.recordKey and row.seq == intent.seq then
				return nil, nil, nil
			end
			row.reserve = {
				intent = intent.id,
				owner = intent.owner,
				record = intent.recordKey,
				seq = intent.seq,
				value = entry.value,
			}
			return encodeIndex(row), nil, nil
		end)
	end

	local function unreserve(intent: Intent, entry: Entry, fence: Fence?): Step
		return write(entry.key, fence, function(current: unknown): (unknown, string?, string?)
			local row = decodeIndex(current)
			local held = if row ~= nil then row.reserve else nil
			if row == nil or held == nil or held.intent ~= intent.id then
				return nil, UNTOUCHED, nil
			end
			row.reserve = nil
			return encodeIndex(row), nil, nil
		end)
	end

	local function settle(intent: Intent, entry: Entry, fence: Fence?): Step
		return write(entry.key, fence, function(current: unknown): (unknown, string?, string?)
			local row, invalid = decodeIndex(current)
			if row == nil then
				return nil, invalid or "index_invalid", nil
			end
			local held = row.reserve
			if held ~= nil and held.intent == intent.id then
				local settled: IndexRow = {
					owner = intent.owner,
					value = held.value,
					record = intent.recordKey,
					seq = intent.seq,
					reserve = nil,
				}
				return encodeIndex(settled), nil, nil
			end
			local seq = row.seq
			if row.record == intent.recordKey and seq ~= nil and seq >= intent.seq then
				return nil, nil, nil
			end
			return nil, "index_unsettled", nil
		end)
	end

	local function release(intent: Intent, key: string, fence: Fence?): Step
		return write(key, fence, function(current: unknown): (unknown, string?, string?)
			local row, invalid = decodeIndex(current)
			if row == nil then
				return nil, if invalid == "index_unsupported" then invalid else UNTOUCHED, nil
			end
			if row.owner ~= intent.owner or stale(row, intent) then
				return nil, UNTOUCHED, nil
			end
			row.owner, row.value = nil, nil
			row.record, row.seq = intent.recordKey, intent.seq
			return encodeIndex(row), nil, nil
		end)
	end

	local function inDesiredState(current: unknown, intent: Intent): boolean
		if intent.delete then
			local row = deletedRow(current)
			return row ~= nil and row.id == intent.id
		end
		return current ~= nil and (Codec.equalData(current, intent.desired) or proved(current, intent.id))
	end

	local function inExpectedState(current: unknown, intent: Intent): boolean
		if not intent.found then
			return current == nil or deletedRow(current) ~= nil
		end
		return current ~= nil and not deleted(current) and Codec.equalData(current, intent.expected)
	end

	local function failed(step: Step): Final
		return {
			status = "pending",
			reason = step.reason or "store_failed",
			key = step.key,
			blocker = step.blocker,
			superseded = false,
		}
	end

	local function close(intent: Intent, outcome: string, reason: string?, key: string?, fence: Fence?): Final
		local recorded: Closed? = nil
		local position = 0
		local step = writeTo(
			intents,
			config.intentKey(intent.recordKey),
			fence,
			function(current: unknown): (unknown, string?, string?)
				recorded, position = nil, 0
				local row, invalid = decodeIntent(current)
				if row == nil then
					return nil, invalid or "intent_invalid", nil
				end
				local pending = row.pending
				if pending ~= nil and pending.id == intent.id and pending.digest == intent.digest then
					local recent: { Closed } =
						{ { id = intent.id, digest = intent.digest, outcome = outcome, reason = reason, key = key } }
					for _, closed in row.recent do
						if #recent < config.maxHistory then
							table.insert(recent, closed)
						end
					end
					return encodeClosed(row.seq, recent), nil, nil
				end
				for index, closed in row.recent do
					if closed.id == intent.id and closed.digest == intent.digest then
						recorded, position = closed, index
						return nil, nil, nil
					end
				end
				return nil, "intent_superseded", nil
			end
		)
		if not step.ok then
			if step.definite then
				return { status = "refused", reason = step.reason, key = step.key, superseded = false }
			end
			return failed(step)
		end
		local earlier = recorded
		if earlier == nil then
			return {
				status = if outcome == "committed" then "committed" else "rolled_back",
				reason = reason,
				key = key,
				superseded = false,
			}
		end
		if earlier.outcome == "committed" then
			return { status = "committed", superseded = position > 1 }
		end
		if outcome == "committed" then
			return { status = "refused", reason = "outcome_conflict", key = intent.recordKey, superseded = false }
		end
		return { status = "rolled_back", reason = earlier.reason, key = earlier.key, superseded = false }
	end

	local function rollback(intent: Intent, reason: string, key: string?, blocker: string?, fence: Fence?): Final
		for _, entry in intent.set do
			local step = unreserve(intent, entry, fence)
			if not step.ok then
				return failed(step)
			end
		end
		local closed = close(intent, "rolled_back", reason, key, fence)
		if closed.status == "rolled_back" and closed.reason == reason then
			closed.blocker = blocker
		end
		return closed
	end

	local function ready(intent: Intent, fence: Fence?): Final?
		local settled = false
		local step = writeTo(
			intents,
			config.intentKey(intent.recordKey),
			fence,
			function(current: unknown): (unknown, string?, string?)
				settled = false
				local row, invalid = decodeIntent(current)
				if row == nil then
					return nil, invalid or "intent_invalid", nil
				end
				local pending = row.pending
				if pending == nil or pending.id ~= intent.id or pending.digest ~= intent.digest then
					settled = true
					return nil, nil, nil
				end
				if pending.ready then
					return nil, nil, nil
				end
				pending.ready = true
				return encodePending(pending, row.seq, row.recent), nil, nil
			end
		)
		if settled then
			return rollback(intent, "intent_superseded", intent.recordKey, nil, fence)
		end
		if not step.ok then
			if step.definite then
				return { status = "refused", reason = step.reason, key = step.key, superseded = false }
			end
			return failed(step)
		end
		return nil
	end

	local function finish(intent: Intent, fence: Fence?): Final
		local record = store.read(intent.recordKey)
		if not record.ok then
			return { status = "pending", reason = record.reason, key = intent.recordKey, superseded = false }
		end
		local _, unreadable = deletedRow(record.value)
		if unreadable ~= nil then
			return rollback(intent, unreadable, intent.recordKey, nil, fence)
		end
		local unchanged = intent.found and not intent.delete and Codec.equalData(intent.expected, intent.desired)
		local written = inDesiredState(record.value, intent)
		local decided = intent.ready and unchanged
		if not decided and not written and not inExpectedState(record.value, intent) then
			return rollback(intent, "expected_mismatch", intent.recordKey, nil, fence)
		end
		for _, entry in intent.set do
			local step = reserve(intent, entry, fence)
			if not step.ok then
				if step.definite and (not intent.ready or step.reason == "intent_superseded") then
					return rollback(intent, step.reason or "index_taken", step.key, step.blocker, fence)
				end
				return failed(step)
			end
		end
		if not intent.ready then
			local stopped = ready(intent, fence)
			if stopped ~= nil then
				return stopped
			end
			intent.ready = true
		end
		if not unchanged and not written then
			local wrote = write(intent.recordKey, fence, function(current: unknown): (unknown, string?, string?)
				if inDesiredState(current, intent) then
					return nil, nil, nil
				end
				if not inExpectedState(current, intent) then
					return nil, "expected_mismatch", nil
				end
				if intent.delete then
					return { kind = DELETED_KIND, version = FORMAT, id = intent.id, seq = intent.seq }, nil, nil
				end
				return intent.desired, nil, nil
			end)
			if not wrote.ok then
				if wrote.definite then
					return rollback(intent, wrote.reason or "expected_mismatch", wrote.key, nil, fence)
				end
				return failed(wrote)
			end
		end
		for _, key in intent.clear do
			local step = release(intent, key, fence)
			if not step.ok then
				return failed(step)
			end
		end
		for _, entry in intent.set do
			local step = settle(intent, entry, fence)
			if not step.ok then
				return failed(step)
			end
		end
		return close(intent, "committed", nil, nil, fence)
	end

	local function fenceOf(fence: Fence?): Fence?
		if fence == nil and not unfenced then
			error("indexed write needs a fence; pass one or configure unfenced = true", 3)
		end
		return fence
	end

	local function repairWith(recordKey: string, fence: Fence?): Repair
		local read = intents.read(config.intentKey(recordKey))
		if not read.ok then
			return { ok = false, repaired = false, reason = read.reason, pending = true }
		end
		local row, invalid = decodeIntent(read.value)
		if row == nil then
			return { ok = false, repaired = false, reason = invalid or "intent_invalid", pending = true }
		end
		local intent = row.pending
		if intent == nil then
			return { ok = true, repaired = false, pending = false }
		end
		if intent.recordKey ~= recordKey then
			return { ok = false, repaired = false, reason = "intent_invalid", pending = true }
		end
		local final = finish(intent, fence)
		if final.status == "committed" then
			return { ok = true, repaired = true, outcome = "committed", pending = false }
		elseif final.status == "rolled_back" then
			return {
				ok = true,
				repaired = true,
				outcome = "rolled_back",
				reason = final.reason,
				pending = false,
				key = final.key,
				blocker = final.blocker,
			}
		end
		return {
			ok = false,
			repaired = false,
			reason = final.reason,
			pending = final.status == "pending",
			key = final.key,
			blocker = final.blocker,
		}
	end

	local function repair(recordKey: string, fence: Fence?): Repair
		return repairWith(recordKey, fenceOf(fence))
	end

	local function commit(transaction: Transaction, supplied: Fence?): Outcome
		local fence = fenceOf(supplied)
		local intent, refusal, detail = admit(transaction)
		if intent == nil then
			return { ok = false, reason = refusal or "transaction_invalid", pending = false, detail = detail }
		end
		local repaired = false
		local mode = "opened"
		local replay: Closed? = nil
		local position = 0
		local stored = false
		local late = false
		local prepared = false
		if proves ~= nil then
			local seen = store.read(intent.recordKey)
			late = seen.ok and proved(seen.value, intent.id)
		end
		for attempt = 1, 2 do
			local seq = 0
			local opened = writeTo(
				intents,
				config.intentKey(intent.recordKey),
				fence,
				function(current: unknown): (unknown, string?, string?)
					mode, replay, position, seq, stored, prepared = "opened", nil, 0, 0, false, false
					local row, invalid = decodeIntent(current)
					if row == nil then
						return nil, invalid or "intent_invalid", nil
					end
					local pending = row.pending
					if pending ~= nil then
						if pending.id ~= intent.id then
							return nil, "intent_pending", nil
						end
						if pending.digest ~= intent.digest then
							stored = true
							return nil, "transaction_conflict", nil
						end
						mode, seq, prepared = "resumed", row.seq, pending.ready
						return nil, nil, nil
					end
					for index, closed in row.recent do
						if closed.id == intent.id then
							if closed.digest ~= intent.digest then
								return nil, "transaction_conflict", nil
							end
							mode, replay, position = "replayed", closed, index
							return nil, nil, nil
						end
					end
					if late then
						mode = "proved"
						return nil, nil, nil
					end
					if row.seq >= MAX_SEQ then
						return nil, "sequence_exhausted", nil
					end
					seq = row.seq + 1
					return encodePending(intent, seq, row.recent), nil, nil
				end
			)
			if opened.ok then
				intent.seq = seq
				intent.ready = prepared
				break
			end
			if opened.reason ~= "intent_pending" or attempt == 2 then
				return {
					ok = false,
					reason = opened.reason or "store_failed",
					pending = opened.definite ~= true or stored,
					key = opened.key,
				}
			end
			local mended = repairWith(intent.recordKey, fence)
			if not mended.ok then
				return {
					ok = false,
					reason = "intent_pending",
					pending = false,
					key = mended.key or opened.key,
					blocker = mended.blocker,
					detail = mended.reason,
				}
			end
			repaired = true
		end
		if mode == "proved" then
			local proof = Codec.copyData(intent.desired)
			return {
				ok = true,
				record = if proof.ok then proof.value else nil,
				replayed = true,
				repaired = repaired,
				superseded = true,
			}
		end
		local earlier = replay
		if earlier ~= nil then
			if earlier.outcome ~= "committed" then
				return { ok = false, reason = earlier.reason or "rolled_back", pending = false, key = earlier.key }
			end
			local proved = Codec.copyData(intent.desired)
			return {
				ok = true,
				record = if proved.ok then proved.value else nil,
				replayed = true,
				repaired = repaired,
				superseded = position > 1,
			}
		end
		local final = finish(intent, fence)
		if final.status == "committed" then
			local proved = Codec.copyData(intent.desired)
			return {
				ok = true,
				record = if proved.ok then proved.value else nil,
				replayed = mode == "resumed",
				repaired = repaired,
				superseded = final.superseded,
			}
		end
		return {
			ok = false,
			reason = final.reason or "store_failed",
			pending = final.status == "pending",
			key = final.key,
			blocker = final.blocker,
		}
	end

	local function lookup(indexKey: string): Result.Result<Holder?>
		local read = store.read(indexKey)
		if not read.ok then
			return read
		end
		local row, invalid = decodeIndex(read.value)
		if row == nil then
			return Result.fail(invalid or "index_invalid")
		end
		local owner = row.owner
		if owner == nil then
			return Result.ok(nil)
		end
		local found: Holder = { owner = owner, value = row.value }
		return Result.ok(found)
	end

	local function pending(recordKey: string): Result.Result<string?>
		local read = intents.read(config.intentKey(recordKey))
		if not read.ok then
			return read
		end
		local row, invalid = decodeIntent(read.value)
		if row == nil then
			return Result.fail(invalid or "intent_invalid")
		end
		local intent = row.pending
		return Result.ok(if intent ~= nil then intent.id else nil)
	end

	local function recordOf(recordKey: string): Result.Result<unknown>
		local read = store.read(recordKey)
		if not read.ok then
			return read
		end
		local row, invalid = deletedRow(read.value)
		if invalid ~= nil then
			return Result.fail(invalid)
		end
		return Result.ok(if row ~= nil then nil else read.value)
	end

	local function erase(recordKey: string, indexKeys: { string }, supplied: Fence?): Result.Result<{ string }>
		local fence = fenceOf(supplied)
		local remove = config.remove
		if remove == nil then
			return Result.fail("remove_unavailable")
		end
		local intentKey = config.intentKey(recordKey)
		local marker = intents.read(intentKey)
		if not marker.ok then
			return Result.fail(marker.reason, intentKey)
		end
		local row, invalid = decodeIntent(marker.value)
		if row == nil then
			return Result.fail(invalid or "intent_invalid", intentKey)
		end
		if row.pending ~= nil then
			return Result.fail("intent_pending", intentKey)
		end
		local record = store.read(recordKey)
		if not record.ok then
			return Result.fail(record.reason, recordKey)
		end
		local tombstone, unreadable = deletedRow(record.value)
		if unreadable ~= nil then
			return Result.fail(unreadable, recordKey)
		end
		if record.value ~= nil and tombstone == nil then
			return Result.fail("record_present", recordKey)
		end
		local present: { string } = {}
		for _, key in indexKeys do
			local read = store.read(key)
			if not read.ok then
				return Result.fail(read.reason, key)
			end
			local index, bad = decodeIndex(read.value)
			if index == nil then
				return Result.fail(bad or "index_invalid", key)
			end
			if index.owner ~= nil or index.reserve ~= nil then
				return Result.fail("index_held", key)
			end
			if read.value ~= nil then
				table.insert(present, key)
			end
		end
		local removed: { string } = {}
		local function drop(key: string): Result.Failure?
			if fence ~= nil and not fence() then
				return Result.fail("fence_lost", key)
			end
			local called, result = pcall(remove, key)
			if not called or type(result) ~= "table" or result.ok ~= true then
				return Result.fail("store_failed", key)
			end
			table.insert(removed, key)
			return nil
		end
		for _, key in present do
			local failure = drop(key)
			if failure ~= nil then
				return failure
			end
		end
		if record.value ~= nil then
			local failure = drop(recordKey)
			if failure ~= nil then
				return failure
			end
		end
		if #row.recent > 0 then
			local emptied = writeTo(intents, intentKey, fence, function(current: unknown): (unknown, string?, string?)
				local kept, unreadable = decodeIntent(current)
				if kept == nil then
					return nil, unreadable or "intent_invalid", nil
				end
				if kept.pending ~= nil then
					return nil, "intent_pending", nil
				end
				if kept.seq < 1 then
					return nil, UNTOUCHED, nil
				end
				return encodeClosed(kept.seq, {}), nil, nil
			end)
			if not emptied.ok then
				return Result.fail(emptied.reason or "store_failed", intentKey)
			end
		end
		return Result.ok(removed)
	end

	return table.freeze({
		commit = commit,
		repair = repair,
		lookup = lookup,
		pending = pending,
		record = recordOf,
		erase = erase,
	})
end

return table.freeze({ configure = configure, deleted = deleted, inspect = inspect })
