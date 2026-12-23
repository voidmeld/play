--!strict
--!native

local Conversation = require("./conversation")

type Conversation = Conversation.Conversation

export type Token = { read actor: unknown }

export type Refusal = "out_of_range" | "no_active_dialogue" | "invalid_choice_index" | "npc_mismatch"

export type Choice<O> = {
	read conversation: Conversation,
	read index: number,
	read offer: O?,
	read token: Token,
}

export type Selection<O> = { read ok: true, read choice: Choice<O> } | { read ok: false, read reason: Refusal }

export type Config<A, S, O> = {
	admit: (raw: unknown) -> Conversation?,
	reach: (actor: A, speaker: S) -> boolean,
	prepare: ((actor: A, conversation: Conversation) -> (Conversation, { [number]: O }?))?,
	changed: ((actor: A, conversation: Conversation?) -> ())?,
}

export type Sessions<A, S, O> = {
	read open: (actor: A, raw: unknown, speaker: S?) -> Conversation?,
	read refresh: (actor: A, raw: unknown) -> (boolean, Refusal?),
	read close: (actor: A) -> (),
	read current: (actor: A) -> Conversation?,
	read speaker: (actor: A) -> S?,
	read token: (actor: A) -> Token?,
	read offer: (actor: A, index: number) -> O?,
	read reachable: (actor: A) -> boolean,
	read matches: (actor: A, npcId: string) -> (boolean, Refusal?),
	read select: (actor: A, index: unknown) -> Selection<O>,
	read sweep: () -> { A },
	read active: () -> { [A]: Conversation },
}

type Entry<S, O> = {
	conversation: Conversation,
	speaker: S?,
	offers: { [number]: O },
	token: Token,
}

local Session = {}

function Session.new<A, S, O>(config: Config<A, S, O>): Sessions<A, S, O>
	local admit, reach, prepare, changed = config.admit, config.reach, config.prepare, config.changed
	local entries: { [A]: Entry<S, O> } = {}

	local function notify(actor: A, conversation: Conversation?)
		if changed ~= nil then
			changed(actor, conversation)
		end
	end

	local function publish(actor: A, entry: Entry<S, O>, clean: Conversation)
		local offers: { [number]: O }? = nil
		local published = clean
		if prepare ~= nil then
			published, offers = prepare(actor, clean)
		end
		entry.conversation = published
		entry.offers = offers or {}
		notify(actor, published)
	end

	local function close(actor: A)
		if entries[actor] ~= nil then
			entries[actor] = nil
			notify(actor, nil)
		end
	end

	local function reachable(actor: A): boolean
		local entry = entries[actor]
		if entry == nil or entry.speaker == nil then
			return true
		end
		return reach(actor, entry.speaker)
	end

	local function open(actor: A, raw: unknown, speaker: S?): Conversation?
		local clean = admit(raw)
		if clean == nil then
			return nil
		end
		local token: Token = table.freeze({ actor = actor })
		local entry: Entry<S, O> = { conversation = clean, speaker = speaker, offers = {}, token = token }
		entries[actor] = entry
		publish(actor, entry, clean)
		return if entries[actor] == entry then entry.conversation else nil
	end

	local function refresh(actor: A, raw: unknown): (boolean, Refusal?)
		local entry = entries[actor]
		local clean = admit(raw)
		if entry == nil or clean == nil or entry.conversation.npcId ~= clean.npcId then
			return false, nil
		end
		if not reachable(actor) then
			close(actor)
			return false, "out_of_range"
		end
		publish(actor, entry, clean)
		return true, nil
	end

	local function current(actor: A): Conversation?
		local entry = entries[actor]
		return if entry ~= nil then entry.conversation else nil
	end

	local function speaker(actor: A): S?
		local entry = entries[actor]
		return if entry ~= nil then entry.speaker else nil
	end

	local function token(actor: A): Token?
		local entry = entries[actor]
		return if entry ~= nil then entry.token else nil
	end

	local function offer(actor: A, index: number): O?
		local entry = entries[actor]
		return if entry ~= nil then entry.offers[index] else nil
	end

	local function matches(actor: A, npcId: string): (boolean, Refusal?)
		local entry = entries[actor]
		if entry == nil then
			return false, "no_active_dialogue"
		end
		if entry.conversation.npcId ~= npcId then
			return false, "npc_mismatch"
		end
		return true, nil
	end

	local function select(actor: A, index: unknown): Selection<O>
		if not reachable(actor) then
			close(actor)
			return { ok = false, reason = "out_of_range" }
		end
		local entry = entries[actor]
		if entry == nil then
			return { ok = false, reason = "no_active_dialogue" }
		end
		local conversation = entry.conversation
		if type(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > #conversation.choices then
			return { ok = false, reason = "invalid_choice_index" }
		end
		return {
			ok = true,
			choice = table.freeze({
				conversation = conversation,
				index = index,
				offer = entry.offers[index],
				token = entry.token,
			}),
		}
	end

	local function sweep(): { A }
		local closed: { A } = {}
		for actor, entry in entries do
			if entry.speaker ~= nil and not reach(actor, entry.speaker) then
				table.insert(closed, actor)
			end
		end
		for _, actor in closed do
			close(actor)
		end
		return closed
	end

	local function active(): { [A]: Conversation }
		local snapshot: { [A]: Conversation } = {}
		for actor, entry in entries do
			snapshot[actor] = entry.conversation
		end
		return snapshot
	end

	return table.freeze({
		open = open,
		refresh = refresh,
		close = close,
		current = current,
		speaker = speaker,
		token = token,
		offer = offer,
		reachable = reachable,
		matches = matches,
		select = select,
		sweep = sweep,
		active = active,
	})
end

return table.freeze(Session)
