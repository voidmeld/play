--!strict
--!native

export type Status = "pending" | "accepted" | "declined" | "cancelled"
export type Terms<M, L> = { mode: M, language: L, sourceMatchId: string? }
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
export type Mailbox<M, L> = {
	schemaVersion: number,
	allowed: boolean,
	blocked: { [string]: boolean },
	entries: { [string]: Entry<M, L> },
}

local Mail = {}

function Mail.sameTerms<M, L>(a: Terms<M, L>, b: Terms<M, L>): boolean
	return a.mode == b.mode and a.language == b.language and a.sourceMatchId == b.sourceMatchId
end

function Mail.same<M, L>(a: Entry<M, L>, b: Entry<M, L>): boolean
	return a.id == b.id
		and a.from == b.from
		and a.to == b.to
		and a.matchId == b.matchId
		and a.seed == b.seed
		and a.createdAt == b.createdAt
		and a.expiresAt == b.expiresAt
		and Mail.sameTerms(a, b)
end

local function retained<M, L>(item: Entry<M, L>, at: number, retention: number): boolean
	return at < item.expiresAt + retention or (item.status == "accepted" and not item.ready)
end

function Mail.rematch<M, L>(
	box: Mailbox<M, L>,
	actor: number,
	terms: Terms<M, L>,
	at: number,
	retention: number
): Entry<M, L>?
	if not terms.sourceMatchId then
		return nil
	end
	for _, item in box.entries do
		if
			item.from == actor
			and Mail.sameTerms(item, terms)
			and (
				(item.status == "pending" and at < item.expiresAt)
				or (item.status == "accepted" and retained(item, at, retention))
			)
		then
			return item
		end
	end
	return nil
end

function Mail.deposit<M, L>(
	box: Mailbox<M, L>,
	entry: Entry<M, L>,
	at: number,
	retention: number,
	capacity: number
): (string?, string)
	local id, from = entry.id, entry.from
	local prior = box.entries[id]
	local available = box.allowed and not box.blocked[tostring(from)]
	if prior then
		if prior.from ~= from or not Mail.sameTerms(prior, entry) then
			return "REQUEST_REUSED", id
		elseif prior.status ~= "accepted" and at >= prior.expiresAt then
			return "EXPIRED", id
		elseif entry.status == "accepted" and prior.status == "pending" then
			if not available then
				return "UNAVAILABLE", id
			end
			prior.status = "accepted"
		end
		return nil, id
	end
	local existing = Mail.rematch(box, from, entry, at, retention)
	if existing then
		return nil, existing.id
	elseif not available then
		return "UNAVAILABLE", id
	end
	local size = 0
	for key, item in box.entries do
		if not retained(item, at, retention) then
			box.entries[key] = nil
		elseif item.from == from and item.status == "pending" and at < item.expiresAt then
			return "ALREADY_PENDING", id
		else
			size += 1
		end
	end
	if size >= capacity then
		return "FULL", id
	end
	box.entries[id] = entry
	return nil, id
end

return table.freeze(Mail)
