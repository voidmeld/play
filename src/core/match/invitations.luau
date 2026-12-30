--!strict
--!native

local Mail = require("./internal/invitation-mail")
local Read = require("../internal/read")

export type Status = Mail.Status
export type Cursor = { id: string, createdAt: number }
export type Terms<M, L> = Mail.Terms<M, L>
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
export type Entry<M, L> = Mail.Entry<M, L>
export type Reference<M, L> = {
	mode: M,
	language: L,
	sourceMatchId: string?,
	id: string,
	createdAt: number,
	userId: number,
	invitation: Invitation<M, L>?,
}
export type Mailbox<M, L> = Mail.Mailbox<M, L>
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
	return Mail.sameTerms(a, b)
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
	local function settled(code: string, item: Entry<M, L>): Reply<M, L, G>
		return { ok = true, code = code, invitation = Invitations.public(item) }
	end
	local function contact(a: number, b: number): (boolean, string)
		if a == b then
			return false, "SELF"
		end
		for index, owner in { a, b } do
			local box, code = mail.read(owner)
			if not box then
				return false, code
			elseif box.blocked[tostring(if index == 1 then b else a)] then
				return false, "UNAVAILABLE"
			end
		end
		return true, "READY"
	end
	local same = Mail.same
	local function revise(
		owner: number,
		id: string,
		missing: string,
		change: (Entry<M, L>, Mailbox<M, L>) -> string?
	): (Entry<M, L>?, string)
		local box, code = mail.change(owner, function(data: Mailbox<M, L>): string?
			local item = data.entries[id]
			return if item then change(item, data) else missing
		end)
		if not box then
			return nil, code
		end
		return box.entries[id], "PERSISTENCE"
	end
	local function settle(item: Entry<M, L>, ready: boolean): (boolean, string)
		local status: Status = if ready then "accepted" else "declined"
		local saved, reason = revise(item.to, item.id, "CONFLICT", function(current: Entry<M, L>): string?
			if not same(current, item) or current.status ~= "accepted" or (current.ready and not ready) then
				return "CONFLICT"
			end
			current.ready, current.status = ready, status
			return nil
		end)
		if not saved or not same(saved, item) or saved.ready ~= ready or saved.status ~= status then
			return false, reason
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
		local problem = if allowed then record(from, to, id, terms) else reason
		if problem then
			return fail(problem)
		end
		local matchId, seed = config.identity()
		local at = now()
		local resolved = id
		local box, code = mail.change(to, function(data: Mailbox<M, L>): string?
			local refusal: string?
			refusal, resolved = Mail.deposit(data, {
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
			}, at, config.retention, config.capacity)
			return refusal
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
		return settled("SENT", item)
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
		local status: Status = if accept then "accepted" else "declined"
		local item, reason = revise(actor, id, "MISSING", function(current, data): string?
			if observed and not same(observed, current) then
				return "CONFLICT"
			elseif current.status == "accepted" and accept then
				return nil
			elseif current.status ~= "pending" then
				return "CLOSED"
			elseif at >= current.expiresAt then
				return "EXPIRED"
			elseif accept and data.blocked[tostring(current.from)] then
				return "UNAVAILABLE"
			end
			current.status = status
			return nil
		end)
		if not item or (observed and not same(observed, item)) or item.status ~= status then
			return fail(reason)
		end
		if accept then
			return recover(item, actor)
		end
		return settled("DECLINED", item)
	end
	local function cancel(actor: number, to: number, id: string): Reply<M, L, G>
		local item, reason = revise(to, id, "FORBIDDEN", function(current: Entry<M, L>): string?
			if current.from ~= actor then
				return "FORBIDDEN"
			elseif current.status ~= "pending" and current.status ~= "cancelled" then
				return "CLOSED"
			end
			current.status = "cancelled"
			return nil
		end)
		if not item or item.from ~= actor or item.status ~= "cancelled" then
			return fail(reason)
		end
		return settled("CANCELLED", item)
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
			local box: Mailbox<M, L>?, reason = boxes[ref.userId], ""
			if not box then
				box, reason = mail.read(ref.userId)
			end
			if not box then
				return fail(reason)
			end
			boxes[ref.userId] = box
			local item: Entry<M, L>? = box.entries[ref.id]
			if item and (item.from ~= actor or item.to ~= ref.userId or not Invitations.sameTerms(item, ref)) then
				item = nil
			end
			item = item or Mail.rematch(box, actor, ref, at, config.retention)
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
				if Read.count(data.blocked) >= config.blockLimit then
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
