--!strict
--!native

local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type CollectionSet = { [string]: boolean }
export type Outcome = "committed" | "replayed" | "rejected"

export type Result<T> = {
	state: T,
	outcome: Outcome,
	reason: string?,
}

export type Config<T> = {
	ledgerPrefix: string,
	orderPrefix: string,
	maxTransactionId: number,
	maxRecords: number,
	copy: (T) -> T,
	collections: (T) -> CollectionSet?,
	withCollections: (T, CollectionSet) -> T,
	pinned: (T, string) -> boolean,
}
local System = {}
function System.transactions<T>(config: Config<T>)
	local LEDGER_PREFIX = config.ledgerPrefix
	local ORDER_PREFIX = config.orderPrefix
	local MAX_TRANSACTION_ID = config.maxTransactionId
	local MAX_RECORDS = config.maxRecords
	local Reason = {
		malformedTransactionId = "malformed_transaction_id",
		profileNotLedgered = "profile_not_ledgered",
		effectRejected = "effect_rejected",
		ledgerDropped = "ledger_dropped",
		ledgerFull = "ledger_full",
	}

	local function ledgerKey(transactionId: unknown): string?
		local id = Value.identifier(transactionId, MAX_TRANSACTION_ID)
		return if id ~= nil then LEDGER_PREFIX .. id else nil
	end

	local function isRecorded(collections: unknown, transactionId: unknown): boolean
		local key, held = ledgerKey(transactionId), Value.raw(collections)
		return key ~= nil and held ~= nil and held[key] == true
	end

	local function isMarker(key: string): boolean
		return string.sub(key, 1, #ORDER_PREFIX) == ORDER_PREFIX
	end

	local function recordedKeys(collections: CollectionSet): { string }
		local keys: { string } = {}
		for id, held in collections do
			if
				held == true
				and type(id) == "string"
				and string.sub(id, 1, #LEDGER_PREFIX) == LEDGER_PREFIX
				and not isMarker(id)
			then
				keys[#keys + 1] = id
			end
		end
		return keys
	end

	local function orderedKeys(collections: CollectionSet, carried: { string }): ({ string }, { string })
		local markers = {}
		for key, held in collections do
			if type(key) == "string" and isMarker(key) and held == true then
				markers[#markers + 1] = key
			end
		end
		table.sort(markers)
		local ordered = {}
		local seen = {}
		for _, marker in markers do
			for key in string.gmatch(string.sub(marker, #ORDER_PREFIX + 1), "[^|]+") do
				if collections[key] == true and not isMarker(key) and not seen[key] then
					seen[key] = true
					ordered[#ordered + 1] = key
				end
			end
		end
		local missing = {}
		for _, key in carried do
			if not seen[key] then
				missing[#missing + 1] = key
			end
		end
		table.sort(missing)
		table.move(missing, 1, #missing, #ordered + 1, ordered)
		return ordered, markers
	end

	local function commit(profile: T, transactionId: unknown, effect: (T) -> (T?, string?)): Result<T>
		local function reject(reason: string): Result<T>
			return { state = profile, outcome = "rejected", reason = reason }
		end
		local key = ledgerKey(transactionId)
		if key == nil then
			return reject(Reason.malformedTransactionId)
		end
		local collections = config.collections(profile)
		if collections == nil or type(effect) ~= "function" then
			return reject(Reason.profileNotLedgered)
		end
		local carried = recordedKeys(collections)
		local order, oldMarkers = orderedKeys(collections, carried)
		if collections[key] == true then
			local currentMarker = ORDER_PREFIX .. table.concat(order, "|")
			if #oldMarkers == 1 and oldMarkers[1] == currentMarker then
				return { state = profile, outcome = "replayed", reason = nil }
			end
			local repaired = table.clone(collections)
			for _, marker in oldMarkers do
				repaired[marker] = nil
			end
			repaired[currentMarker] = true
			return { state = config.withCollections(profile, repaired), outcome = "replayed", reason = nil }
		end
		local produced, rejection = effect(config.copy(profile))
		if produced == nil then
			return reject(rejection or Reason.effectRejected)
		end
		local applied = config.collections(produced)
		if applied == nil then
			return reject(Reason.ledgerDropped)
		end
		for _, held in carried do
			if applied[held] ~= true then
				return reject(Reason.ledgerDropped)
			end
		end
		if #recordedKeys(applied) ~= #carried then
			return reject(Reason.ledgerDropped)
		end

		local marked = table.clone(applied)
		marked[key] = true
		local candidate = config.withCollections(produced, marked)
		table.insert(order, key)
		while #order > MAX_RECORDS do
			local removable = Read.indexOf(order, function(recorded: string): boolean
				return not config.pinned(candidate, recorded)
			end)
			if removable == nil then
				return reject(Reason.ledgerFull)
			end
			marked[assert(table.remove(order, removable))] = nil
		end
		for _, marker in oldMarkers do
			marked[marker] = nil
		end
		marked[ORDER_PREFIX .. table.concat(order, "|")] = true
		return { state = config.withCollections(produced, marked), outcome = "committed", reason = nil }
	end

	return table.freeze({
		LEDGER_PREFIX = LEDGER_PREFIX,
		MAX_TRANSACTION_ID = MAX_TRANSACTION_ID,
		MAX_RECORDS = MAX_RECORDS,
		Reason = Reason,
		ledgerKey = ledgerKey,
		isRecorded = isRecorded,
		recordedKeys = recordedKeys,
		commit = commit,
	})
end
return table.freeze(System)
