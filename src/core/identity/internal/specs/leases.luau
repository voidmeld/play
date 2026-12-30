--!strict

local Lease = require("../../character-lease")
local Result = require("../../../../kernel/result")
local Store = require("../../character-lease-store")

export type Names = {
	read id: string,
	read session: string,
	read acquisition: string,
	read operation: string,
	read ttl: number,
}
export type Limits = {
	read schema: number?,
	read migrate: ((unknown) -> unknown)?,
	read character: number?,
	read zone: number?,
	read session: number?,
}

local function config(limits: Limits): Lease.Config
	return {
		schemaVersion = limits.schema or 7,
		maxRevision = 100,
		maxTime = 10000,
		maxFence = 100,
		characterIdLimit = limits.character or 32,
		zoneIdLimit = limits.zone or 16,
		sessionIdLimit = limits.session or 32,
		acquisitionIdLimit = 32,
		operationIdLimit = 32,
		fingerprintLimit = 64,
		migrate = limits.migrate or function(value: unknown): unknown
			return value
		end,
	}
end

local function keyFor(id: string): string
	return "lease/" .. id
end

local function noRead(): Result.Result<unknown>
	error("unexpected readback")
end

local function port(
	read: (string) -> Result.Result<unknown>,
	update: (string, (unknown) -> unknown) -> Result.Result<unknown>
): Store.Store
	return { read = read, update = update }
end

local function valueOf(outcome: Store.Outcome): Lease.Record
	assert(outcome.ok, if not outcome.ok then outcome.reason else nil)
	return outcome.value
end

local function create(names: Names)
	local record = Lease.create(config({}))
	return table.freeze({
		record = record,
		raw = function(state: Store.Store): unknown
			return Result.unwrap(state.read(keyFor(names.id)))
		end,
		own = function(
			rev: number?,
			expiresAt: number?,
			id: string?,
			session: string?,
			acquisition: string?
		): Lease.Record
			local owned = assert((record.create(id or names.id)))
			owned.revision, owned.expiresAt = rev or 4, expiresAt or 280
			owned.sessionId, owned.acquisitionId = session or names.session, acquisition or names.acquisition
			return owned
		end,
		witness = function(fence: number, operation: string?, fingerprint: string?, id: string?): Lease.Witness
			return {
				characterId = id or names.id,
				operationId = operation or names.operation,
				fingerprint = fingerprint or "identity",
				fence = fence,
				atUnix = 900,
			}
		end,
		claim = function(fence: number, rev: number?, session: string?, acquisition: string?, at: number?): Lease.Claim
			return {
				characterId = names.id,
				sessionId = session or names.session,
				acquisitionId = acquisition or names.acquisition,
				revision = rev or 4,
				fence = fence,
				atUnix = at or 900,
			}
		end,
		acquire = function(
			store: Store.API,
			state: Store.Store,
			now: number?,
			ttl: number?,
			session: string?,
			acquisition: string?
		)
			local holder, claimed = session or names.session, acquisition or names.acquisition
			return store.acquire(state, keyFor, names.id, holder, claimed, now or 100, ttl or names.ttl)
		end,
		renew = function(
			store: Store.API,
			state: Store.Store,
			rev: number?,
			now: number?,
			ttl: number?,
			session: string?,
			acquisition: string?
		)
			local holder, claimed = session or names.session, acquisition or names.acquisition
			return store.renew(state, keyFor, names.id, holder, claimed, rev or 4, now or 100, ttl or 180)
		end,
		release = function(
			store: Store.API,
			state: Store.Store,
			rev: number?,
			session: string?,
			acquisition: string?,
			id: string?
		)
			local holder, claimed = session or names.session, acquisition or names.acquisition
			return store.release(state, keyFor, id or names.id, holder, claimed, rev or 4)
		end,
	})
end

return table.freeze({
	config = config,
	keyFor = keyFor,
	noRead = noRead,
	port = port,
	valueOf = valueOf,
	create = create,
})
