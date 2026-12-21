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
export type Committed = { ok: true, record: unknown, replayed: boolean, repaired: boolean }
export type Refused = { ok: false, reason: string, pending: boolean, key: string? }
export type Outcome = Committed | Refused
export type Repair = { ok: boolean, repaired: boolean, outcome: string?, reason: string?, pending: boolean }
export type Holder = { read owner: string, read value: unknown }
export type Config = {
	read store: Store,
	read intentKey: (recordKey: string) -> string,
	read maxIndexes: number,
	read maxIdBytes: number,
}
export type API = {
	read commit: (transaction: Transaction, fence: Fence?) -> Outcome,
	read repair: (recordKey: string, fence: Fence?) -> Repair,
	read lookup: (indexKey: string) -> Result.Result<Holder?>,
	read pending: (recordKey: string) -> Result.Result<string?>,
}

type Intent = {
	id: string,
	owner: string,
	recordKey: string,
	found: boolean,
	expected: unknown,
	desired: unknown,
	set: { Entry },
	clear: { string },
}
type Step = { ok: boolean, reason: string?, key: string?, definite: boolean? }

local INTENT_FIELDS: { [string]: boolean } = {
	state = true,
	id = true,
	owner = true,
	recordKey = true,
	found = true,
	expected = true,
	desired = true,
	set = true,
	clear = true,
	outcome = true,
	reason = true,
	key = true,
}
table.freeze(INTENT_FIELDS)

local function configure(config: Config): API
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.maxIndexes, 0, 4096) ~= nil, "invalid index limit")
	assert(Value.whole(config.maxIdBytes, 1, 1024) ~= nil, "invalid id limit")
	local store = config.store

	local function identifier(value: unknown): string?
		return if type(value) == "string" and #value > 0 and #value <= config.maxIdBytes then value else nil
	end

	local function admit(transaction: Transaction): (Intent?, string?)
		local id, owner, recordKey =
			identifier(transaction.id), identifier(transaction.owner), identifier(transaction.recordKey)
		if id == nil or owner == nil or recordKey == nil then
			return nil, "transaction_invalid"
		end
		local desired = Codec.copyData(transaction.desired)
		local expected = Codec.copyData(transaction.expected)
		if
			not desired.ok
			or desired.value == nil
			or not expected.ok
			or (transaction.found and expected.value == nil)
			or (not transaction.found and expected.value ~= nil)
		then
			return nil, "transaction_invalid"
		end
		local seen: { [string]: boolean } = { [recordKey] = true, [config.intentKey(recordKey)] = true }
		local set: { Entry } = {}
		for _, entry in transaction.set or {} do
			local key = identifier(entry.key)
			local value = Codec.copyData(entry.value)
			if key == nil or seen[key] or not value.ok or value.value == nil then
				return nil, "transaction_invalid"
			end
			seen[key] = true
			table.insert(set, { key = key, value = value.value })
		end
		local clear: { string } = {}
		for _, raw in transaction.clear or {} do
			local key = identifier(raw)
			if key == nil or seen[key] then
				return nil, "transaction_invalid"
			end
			seen[key] = true
			table.insert(clear, key)
		end
		if #set + #clear > config.maxIndexes then
			return nil, "indexes_exceeded"
		end
		return {
			id = id,
			owner = owner,
			recordKey = recordKey,
			found = transaction.found,
			expected = expected.value,
			desired = desired.value,
			set = set,
			clear = clear,
		},
			nil
	end

	local function decode(raw: unknown): Intent?
		local row = Value.record(raw, INTENT_FIELDS)
		if row == nil or row.state ~= "pending" then
			return nil
		end
		local sets = Value.raw(row.set)
		local clears = Value.raw(row.clear)
		local found = row.found
		if sets == nil or clears == nil or type(found) ~= "boolean" then
			return nil
		end
		local set: { Entry } = {}
		for _, item in sets do
			local entry = Value.raw(item)
			local key = if entry ~= nil then entry.key else nil
			if entry == nil or type(key) ~= "string" then
				return nil
			end
			table.insert(set, { key = key, value = entry.value })
		end
		local clear: { string } = {}
		for _, key in clears do
			if type(key) ~= "string" then
				return nil
			end
			table.insert(clear, key)
		end
		local admitted = admit({
			id = if type(row.id) == "string" then row.id else "",
			owner = if type(row.owner) == "string" then row.owner else "",
			recordKey = if type(row.recordKey) == "string" then row.recordKey else "",
			found = found,
			expected = row.expected,
			desired = row.desired,
			set = set,
			clear = clear,
		})
		return admitted
	end

	local function encode(intent: Intent): { [string]: unknown }
		local set: { unknown } = {}
		for _, entry in intent.set do
			local row: { [string]: unknown } = { key = entry.key, value = entry.value }
			table.insert(set, row)
		end
		return {
			state = "pending",
			id = intent.id,
			owner = intent.owner,
			recordKey = intent.recordKey,
			found = intent.found,
			expected = intent.expected,
			desired = intent.desired,
			set = set,
			clear = table.clone(intent.clear),
		}
	end

	local function same(left: Intent, right: Intent): boolean
		return Codec.equalData(encode(left), encode(right))
	end

	local function write(key: string, fence: Fence?, change: (unknown) -> (unknown, string?)): Step
		if fence ~= nil and not fence() then
			return { ok = false, reason = "fence_lost", key = key }
		end
		local intended: unknown, refusal: string? = nil, nil
		local called, result = pcall(store.update, key, function(current: unknown): unknown
			intended, refusal = change(current)
			if refusal ~= nil then
				intended = nil
			end
			return intended
		end)
		if refusal ~= nil then
			return { ok = false, reason = refusal, key = key, definite = true }
		end
		if not called or type(result) ~= "table" or result.ok ~= true then
			return { ok = false, reason = "store_failed", key = key }
		end
		if intended == nil or not Codec.equalData(result.value, intended) then
			return { ok = false, reason = "readback_mismatch", key = key }
		end
		return { ok = true }
	end

	local function holderOf(raw: unknown): { owner: string, value: unknown, intent: string?, prior: unknown }?
		local row = Value.raw(raw)
		if row == nil or row.free == true then
			return nil
		end
		local owner = row.owner
		if type(owner) ~= "string" then
			return nil
		end
		local intent = row.intent
		return {
			owner = owner,
			value = row.value,
			intent = if type(intent) == "string" then intent else nil,
			prior = row.prior,
		}
	end

	local function reserve(intent: Intent, entry: Entry, fence: Fence?): Step
		return write(entry.key, fence, function(current: unknown): (unknown, string?)
			local holder = holderOf(current)
			local row = Value.raw(current)
			if current ~= nil and holder == nil and (row == nil or row.free ~= true) then
				return nil, "index_invalid"
			end
			if holder ~= nil and holder.owner ~= intent.owner then
				return nil, "index_taken"
			end
			if holder ~= nil and holder.intent == intent.id then
				return { owner = intent.owner, value = entry.value, intent = intent.id, prior = holder.prior }, nil
			end
			return {
				owner = intent.owner,
				value = entry.value,
				intent = intent.id,
				prior = if holder ~= nil then holder.value else nil,
			},
				nil
		end)
	end

	local function unreserve(intent: Intent, entry: Entry, fence: Fence?): Step
		return write(entry.key, fence, function(current: unknown): (unknown, string?)
			local holder = holderOf(current)
			if holder == nil or holder.owner ~= intent.owner or holder.intent ~= intent.id then
				return if current == nil then { free = true } else current, nil
			end
			if holder.prior ~= nil then
				return { owner = intent.owner, value = holder.prior }, nil
			end
			return { free = true }, nil
		end)
	end

	local function release(intent: Intent, key: string, fence: Fence?): Step
		return write(key, fence, function(current: unknown): (unknown, string?)
			local holder = holderOf(current)
			if holder ~= nil and holder.owner ~= intent.owner then
				return current, nil
			end
			return { free = true }, nil
		end)
	end

	local function settle(intent: Intent, fence: Fence?): Step
		for _, entry in intent.set do
			local step = write(entry.key, fence, function(current: unknown): (unknown, string?)
				local holder = holderOf(current)
				if holder == nil or holder.owner ~= intent.owner then
					return nil, "index_taken"
				end
				return { owner = intent.owner, value = holder.value }, nil
			end)
			if not step.ok then
				return step
			end
		end
		return { ok = true }
	end

	local function close(intent: Intent, outcome: string, reason: string?, key: string?, fence: Fence?): Step
		return write(config.intentKey(intent.recordKey), fence, function(current: unknown): (unknown, string?)
			local pending = decode(current)
			if pending ~= nil and pending.id ~= intent.id then
				return nil, "intent_pending"
			end
			local row = Value.raw(current)
			if pending == nil and row ~= nil and row.state == "closed" and row.id == intent.id then
				return current, nil
			end
			return { state = "closed", id = intent.id, outcome = outcome, reason = reason, key = key }, nil
		end)
	end

	local function rollback(intent: Intent, reason: string, key: string?, fence: Fence?): Refused
		for _, entry in intent.set do
			local step = unreserve(intent, entry, fence)
			if not step.ok then
				return { ok = false, reason = step.reason or "store_failed", pending = true, key = step.key }
			end
		end
		local closed = close(intent, "rolled_back", reason, key, fence)
		if not closed.ok then
			return { ok = false, reason = closed.reason or "store_failed", pending = true, key = closed.key }
		end
		return { ok = false, reason = reason, pending = false, key = key }
	end

	local function finish(intent: Intent, fence: Fence?): Outcome
		local record = store.read(intent.recordKey)
		if not record.ok then
			return { ok = false, reason = record.reason, pending = true, key = intent.recordKey }
		end
		local applied = record.value ~= nil and Codec.equalData(record.value, intent.desired)
		local untouched = if intent.found
			then record.value ~= nil and Codec.equalData(record.value, intent.expected)
			else record.value == nil
		if not applied and not untouched then
			return rollback(intent, "expected_mismatch", intent.recordKey, fence)
		end
		for _, entry in intent.set do
			local step = reserve(intent, entry, fence)
			if not step.ok then
				if step.definite then
					return rollback(intent, step.reason or "index_taken", step.key, fence)
				end
				return { ok = false, reason = step.reason or "store_failed", pending = true, key = step.key }
			end
		end
		if not applied then
			local wrote = write(intent.recordKey, fence, function(current: unknown): (unknown, string?)
				if current ~= nil and Codec.equalData(current, intent.desired) then
					return current, nil
				end
				local matches = if intent.found
					then current ~= nil and Codec.equalData(current, intent.expected)
					else current == nil
				if not matches then
					return nil, "expected_mismatch"
				end
				return intent.desired, nil
			end)
			if not wrote.ok then
				if wrote.definite then
					return rollback(intent, wrote.reason or "expected_mismatch", wrote.key, fence)
				end
				return { ok = false, reason = wrote.reason or "store_failed", pending = true, key = wrote.key }
			end
		end
		for _, key in intent.clear do
			local step = release(intent, key, fence)
			if not step.ok then
				return { ok = false, reason = step.reason or "store_failed", pending = true, key = step.key }
			end
		end
		local settled = settle(intent, fence)
		if not settled.ok then
			return { ok = false, reason = settled.reason or "store_failed", pending = true, key = settled.key }
		end
		local closed = close(intent, "committed", nil, nil, fence)
		if not closed.ok then
			return { ok = false, reason = closed.reason or "store_failed", pending = true, key = closed.key }
		end
		local proof = store.read(intent.recordKey)
		if not proof.ok then
			return { ok = false, reason = proof.reason, pending = false, key = intent.recordKey }
		end
		return { ok = true, record = proof.value, replayed = false, repaired = false }
	end

	local function repair(recordKey: string, fence: Fence?): Repair
		local read = store.read(config.intentKey(recordKey))
		if not read.ok then
			return { ok = false, repaired = false, reason = read.reason, pending = true }
		end
		local row = Value.raw(read.value)
		if read.value == nil or (row ~= nil and row.state == "closed") then
			return { ok = true, repaired = false, pending = false }
		end
		local intent = decode(read.value)
		if intent == nil or intent.recordKey ~= recordKey then
			return { ok = false, repaired = false, reason = "intent_invalid", pending = true }
		end
		local outcome = finish(intent, fence)
		if outcome.ok then
			return { ok = true, repaired = true, outcome = "committed", pending = false }
		end
		if not outcome.pending then
			return { ok = true, repaired = true, outcome = "rolled_back", reason = outcome.reason, pending = false }
		end
		return { ok = false, repaired = false, reason = outcome.reason, pending = true }
	end

	local function commit(transaction: Transaction, fence: Fence?): Outcome
		local intent, refusal = admit(transaction)
		if intent == nil then
			return { ok = false, reason = refusal or "transaction_invalid", pending = false }
		end
		local repaired = false
		local replayed: { outcome: string, reason: string?, key: string? }? = nil
		local resumed = false
		for attempt = 1, 2 do
			replayed, resumed = nil, false
			local opened = write(
				config.intentKey(intent.recordKey),
				fence,
				function(current: unknown): (unknown, string?)
					replayed, resumed = nil, false
					local row = Value.raw(current)
					if current == nil then
						return encode(intent), nil
					end
					if row == nil then
						return nil, "intent_invalid"
					end
					if row.state == "closed" then
						if row.id == intent.id then
							local outcome, reason, key = row.outcome, row.reason, row.key
							replayed = {
								outcome = if type(outcome) == "string" then outcome else "",
								reason = if type(reason) == "string" then reason else nil,
								key = if type(key) == "string" then key else nil,
							}
							return current, nil
						end
						return encode(intent), nil
					end
					local pending = decode(current)
					if pending == nil then
						return nil, "intent_invalid"
					end
					if pending.id ~= intent.id then
						return nil, "intent_pending"
					end
					if not same(pending, intent) then
						return nil, "transaction_conflict"
					end
					resumed = true
					return current, nil
				end
			)
			if opened.ok then
				break
			end
			if opened.reason ~= "intent_pending" or attempt == 2 then
				return {
					ok = false,
					reason = opened.reason or "store_failed",
					pending = opened.reason == "intent_pending" or opened.definite ~= true,
					key = opened.key,
				}
			end
			local mended = repair(intent.recordKey, fence)
			if not mended.ok then
				return {
					ok = false,
					reason = "intent_pending",
					pending = true,
					key = config.intentKey(intent.recordKey),
				}
			end
			repaired = true
		end
		local settled = replayed
		if settled ~= nil then
			if settled.outcome ~= "committed" then
				return { ok = false, reason = settled.reason or "rolled_back", pending = false, key = settled.key }
			end
			local proof = store.read(intent.recordKey)
			if not proof.ok then
				return { ok = false, reason = proof.reason, pending = false, key = intent.recordKey }
			end
			if proof.value == nil or not Codec.equalData(proof.value, intent.desired) then
				return { ok = false, reason = "transaction_conflict", pending = false, key = intent.recordKey }
			end
			return { ok = true, record = proof.value, replayed = true, repaired = repaired }
		end
		local outcome = finish(intent, fence)
		if outcome.ok then
			return { ok = true, record = outcome.record, replayed = resumed, repaired = repaired }
		end
		return outcome
	end

	local function lookup(indexKey: string): Result.Result<Holder?>
		local read = store.read(indexKey)
		if not read.ok then
			return read
		end
		local holder = holderOf(read.value)
		if holder == nil then
			return Result.ok(nil)
		end
		local value = if holder.intent ~= nil then holder.prior else holder.value
		if value == nil then
			return Result.ok(nil)
		end
		local found: Holder = { owner = holder.owner, value = value }
		return Result.ok(found)
	end

	local function pending(recordKey: string): Result.Result<string?>
		local read = store.read(config.intentKey(recordKey))
		if not read.ok then
			return read
		end
		local intent = decode(read.value)
		return Result.ok(if intent ~= nil then intent.id else nil)
	end

	return table.freeze({ commit = commit, repair = repair, lookup = lookup, pending = pending })
end

return table.freeze({ configure = configure })
