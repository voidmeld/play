--!strict

local Account = require("../../core/identity/account")
local AccountLease = require("../../core/identity/account-lease")
local NameRecord = require("../../core/identity/name-record")
local Result = require("../../kernel/result")
local Transition = require("../../core/internal/transition")
local Value = require("../../kernel/value")

type Raw = Value.Raw
type Lease = AccountLease.Lease
type Names = NameRecord.Record

export type Need = <V>(V?, string?) -> V
export type Stop = (string?) -> ()
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type Host<E> = {
	read repository: Repository<E>,
	read validate: (unknown) -> Account.Account<E>?,
	read equal: (unknown, unknown) -> boolean,
	read validateName: (unknown) -> Names?,
	read strict: boolean,
	read now: () -> number,
	read leaseSeconds: number,
}
export type Ledger<E> = {
	read load: (userId: number) -> (Account.Account<E>?, string?),
	read swap: (current: Account.Account<E>, desired: Account.Account<E>) -> (Account.Account<E>?, string?),
	read acquire: (userId: number, operationId: string) -> (Lease?, string?),
	read release: (userId: number, operationId: string, revision: number, fence: number) -> (boolean, string?),
	read vacate: (displayName: string, userId: number, characterId: string, fallback: string) -> string?,
}
export type Live<E, S> = { account: Account.Account<E>, state: S }
export type Steps<E, S> = {
	read userId: number,
	read ledger: Ledger<E>,
	read live: Live<E, S>,
	read held: (S) -> Transition.Phased,
	read open: { [string]: boolean },
	read transition: (unknown, unknown) -> (Account.Account<E>?, string?),
	read clear: (unknown) -> (Account.Account<E>?, string?),
	read takeover: (unknown, unknown) -> Transition.Result<S>,
	read requestRollback: (unknown, unknown) -> Transition.Result<S>,
	read need: Need,
	read stop: Stop,
}

local MAX_SAFE_INTEGER = 9007199254740991

local Ops = {}

function Ops.owner(value: unknown): number?
	return Value.whole(value, 1, MAX_SAFE_INTEGER)
end

function Ops.whole(value: unknown, minimum: number): boolean
	return Value.whole(value, minimum, MAX_SAFE_INTEGER) ~= nil
end

function Ops.plain(value: unknown): boolean
	return type(value) == "table" and getmetatable(value) == nil
end

function Ops.detailed(base: string, detail: unknown): string
	return if type(detail) == "string" and #detail > 0 then base .. ":" .. detail else base
end

function Ops.call<Args...>(callback: (Args...) -> boolean, ...: Args...): boolean
	local called, accepted = pcall(callback, ...)
	return called and accepted == true
end

function Ops.detailedCall<Args...>(callback: (Args...) -> (boolean, unknown), ...: Args...): (boolean, unknown)
	local called, accepted, detail = pcall(callback, ...)
	if called and accepted == true then
		return true, nil
	end
	return false, if called then detail else accepted
end

function Ops.accepted(outcome: unknown): boolean
	local row = Value.raw(outcome)
	return row ~= nil and row.ok == true
end

function Ops.reasonOf(outcome: unknown, fallback: string): string
	local row = Value.raw(outcome)
	return if row ~= nil and type(row.reason) == "string" then row.reason else fallback
end

function Ops.refusal(outcome: unknown, fallback: string): string?
	return if Ops.accepted(outcome) then nil else Ops.reasonOf(outcome, fallback)
end

function Ops.valueOf<T>(outcome: Result.Result<T>, strict: boolean, fallback: string): (T?, string?)
	if type(outcome) ~= "table" or not outcome.ok or (strict and not Ops.accepted(outcome)) then
		return nil, Ops.reasonOf(outcome, fallback)
	end
	return outcome.value, nil
end

function Ops.methods(raw: unknown, names: { string }): boolean
	local row = Value.raw(raw)
	if row == nil then
		return false
	end
	for _, name in names do
		if type(row[name]) ~= "function" then
			return false
		end
	end
	return true
end

function Ops.keyed<T>(keyFor: (T) -> string?, value: T?): string?
	if value == nil then
		return nil
	end
	local ok, key = pcall(keyFor, value)
	return if ok and type(key) == "string" and #key > 0 then key else nil
end

function Ops.indexOf(rows: { read [number]: { read characterId: string } }, characterId: unknown): number?
	for index, row in rows do
		if row.characterId == characterId then
			return index
		end
	end
	return nil
end

function Ops.attempt<T>(refused: (string?) -> T, failure: string?, run: (Need, Stop) -> T): T
	local halt = {}
	local reason: string? = nil
	local function need<V>(value: V?, why: string?): V
		if value == nil then
			reason = why
			error(halt, 0)
		end
		return value
	end
	local ok, result = pcall(run, need, function(why: string?)
		if why ~= nil then
			need(nil, why)
		end
	end)
	if ok then
		return result
	end
	if result ~= halt then
		if failure == nil then
			error(result, 0)
		end
		reason = failure
	end
	return refused(reason)
end

function Ops.ledger<E>(host: Host<E>): Ledger<E>
	local repository, strict = host.repository, host.strict
	return {
		load = function(userId: number): (Account.Account<E>?, string?)
			local value, reason = Ops.valueOf(repository.loadAccount(userId), strict, "account_readback_invalid")
			if reason ~= nil then
				return nil, reason
			end
			local account = host.validate(value)
			if account == nil or account.userId ~= userId then
				return nil, "account_readback_invalid"
			end
			return account, nil
		end,
		swap = function(current: Account.Account<E>, desired: Account.Account<E>): (Account.Account<E>?, string?)
			local value, reason =
				Ops.valueOf(repository.compareAndSwapAccount(current, desired), strict, "account_conflict")
			if reason ~= nil then
				return nil, reason
			end
			local readback = host.validate(value)
			if readback == nil or not host.equal(readback, desired) then
				return nil, "account_readback_invalid"
			end
			return readback, nil
		end,
		acquire = function(userId: number, operationId: string): (Lease?, string?)
			local at = host.now()
			return AccountLease.held(
				repository.acquireAccountLease(userId, operationId, operationId, at, host.leaseSeconds),
				userId,
				operationId,
				at
			)
		end,
		release = function(userId: number, operationId: string, revision: number, fence: number): (boolean, string?)
			return AccountLease.cleared(
				repository.releaseAccountLease(userId, operationId, operationId, revision, fence),
				userId,
				revision,
				fence
			)
		end,
		vacate = function(displayName: string, userId: number, characterId: string, fallback: string): string?
			local value, reason =
				Ops.valueOf(repository.releaseName(displayName, userId, characterId), strict, fallback)
			if reason ~= nil then
				return reason
			end
			local readback = host.validateName(value)
			return if readback == nil or readback.claim ~= false then "name_readback_invalid" else nil
		end,
	}
end

function Ops.saga<E, S>(steps: Steps<E, S>)
	local live, ledger, userId, held = steps.live, steps.ledger, steps.userId, steps.held
	local need, stop = steps.need, steps.stop

	local function event(fields: Raw): Raw
		local state = held(live.state)
		fields.expectedRevision, fields.expectedFence = state.revision, state.fence
		return fields
	end

	local function stamped(field: string): Raw
		local state = held(live.state)
		return {
			operationId = state.operationId,
			fingerprint = state.fingerprint,
			characterId = state.characterId,
			revision = state.revision,
			fence = state.fence,
			[field] = true,
		}
	end

	local function receipt(field: string): Raw
		return event({ readback = stamped(field) })
	end

	local function apply(step: Transition.Result<S>): string?
		if not step.ok then
			return step.reason
		end
		local desired, reason = steps.transition(live.account, step.state)
		if desired == nil then
			return reason or "account_transition_invalid"
		end
		local readback, saveReason = ledger.swap(live.account, desired)
		if readback == nil then
			return saveReason
		end
		live.account, live.state = readback, step.state
		return nil
	end

	local function lease()
		local state = held(live.state)
		local found = need(ledger.acquire(userId, state.operationId))
		if found.fence == state.fence and found.revision == state.leaseRevision then
			return
		end
		if found.fence <= state.fence or found.revision <= state.leaseRevision then
			stop("lease_readback_invalid")
		end
		local readback = stamped("acquired")
		readback.revision, readback.fence, readback.leaseRevision = state.revision + 1, found.fence, found.revision
		local taken = steps.takeover(
			live.state,
			event({ fence = found.fence, leaseRevision = found.revision, readback = readback })
		)
		if not taken.ok then
			stop(taken.reason)
		elseif apply(taken) ~= nil then
			stop("lease_takeover_failed")
		end
	end

	local function release()
		local state = held(live.state)
		local released, reason = ledger.release(userId, state.operationId, state.leaseRevision, state.fence)
		need(if released then true else nil, reason)
	end

	local function clear()
		local desired = need((steps.clear(live.account)), "account_conflict")
		live.account = need((ledger.swap(live.account, desired)), "account_conflict")
	end

	return {
		event = event,
		stamped = stamped,
		receipt = receipt,
		apply = apply,
		lease = lease,
		release = release,
		clear = clear,
		unwind = function(reason: string, undo: (() -> ())?)
			lease()
			if undo ~= nil then
				undo()
			end
			release()
			clear()
			stop(reason)
		end,
		rollback = function(reason: string, before: (() -> ())?, observe: () -> Transition.Result<S>)
			local phase = held(live.state).phase
			if phase ~= "rolling_back" then
				if not steps.open[phase] then
					stop(reason)
				end
				lease()
				if apply(steps.requestRollback(live.state, receipt("acknowledged"))) ~= nil then
					stop(reason)
				end
			end
			if before ~= nil then
				before()
			end
			lease()
			if apply(observe()) ~= nil then
				stop(reason)
			end
		end,
	}
end

return table.freeze(Ops)
