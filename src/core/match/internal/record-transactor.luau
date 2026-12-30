--!strict
--!native

local Atomic = require("../../../kernel/store")
local Codec = require("../../../kernel/codec")
local Result = require("../../../kernel/result")

export type Change<S, A> = (S?, A, number) -> Result.Result<S>
export type Write = (string, (unknown, number) -> (unknown, string?)) -> Result.Result<Atomic.Readback>
export type Deps<R, S, A> = {
	read key: string,
	read records: { read copy: Codec.Decoder<R>, read view: (R) -> (S?, A), read install: (R, S) -> R },
	read sleep: (number) -> (),
	read retrySeconds: number,
	read maxAttempts: number,
}

return function<R, S, A>(deps: Deps<R, S, A>, write: Write)
	local records = deps.records

	local function retrying<T>(pending: string, run: () -> Result.Result<T>): Result.Result<T>
		local outcome = run()
		for _ = 2, deps.maxAttempts do
			if outcome.ok or outcome.reason ~= pending then
				break
			end
			deps.sleep(deps.retrySeconds)
			outcome = run()
		end
		return outcome
	end

	local function decode(raw: unknown, create: (() -> R)?): Result.Result<R>
		if raw == nil then
			return if create ~= nil then Result.ok(create()) else Result.fail("region_missing")
		end
		local record, reason = records.copy(raw)
		return if record == nil then Result.fail(reason or "record_invalid") else Result.ok(record)
	end

	local function transact(change: Change<S, A>, create: (() -> R)?): Result.Result<R>
		local outcome = retrying("write_pending", function(): Result.Result<Atomic.Readback>
			return write(deps.key, function(raw: unknown, now: number): (unknown, string?)
				local current = decode(raw, create)
				if not current.ok then
					return nil, current.reason
				end
				local record = current.value
				local state, authority = records.view(record)
				local changed = change(state, authority, now)
				if not changed.ok then
					return nil, changed.reason
				end
				return records.install(record, changed.value), nil
			end)
		end)
		if not outcome.ok then
			return Result.fail(outcome.reason)
		end
		return decode(outcome.value)
	end

	return { retrying = retrying, transact = transact }
end
