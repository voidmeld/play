--!strict
--!native

export type Status = "pending" | "accepted" | "declined" | "cancelled"
export type Cursor = { id: string, createdAt: number }
export type Terms<M, L> = { mode: M, language: L, sourceMatchId: string? }
export type Invitation<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	from: number,
	to: number,
	senderName: string,
	matchId: string,
	expiresAt: number,
	status: Status,
}
export type Entry<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	from: number,
	to: number,
	senderName: string,
	matchId: string,
	expiresAt: number,
	status: Status,
	seed: number,
	ready: boolean,
}
export type Reference<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	userId: number,
	invitation: Invitation<M, L>?,
}
export type Mailbox<M, L> = {
	schemaVersion: number,
	allowed: boolean,
	blocked: { [string]: boolean },
	entries: { [string]: Entry<M, L> },
}
export type Outbox<M, L> = { schemaVersion: number, entries: { [string]: Reference<M, L> } }
export type Store<T> = {
	read: (number) -> (T?, string),
	change: (number, (T) -> string?) -> (T?, string),
}
export type Source<M, L> = { opponent: number, mode: M, language: L }
export type Reply<M, L, G> = {
	ok: boolean,
	code: string,
	view: G?,
	allowed: boolean?,
	invitation: Invitation<M, L>?,
	invitations: { Invitation<M, L> }?,
	outgoing: { Reference<M, L> }?,
	nextSentCursor: Cursor?,
}
export type Config<M, L, G> = {
	mail: Store<Mailbox<M, L>>,
	sent: Store<Outbox<M, L>>,
	lifetime: number,
	retention: number,
	capacity: number,
	blockLimit: number,
	pageSize: number,
	now: () -> number,
	identity: () -> (string, number),
	source: (number, string) -> (Source<M, L>?, string),
	create: (Entry<M, L>) -> ("saved" | "pending" | "closed", string),
	open: (number, string) -> (G?, string),
}
export type API<M, L, G> = {
	read send: (number, number, string, string, M, L, boolean) -> Reply<M, L, G>,
	read rematch: (number, string, string, string) -> Reply<M, L, G>,
	read list: (number) -> Reply<M, L, G>,
	read sent: (number, Cursor?) -> Reply<M, L, G>,
	read respond: (number, string, boolean) -> Reply<M, L, G>,
	read cancel: (number, number, string) -> Reply<M, L, G>,
	read allow: (number, boolean) -> Reply<M, L, G>,
	read block: (number, number) -> Reply<M, L, G>,
	read contact: (number, number) -> (boolean, string),
}
local Invitations = {}

local function limit(n: number, min: number)
	assert(n >= min and n % 1 == 0 and n < math.huge, "invalid invitation limit")
end

local function before(a: Cursor, b: Cursor): boolean
	return a.createdAt > b.createdAt or (a.createdAt == b.createdAt and a.id < b.id)
end

function Invitations.sameTerms<M, L>(a: Terms<M, L>, b: Terms<M, L>): boolean
	return a.mode == b.mode and a.language == b.language and a.sourceMatchId == b.sourceMatchId
end

function Invitations.public<M, L>(entry: Entry<M, L>): Invitation<M, L>
	return {
		id = entry.id,
		createdAt = entry.createdAt,
		expiresAt = entry.expiresAt,
		from = entry.from,
		to = entry.to,
		senderName = entry.senderName,
		status = entry.status,
		matchId = entry.matchId,
		mode = entry.mode,
		language = entry.language,
		sourceMatchId = entry.sourceMatchId,
	}
end

function Invitations.new<M, L, G>(config: Config<M, L, G>): API<M, L, G>
	limit(config.capacity, 1)
	limit(config.pageSize, 1)
	limit(config.lifetime, 1)
	limit(config.retention, 0)
	limit(config.blockLimit, 1)
	local mail, sent, now = config.mail, config.sent, config.now
	local function fail(code: string): Reply<M, L, G>
		return { ok = false, code = code }
	end
	local function contact(a: number, b: number): (boolean, string)
		if a == b then
			return false, "SELF"
		end
		local first, code = mail.read(a)
		if not first then
			return false, code
		end
		if first.blocked[tostring(b)] then
			return false, "UNAVAILABLE"
		end
		local second, reason = mail.read(b)
		if not second then
			return false, reason
		end
		if second.blocked[tostring(a)] then
			return false, "UNAVAILABLE"
		end
		return true, "READY"
	end
	local function same(a: Entry<M, L>, b: Entry<M, L>): boolean
		return a.id == b.id
			and a.from == b.from
			and a.to == b.to
			and a.matchId == b.matchId
			and a.seed == b.seed
			and a.createdAt == b.createdAt
			and a.expiresAt == b.expiresAt
			and Invitations.sameTerms(a, b)
	end
	local function settle(item: Entry<M, L>, ready: boolean): (boolean, string)
		local box, code = mail.change(item.to, function(data: Mailbox<M, L>): string?
			local current = data.entries[item.id]
			if not current or not same(current, item) or current.status ~= "accepted" then
				return "CONFLICT"
			end
			if ready then
				current.ready = true
			elseif not current.ready then
				current.status = "declined"
			else
				return "CONFLICT"
			end
			return nil
		end)
		if not box then
			return false, code
		end
		local saved = box.entries[item.id]
		if
			not saved
			or not same(saved, item)
			or saved.ready ~= ready
			or saved.status ~= (if ready then "accepted" else "declined")
		then
			return false, "PERSISTENCE"
		end
		return true, "SAVED"
	end
	local function recover(item: Entry<M, L>, actor: number): Reply<M, L, G>
		assert(item.status == "accepted" and (actor == item.from or actor == item.to))
		if not item.ready then
			local state, code = config.create(item)
			if state == "closed" then
				local saved, reason = settle(item, false)
				return fail(if saved then code else reason)
			elseif state == "pending" then
				return { ok = false, code = code, invitation = Invitations.public(item) }
			end
		end
		local view, code = config.open(actor, item.matchId)
		if view ~= nil and not item.ready then
			local saved, reason = settle(item, true)
			if not saved then
				return fail(reason)
			end
		end
		return { ok = view ~= nil, code = code, view = view, invitation = Invitations.public(item) }
	end
	local function retained(item: Entry<M, L>, at: number): boolean
		return at < item.expiresAt + config.retention or (item.status == "accepted" and not item.ready)
	end
	local function rematch(box: Mailbox<M, L>, actor: number, terms: Terms<M, L>, at: number): Entry<M, L>?
		if not terms.sourceMatchId then
			return nil
		end
		for _, item in box.entries do
			if
				item.from == actor
				and Invitations.sameTerms(item, terms)
				and (
					(item.status == "pending" and at < item.expiresAt)
					or (item.status == "accepted" and retained(item, at))
				)
			then
				return item
			end
		end
		return nil
	end
	local function record(from: number, to: number, id: string, terms: Terms<M, L>): string?
		local at = now()
		local box, code = sent.change(from, function(data: Outbox<M, L>): string?
			local previous = data.entries[id]
			if previous then
				if previous.userId ~= to or not Invitations.sameTerms(previous, terms) then
					return "REQUEST_REUSED"
				end
				return nil
			end
			local size = 0
			for key, row in data.entries do
				if at >= row.createdAt + config.lifetime + config.retention then
					data.entries[key] = nil
				else
					size += 1
				end
			end
			if size >= config.capacity then
				return "OUTBOX_FULL"
			end
			data.entries[id] = {
				id = id,
				userId = to,
				createdAt = at,
				mode = terms.mode,
				language = terms.language,
				sourceMatchId = terms.sourceMatchId,
			}
			return nil
		end)
		if not box then
			return code
		end
		local row = box.entries[id]
		if not row or row.userId ~= to or not Invitations.sameTerms(row, terms) then
			return "PERSISTENCE"
		end
		return nil
	end
	local function deliver(
		from: number,
		to: number,
		id: string,
		name: string,
		terms: Terms<M, L>,
		immediate: boolean
	): Reply<M, L, G>
		local allowed, reason = contact(from, to)
		if not allowed then
			return fail(reason)
		end
		local problem = record(from, to, id, terms)
		if problem then
			return fail(problem)
		end
		local matchId, seed = config.identity()
		local at = now()
		local resolved = id
		local box, code = mail.change(to, function(data: Mailbox<M, L>): string?
			resolved = id
			local prior = data.entries[id]
			local available = data.allowed and not data.blocked[tostring(from)]
			if prior then
				if prior.from ~= from or not Invitations.sameTerms(prior, terms) then
					return "REQUEST_REUSED"
				end
				if prior.status ~= "accepted" and at >= prior.expiresAt then
					return "EXPIRED"
				end
				if immediate and prior.status == "pending" then
					if not available then
						return "UNAVAILABLE"
					end
					prior.status = "accepted"
				end
				return nil
			end
			local existing = rematch(data, from, terms, at)
			if existing then
				resolved = existing.id
				return nil
			end
			if not available then
				return "UNAVAILABLE"
			end
			local size = 0
			for key, item in data.entries do
				if not retained(item, at) then
					data.entries[key] = nil
				elseif item.from == from and item.status == "pending" and at < item.expiresAt then
					return "ALREADY_PENDING"
				else
					size += 1
				end
			end
			if size >= config.capacity then
				return "FULL"
			end
			data.entries[id] = {
				id = id,
				from = from,
				to = to,
				senderName = name,
				mode = terms.mode,
				language = terms.language,
				sourceMatchId = terms.sourceMatchId,
				createdAt = at,
				expiresAt = at + config.lifetime,
				matchId = matchId,
				seed = seed,
				ready = false,
				status = if immediate then "accepted" else "pending",
			}
			return nil
		end)
		if not box then
			return fail(code)
		end
		local item = box.entries[resolved]
		if not item or item.from ~= from or item.to ~= to or not Invitations.sameTerms(item, terms) then
			return fail("PERSISTENCE")
		end
		if item.status == "accepted" and (immediate or terms.sourceMatchId ~= nil) then
			return recover(item, from)
		end
		if immediate then
			return fail("CLOSED")
		end
		return { ok = true, code = "SENT", invitation = Invitations.public(item) }
	end
	local function send(
		from: number,
		to: number,
		id: string,
		name: string,
		mode: M,
		language: L,
		immediate: boolean
	): Reply<M, L, G>
		return deliver(from, to, id, name, { mode = mode, language = language }, immediate)
	end
	local function again(actor: number, sourceId: string, id: string, name: string): Reply<M, L, G>
		local source, code = config.source(actor, sourceId)
		if not source then
			return fail(code)
		end
		return deliver(
			actor,
			source.opponent,
			id,
			name,
			{ mode = source.mode, language = source.language, sourceMatchId = sourceId },
			false
		)
	end
	local function respond(actor: number, id: string, accept: boolean): Reply<M, L, G>
		local observed: Entry<M, L>? = nil
		if accept then
			local box, code = mail.read(actor)
			if not box then
				return fail(code)
			end
			local item = box.entries[id]
			if not item then
				return fail("MISSING")
			end
			observed = item
			if item.status == "pending" then
				local ok, reason = contact(actor, item.from)
				if not ok then
					return fail(reason)
				end
			end
		end
		local at = now()
		local box, code = mail.change(actor, function(data: Mailbox<M, L>): string?
			local item = data.entries[id]
			if not item then
				return "MISSING"
			end
			if observed and not same(observed, item) then
				return "CONFLICT"
			end
			if item.status == "accepted" and accept then
				return nil
			end
			if item.status ~= "pending" then
				return "CLOSED"
			end
			if at >= item.expiresAt then
				return "EXPIRED"
			end
			if accept and data.blocked[tostring(item.from)] then
				return "UNAVAILABLE"
			end
			item.status = if accept then "accepted" else "declined"
			return nil
		end)
		if not box then
			return fail(code)
		end
		local item = box.entries[id]
		if
			not item
			or (observed and not same(observed, item))
			or item.status ~= (if accept then "accepted" else "declined")
		then
			return fail("PERSISTENCE")
		end
		if accept then
			return recover(item, actor)
		end
		return { ok = true, code = "DECLINED", invitation = Invitations.public(item) }
	end
	local function cancel(actor: number, to: number, id: string): Reply<M, L, G>
		local box, code = mail.change(to, function(data: Mailbox<M, L>): string?
			local item = data.entries[id]
			if not item or item.from ~= actor then
				return "FORBIDDEN"
			end
			if item.status ~= "pending" and item.status ~= "cancelled" then
				return "CLOSED"
			end
			item.status = "cancelled"
			return nil
		end)
		if not box then
			return fail(code)
		end
		local item = box.entries[id]
		if not item or item.from ~= actor or item.status ~= "cancelled" then
			return fail("PERSISTENCE")
		end
		return { ok = true, code = "CANCELLED", invitation = Invitations.public(item) }
	end
	local function list(actor: number): Reply<M, L, G>
		local box, code = mail.read(actor)
		if not box then
			return fail(code)
		end
		local items: { Invitation<M, L> } = {}
		local at = now()
		for _, item in box.entries do
			if
				(item.status == "pending" and at < item.expiresAt)
				or (item.status == "accepted" and not item.ready and not recover(item, actor).ok)
			then
				table.insert(items, Invitations.public(item))
			end
		end
		table.sort(items, before)
		return { ok = true, code = "READY", allowed = box.allowed, invitations = items }
	end
	local function history(actor: number, cursor: Cursor?): Reply<M, L, G>
		local out, code = sent.read(actor)
		if not out then
			return fail(code)
		end
		local at = now()
		local rows: { Reference<M, L> } = {}
		for _, row in out.entries do
			if at < row.createdAt + config.lifetime + config.retention and (not cursor or before(cursor, row)) then
				table.insert(rows, row)
			end
		end
		table.sort(rows, before)
		local boxes: { [number]: Mailbox<M, L> } = {}
		local seen: { [string]: boolean } = {}
		local items: { Reference<M, L> } = {}
		for index = 1, math.min(#rows, config.pageSize) do
			local ref = table.clone(rows[index])
			ref.invitation = nil
			local box = boxes[ref.userId]
			if not box then
				local loaded, reason = mail.read(ref.userId)
				if not loaded then
					return fail(reason)
				end
				boxes[ref.userId] = loaded
				box = loaded
			end
			local item: Entry<M, L>? = box.entries[ref.id]
			if item and (item.from ~= actor or item.to ~= ref.userId or not Invitations.sameTerms(item, ref)) then
				item = nil
			end
			if not item then
				item = rematch(box, actor, ref, at)
			end
			if item then
				if item.status == "accepted" and not item.ready then
					recover(item, actor)
				end
				ref.invitation = Invitations.public(item)
			end
			local key = tostring(ref.userId) .. ":" .. (if item then item.id else ref.id)
			if not seen[key] then
				seen[key] = true
				table.insert(items, ref)
			end
		end
		local last = rows[config.pageSize]
		return {
			ok = true,
			code = "READY",
			outgoing = items,
			nextSentCursor = if #rows > config.pageSize then { createdAt = last.createdAt, id = last.id } else nil,
		}
	end
	local function block(actor: number, peer: number): Reply<M, L, G>
		if actor == peer then
			return fail("SELF")
		end
		local key = tostring(peer)
		local box, code = mail.change(actor, function(data: Mailbox<M, L>): string?
			if not data.blocked[key] then
				local count = 0
				for _ in data.blocked do
					count += 1
				end
				if count >= config.blockLimit then
					return "FULL"
				end
				data.blocked[key] = true
			end
			for _, item in data.entries do
				if item.from == peer and item.status == "pending" then
					item.status = "declined"
				end
			end
			return nil
		end)
		if not box then
			return fail(code)
		end
		if not box.blocked[key] then
			return fail("PERSISTENCE")
		end
		return { ok = true, code = "BLOCKED" }
	end
	local function allow(actor: number, value: boolean): Reply<M, L, G>
		local box, code = mail.change(actor, function(data: Mailbox<M, L>): string?
			data.allowed = value
			return nil
		end)
		if not box then
			return fail(code)
		end
		if box.allowed ~= value then
			return fail("PERSISTENCE")
		end
		return { ok = true, code = "SAVED", allowed = value }
	end
	return table.freeze({
		send = send,
		rematch = again,
		respond = respond,
		cancel = cancel,
		list = list,
		sent = history,
		allow = allow,
		block = block,
		contact = contact,
	})
end

return table.freeze(Invitations)
