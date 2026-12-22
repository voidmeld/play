--!strict
local Value = require("../../kernel/value")

export type Kind = "gather" | "skin" | "craft" | "fish"

export type Session = {
	kind: Kind,
	key: string,
	startedAt: number,
	endsAt: number,
	startX: number,
	startZ: number,
	startHealth: number,
	verdict: ("interrupt" | "complete")?,
	reason: string?,
}

export type Sample = {
	now: number,
	x: number,
	z: number,
	health: number,
	alive: boolean,
	inCombat: boolean,
	arrivalProtected: boolean?,
}

local System = {}

function System.create(config: { moveTolerance: number, blocked: (Kind, Sample) -> string? })
	local Session = {}
	local MOVE_TOLERANCE = config.moveTolerance
	assert(type(MOVE_TOLERANCE) == "number" and MOVE_TOLERANCE >= 0, "invalid move tolerance")

	local function measured(sample: Sample): boolean
		return Value.finite(sample.now)
			and Value.finite(sample.x)
			and Value.finite(sample.z)
			and Value.finite(sample.health)
	end

	local function timed(session: Session): boolean
		return Value.finite(session.endsAt)
			and Value.finite(session.startX)
			and Value.finite(session.startZ)
			and Value.finite(session.startHealth)
	end

	local function ended(session: Session): boolean
		return session.verdict == "interrupt" or session.verdict == "complete"
	end

	function Session.begin(kind: Kind, key: string, durationSec: number, sample: Sample): (Session?, string?)
		if not Value.finite(durationSec) or durationSec <= 0 or not measured(sample) then
			return nil, "invalid_sample"
		end
		local endsAt = sample.now + durationSec
		if not Value.finite(endsAt) then
			return nil, "invalid_sample"
		end
		if not sample.alive then
			return nil, "dead"
		end
		local blocked = config.blocked(kind, sample)
		if blocked ~= nil then
			return nil, blocked
		end
		if sample.inCombat then
			return nil, "in_combat"
		end
		return {
			kind = kind,
			key = key,
			startedAt = sample.now,
			endsAt = endsAt,
			startX = sample.x,
			startZ = sample.z,
			startHealth = sample.health,
		},
			nil
	end

	function Session.check(session: Session, sample: Sample): (string, string?)
		if session.verdict == "complete" then
			return "complete", nil
		elseif session.verdict == "interrupt" then
			return "interrupt", session.reason
		end
		if not timed(session) then
			return "interrupt", "invalid_session"
		end
		if not measured(sample) then
			return "interrupt", "invalid_sample"
		end
		if not sample.alive then
			return "interrupt", "dead"
		end
		local blocked = config.blocked(session.kind, sample)
		if blocked ~= nil then
			return "interrupt", blocked
		end
		if sample.inCombat then
			return "interrupt", "in_combat"
		end
		if sample.health < session.startHealth then
			return "interrupt", "damaged"
		end
		local dx = sample.x - session.startX
		local dz = sample.z - session.startZ
		if dx * dx + dz * dz > MOVE_TOLERANCE * MOVE_TOLERANCE then
			return "interrupt", "moved"
		end
		if sample.now >= session.endsAt then
			return "complete", nil
		end
		return "continue", nil
	end

	function Session.advance(session: Session, sample: Sample): (Session, string, string?)
		local verdict, reason = Session.check(session, sample)
		if verdict == "continue" or ended(session) then
			return session, verdict, reason
		end
		local kept = table.clone(session)
		kept.verdict = if verdict == "complete" then "complete" else "interrupt"
		kept.reason = reason
		local sealed: unknown = kept
		if type(sealed) == "table" then
			table.freeze(sealed)
		end
		return kept, verdict, reason
	end

	Session.MOVE_TOLERANCE = MOVE_TOLERANCE

	return Value.freezeDeep(Session)
end

return Value.freezeDeep(System)
