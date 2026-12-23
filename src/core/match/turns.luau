--!strict
--!native

export type Receipt = { actor: number, fingerprint: string, revision: number }
export type Record<S> = {
	id: string,
	players: { number },
	kind: string,
	revision: number,
	createdAt: number,
	updatedAt: number,
	deadline: number?,
	state: S,
	receipts: { [string]: Receipt },
}
export type Request = { id: string, revision: number, fingerprint: string }
export type Refusal = "REQUEST_REUSED" | "REVISION" | "CLOCK" | "TURN" | "ENDED" | "FORBIDDEN"
export type Admission =
	{ status: "admitted", at: number, seat: number }
	| { status: "applied" }
	| {
		status: "refused",
		reason: Refusal,
	}
export type Config = {
	deadlines: { [string]: number },
	clockSkew: number,
	maximumPlayers: number,
}

local Turns = {}

local function finite(value: number): boolean
	return value == value and value > -math.huge and value < math.huge
end

local function seatOf<S>(record: Record<S>, actor: number): number?
	return table.find(record.players, actor)
end

function Turns.rules(config: Config)
	assert(finite(config.clockSkew) and config.clockSkew >= 0, "invalid clock skew")
	assert(config.maximumPlayers >= 2 and config.maximumPlayers % 1 == 0, "invalid player limit")
	for kind, seconds in config.deadlines do
		assert(kind ~= "" and finite(seconds) and seconds >= 0, "invalid deadline for " .. kind)
	end
	local deadlines = table.clone(config.deadlines)

	local function deadline(kind: string, now: number): number?
		local seconds = deadlines[kind]
		assert(seconds ~= nil, "unknown match kind: " .. kind)
		return if seconds == 0 then nil else now + seconds
	end

	local function new<S>(id: string, players: { number }, kind: string, state: S, now: number): Record<S>
		assert(id ~= "", "invalid match id")
		assert(#players >= 2 and #players <= config.maximumPlayers, "invalid player count")
		for index, player in players do
			assert(table.find(players, player) == index, "duplicate player")
		end
		assert(finite(now), "invalid time")
		return {
			id = id,
			players = table.clone(players),
			kind = kind,
			revision = 0,
			createdAt = now,
			updatedAt = now,
			deadline = deadline(kind, now),
			state = state,
			receipts = {},
		}
	end

	local function admit<S>(
		record: Record<S>,
		actor: number,
		request: Request,
		now: number,
		turn: number?,
		anySeat: boolean
	): Admission
		local seat = seatOf(record, actor)
		if seat == nil then
			return { status = "refused", reason = "FORBIDDEN" }
		end
		local receipt = record.receipts[request.id]
		if receipt then
			if receipt.actor == actor and receipt.fingerprint == request.fingerprint then
				return { status = "applied" }
			end
			return { status = "refused", reason = "REQUEST_REUSED" }
		end
		if turn == nil then
			return { status = "refused", reason = "ENDED" }
		end
		if request.revision ~= record.revision then
			return { status = "refused", reason = "REVISION" }
		end
		if now + config.clockSkew < record.updatedAt then
			return { status = "refused", reason = "CLOCK" }
		end
		if not anySeat and turn ~= seat then
			return { status = "refused", reason = "TURN" }
		end
		return { status = "admitted", at = math.max(now, record.updatedAt), seat = seat }
	end

	local function commit<S>(
		record: Record<S>,
		actor: number,
		request: Request,
		state: S,
		at: number,
		ended: boolean
	): Record<S>
		assert(seatOf(record, actor) ~= nil, "actor is not a player")
		assert(record.receipts[request.id] == nil, "request already applied")
		assert(request.revision == record.revision, "stale revision")
		assert(finite(at) and at >= record.updatedAt, "time moved backwards")
		local result = table.clone(record)
		result.revision = record.revision + 1
		result.state = state
		result.updatedAt = at
		result.deadline = if ended then nil else deadline(record.kind, at)
		result.receipts = table.clone(record.receipts)
		result.receipts[request.id] = { actor = actor, fingerprint = request.fingerprint, revision = result.revision }
		return result
	end

	local function expire<S>(
		record: Record<S>,
		now: number,
		timeout: (state: S, seat: number) -> S,
		turn: number?
	): Record<S>
		if turn == nil or record.deadline == nil or now < record.deadline or now < record.updatedAt then
			return record
		end
		local result = table.clone(record)
		result.revision = record.revision + 1
		result.state = timeout(record.state, turn)
		result.updatedAt = now
		result.deadline = nil
		return result
	end

	return table.freeze({ deadline = deadline, new = new, admit = admit, commit = commit, expire = expire })
end

Turns.seat = seatOf

return table.freeze(Turns)
