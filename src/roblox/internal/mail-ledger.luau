--!strict

local Mail = require("../../core/mail/mailbox")
local Read = require("../../core/internal/read")
local Transfer = require("../profile-transfer")

export type Context = Transfer.Identity
export type Envelope = Mail.Envelope
export type Pointer = Mail.Pointer
export type Result = {
	ok: boolean,
	reason: string?,
	pending: boolean?,
	envelope: Envelope?,
	outcomes: { [string]: Result }?,
}
export type Outcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Effect<P> = (P) -> (P?, string?)
export type Dependencies<P, Surface> = {
	profiles: Surface,
	envelopes: {
		read getOutcome: (string) -> Outcome,
		read updateOutcome: (string, (Envelope?) -> Envelope?) -> Outcome,
	},
	contextFor: (number) -> Context?,
	identity: ((unknown) -> unknown)?,
	resolveRecipient: (number, unknown, number) -> unknown,
	tradeable: (number, P, string, number) -> boolean,
	allowed: (number, number) -> boolean,
	reserveInbox: (number, string, Envelope) -> (boolean, string?),
	releaseInbox: (number, string, Envelope) -> boolean,
	releaseRecipientInbox: ((number, string, Envelope) -> boolean)?,
	clock: () -> number,
	ttlSec: number,
	requireSessions: boolean?,
}
export type Config<P, Surface> = {
	read identity: (unknown) -> unknown,
	read core: Mail.Mailbox<P>,
	read profileFor: (Surface, (number) -> Context?, number) -> (P?, Context?),
	read commit: (Surface, Context, string, Effect<P>) -> Transfer.Result,
	read update: (Surface, Context, (P) -> P) -> (),
	read characterId: (P) -> string?,
	read pointers: (P) -> { [string]: Pointer }?,
	read withPointers: (P, { [string]: Pointer }) -> P,
	read envelopeKey: (string) -> string,
	read transactionId: (string, string) -> string,
	read senderId: (string) -> number?,
	read maxUserId: number,
	read maxPointers: number,
	read maxTtlSec: number,
	read idLimit: number,
	read rateWindowSec: number,
	read rateLimit: number,
	read lettersPerLoad: number?,
}
type Pointers = { [string]: Mail.Pointer }
type Change = (Envelope?) -> Envelope?

local sameSession = Transfer.sameSession

local function characterOf(envelope: Envelope, userId: number): string?
	return if envelope.senderId == userId then envelope.senderCharacterId else envelope.recipientCharacterId
end

local function create<P, Surface>(config: Config<P, Surface>, deps: Dependencies<P, Surface>)
	local core = config.core

	local function profileFor(userId: number): (P?, Context?)
		return config.profileFor(deps.profiles, deps.contextFor, userId)
	end

	local function pointersOf(profile: P?): Pointers?
		local pointers = if profile ~= nil then config.pointers(profile) else nil
		return if type(pointers) == "table" then pointers else nil
	end

	local function commit(
		userId: number,
		envelope: Envelope,
		phase: string,
		expected: Context?,
		effect: Effect<P>
	): Transfer.Result
		local id = config.transactionId(envelope.id, phase)
		local profile, context = profileFor(userId)
		local characterId = characterOf(envelope, userId)
		if
			profile == nil
			or context == nil
			or (deps.requireSessions and (not sameSession(expected, context) or characterId ~= context.characterId))
		then
			return { ok = false, outcome = "not_durable", reason = "session_unavailable" }
		end
		local function guarded(source: P): (P?, string?)
			if
				deps.requireSessions
				and (not sameSession(context, deps.contextFor(userId)) or config.characterId(source) ~= characterId)
			then
				return nil, "session_replaced"
			end
			return effect(source)
		end
		return Transfer.settle(
			deps.contextFor,
			userId,
			context,
			deps.requireSessions == true,
			function(): Transfer.Result
				return config.commit(deps.profiles, context, id, guarded)
			end
		)
	end

	local function withPointer(profile: P, envelope: Envelope, intent: "hold" | "claim"): (P?, string?)
		local held = config.pointers(profile)
		if held ~= nil and type(held) ~= "table" then
			return nil, "pending_mail_invalid"
		end
		local pointers = table.clone(held or {})
		if pointers[envelope.id] == nil and Read.count(pointers) >= config.maxPointers then
			return nil, "pending_mail_invalid"
		end
		pointers[envelope.id] = { id = envelope.id, envelope = envelope, intent = intent }
		return config.withPointers(profile, pointers), nil
	end

	local function clearPointer(userId: number, envelope: Envelope, expected: Context?): boolean
		local profile, context = profileFor(userId)
		local pointers = pointersOf(profile)
		local characterId = characterOf(envelope, userId)
		if
			profile == nil
			or context == nil
			or pointers == nil
			or (pointers[envelope.id] == nil and deps.requireSessions and config.characterId(profile) ~= characterId)
		then
			return true
		end
		local cleared = false
		config.update(deps.profiles, context, function(source): P
			cleared = not deps.requireSessions
				or (sameSession(expected, deps.contextFor(userId)) and config.characterId(source) == characterId)
			if not cleared then
				return source
			end
			local remaining = table.clone(config.pointers(source) or {})
			remaining[envelope.id] = nil
			return config.withPointers(source, remaining)
		end)
		return cleared
			and commit(userId, envelope, "clear", expected, function(source): (P?, string?)
				return source, nil
			end).ok
	end

	local function read(id: string): (Envelope?, boolean)
		local ok, result = pcall(deps.envelopes.getOutcome, config.envelopeKey(id))
		if not ok or type(result) ~= "table" or result.ok ~= true then
			return nil, false
		end
		local envelope = core.read(result.value)
		if result.value ~= nil and (envelope == nil or envelope.id ~= id) then
			return nil, false
		end
		return envelope, true
	end

	local function write(id: string, phase: string, transform: Change): Envelope?
		local ok, result = pcall(deps.envelopes.updateOutcome, config.envelopeKey(id), transform)
		local decoded = if ok and type(result) == "table" and result.ok then core.read(result.value) else nil
		if decoded ~= nil and decoded.id == id and decoded.phase == phase then
			return decoded
		end
		local envelope = read(id)
		return if envelope ~= nil and envelope.phase == phase then envelope else nil
	end

	local function advance(id: string, phase: string, action: string, clock: (() -> number)?): Envelope?
		return write(id, phase, function(current: Envelope?): Envelope?
			if current == nil then
				return nil
			end
			return core.advance(current, action, if clock ~= nil then clock() else nil)
		end)
	end

	return {
		profileFor = profileFor,
		pointersOf = pointersOf,
		commit = commit,
		withPointer = withPointer,
		clearPointer = clearPointer,
		read = read,
		write = write,
		advance = advance,
	}
end

return table.freeze({ characterOf = characterOf, create = create })
