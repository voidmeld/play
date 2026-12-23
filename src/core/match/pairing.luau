--!strict
--!native

local Search = require("./search")

export type Ticket<E> = {
	schemaVersion: number,
	search: E,
	state: "open" | "reserved" | "matched" | "cancelled" | "expired",
	pairId: string?,
}
export type Pair<E> = {
	schemaVersion: number,
	id: string,
	createdAt: number,
	searches: { E },
	seed: number,
	phase: "preparing" | "aborted" | "committed" | "complete",
}
export type Reply<E> = { ok: boolean, code: string, blockedBy: string?, matchId: string?, ticket: Ticket<E>? }
export type Store<T> = {
	get: (id: string) -> (boolean, T?),
	update: (id: string, transform: (T?) -> T?) -> (boolean, T?),
}
export type Effect = { ok: boolean, code: string, blockedBy: string? }
export type Guard<E> = {
	reserve: (Pair<E>) -> Effect,
	release: (Pair<E>) -> Effect,
	complete: (Pair<E>) -> Effect,
	denied: (code: string) -> boolean,
}
export type Config<E> = {
	tickets: Store<Ticket<E>>,
	pairs: Store<Pair<E>>,
	now: () -> number,
	project: (E) -> Search.Ticket,
	equal: (E, E) -> boolean,
	compatible: (E, E, number) -> boolean,
	eligible: (E, E) -> boolean,
	guard: Guard<E>?,
	create: (Pair<E>) -> Effect,
}
export type API<E> = {
	read enqueue: (E) -> Reply<E>,
	read get: (number, string) -> Reply<E>,
	read cancel: (number, string) -> Reply<E>,
	read claim: (string, { string }, number) -> Reply<E>,
	read repair: (string) -> Reply<E>,
}

local Pairing = {}

function Pairing.new<E>(config: Config<E>): API<E>
	local tickets, pairs, project, now = config.tickets, config.pairs, config.project, config.now
	local guard = config.guard
	local function fail(code: string, blockedBy: string?): Reply<E>
		return { ok = false, code = code, blockedBy = blockedBy }
	end
	local function success(id: string): Reply<E>
		return { ok = true, code = "MATCHED", matchId = id }
	end
	local function active(entry: E): boolean
		local facts, at = project(entry), now()
		return at >= facts.createdAt and at < facts.expiresAt
	end
	local function status(row: Ticket<E>): Reply<E>
		return {
			ok = true,
			ticket = row,
			code = if row.state == "open" and not active(row.search) then "EXPIRED" else string.upper(row.state),
			blockedBy = if row.state == "reserved" then row.pairId else nil,
			matchId = if row.state == "matched" then row.pairId else nil,
		}
	end
	local function checked(row: Ticket<E>?, key: string): Ticket<E>
		assert(row and project(row.search).id == key, "ticket identity changed")
		return row
	end
	local function get(actor: number, key: string): Reply<E>
		local ok, row = tickets.get(key)
		if not ok then
			return fail("PERSISTENCE")
		end
		if not row then
			return fail("MISSING")
		end
		local data = checked(row, key)
		if project(data.search).userId ~= actor then
			return fail("FORBIDDEN")
		end
		return status(data)
	end
	local function enqueue(entry: E): Reply<E>
		local facts = project(entry)
		local ok, row = tickets.update(facts.id, function(old: Ticket<E>?): Ticket<E>?
			if old then
				return checked(old, facts.id)
			end
			if now() < facts.createdAt then
				return nil
			end
			return { schemaVersion = 1, search = entry, state = if active(entry) then "open" else "expired" }
		end)
		if not ok then
			return fail("PERSISTENCE")
		end
		if not row then
			return fail("EXPIRED")
		end
		local data = checked(row, facts.id)
		return if config.equal(entry, data.search) then status(data) else fail("CONFLICT")
	end
	local function cancel(actor: number, key: string): Reply<E>
		local prior = get(actor, key)
		if not prior.ok then
			return prior
		end
		local ok, row = tickets.update(key, function(old: Ticket<E>?): Ticket<E>
			local data = checked(old, key)
			assert(project(data.search).userId == actor)
			if data.state ~= "open" then
				return data
			end
			local nextRow = table.clone(data)
			nextRow.state = if active(data.search) then "cancelled" else "expired"
			return nextRow
		end)
		if not ok or not row then
			return fail("PERSISTENCE")
		end
		local data = checked(row, key)
		assert(project(data.search).userId == actor)
		return status(data)
	end
	local function same(pair: Pair<E>, prior: Pair<E>): boolean
		return pair.id == prior.id
			and pair.seed == prior.seed
			and pair.createdAt == prior.createdAt
			and config.equal(pair.searches[1], prior.searches[1])
			and config.equal(pair.searches[2], prior.searches[2])
	end
	local function advance(pair: Pair<E>, allow: boolean): Pair<E>?
		local ok, row = pairs.update(pair.id, function(old: Pair<E>?): Pair<E>
			assert(old and same(old, pair))
			if old.phase == "complete" or old.phase == "aborted" then
				return old
			end
			local nextRow = table.clone(old)
			if pair.phase == "preparing" then
				if old.phase == "committed" then
					return old
				end
				nextRow.phase = if allow and config.compatible(old.searches[1], old.searches[2], now())
					then "committed"
					else "aborted"
			else
				assert(pair.phase == "committed" and old.phase == "committed")
				nextRow.phase = "complete"
			end
			return nextRow
		end)
		if not ok or not row then
			return nil
		end
		assert(same(row, pair))
		return row
	end
	local function move(entry: E, id: string, action: "reserve" | "release" | "finish"): Ticket<E>?
		local key = project(entry).id
		local ok, row = tickets.update(key, function(old: Ticket<E>?): Ticket<E>
			local current = checked(old, key)
			assert(config.equal(current.search, entry))
			local nextRow = table.clone(current)
			if action == "reserve" then
				if current.state ~= "open" or not active(entry) then
					return current
				end
				nextRow.state, nextRow.pairId = "reserved", id
			elseif action == "release" then
				if current.pairId ~= id then
					return current
				end
				assert(current.state == "reserved")
				nextRow.state = if active(entry) then "open" else "expired"
				nextRow.pairId = nil
			else
				assert(current.pairId == id and (current.state == "reserved" or current.state == "matched"))
				nextRow.state = "matched"
			end
			return nextRow
		end)
		if not ok or not row then
			return nil
		end
		assert(config.equal(checked(row, key).search, entry))
		return row
	end
	local function prepare(pair: Pair<E>): (Pair<E>?, Reply<E>?)
		local a, b = pair.searches[1], pair.searches[2]
		local ready = config.compatible(a, b, now()) and config.eligible(a, b)
		if ready then
			for _, entry in pair.searches do
				local row = move(entry, pair.id, "reserve")
				if not row then
					return nil, fail("PERSISTENCE")
				end
				if row.pairId ~= pair.id then
					ready = false
					break
				end
			end
		end
		if ready and guard then
			local result = guard.reserve(pair)
			if not result.ok then
				if not guard.denied(result.code) then
					return nil, fail(result.code, result.blockedBy)
				end
				ready = false
			end
		end
		return advance(pair, ready and config.eligible(a, b)), nil
	end
	local function resume(pair: Pair<E>): Reply<E>
		local id = pair.id
		if pair.phase == "preparing" then
			local latest, problem = prepare(pair)
			if not latest then
				return problem or fail("PERSISTENCE")
			end
			pair = latest
		end
		if pair.phase == "complete" then
			return success(id)
		end
		if pair.phase == "aborted" then
			if guard then
				local released = guard.release(pair)
				if not released.ok then
					return fail(released.code, released.blockedBy)
				end
			end
			for _, entry in pair.searches do
				local ticket = move(entry, id, "release")
				if not ticket or ticket.pairId == id then
					return fail("PERSISTENCE")
				end
			end
			return fail("ABORTED")
		end
		assert(pair.phase == "committed")
		local created = config.create(pair)
		if not created.ok then
			return fail(created.code, created.blockedBy)
		end
		if guard then
			local done = guard.complete(pair)
			if not done.ok then
				return fail(done.code, done.blockedBy)
			end
		end
		for _, entry in pair.searches do
			local ticket = move(entry, id, "finish")
			if not ticket or ticket.state ~= "matched" or ticket.pairId ~= id then
				return fail("PERSISTENCE")
			end
		end
		local final = advance(pair, true)
		return if final and final.phase == "complete" then success(id) else fail("PERSISTENCE")
	end
	local function repair(id: string): Reply<E>
		local ok, row = pairs.get(id)
		if not ok then
			return fail("PERSISTENCE")
		end
		if not row then
			return fail("MISSING")
		end
		assert(row.id == id)
		return resume(row)
	end
	local function claim(id: string, ids: { string }, seed: number): Reply<E>
		if #ids ~= 2 or ids[1] == ids[2] then
			return fail("PAYLOAD")
		end
		local loaded, prior = pairs.get(id)
		if not loaded then
			return fail("PERSISTENCE")
		end
		if prior then
			assert(prior.id == id)
			if
				prior.seed ~= seed
				or not table.find(ids, project(prior.searches[1]).id)
				or not table.find(ids, project(prior.searches[2]).id)
			then
				return fail("CONFLICT")
			end
			return resume(prior)
		end
		local entries: { E } = {}
		for _, key in ids do
			local ok, ticket = tickets.get(key)
			if not ok then
				return fail("PERSISTENCE")
			end
			if not ticket then
				return fail("MISSING")
			end
			table.insert(entries, checked(ticket, key).search)
		end
		local a, b = entries[1], entries[2]
		local first, second = project(a).userId, project(b).userId
		if first == second or not config.compatible(a, b, now()) or not config.eligible(a, b) then
			return fail("INELIGIBLE")
		end
		if first > second then
			entries[1], entries[2] = b, a
		end
		local ok, row = pairs.update(id, function(old: Pair<E>?): Pair<E>
			if old then
				return old
			end
			return {
				schemaVersion = 1,
				id = id,
				seed = seed,
				createdAt = now(),
				searches = entries,
				phase = "preparing",
			}
		end)
		if not ok or not row then
			return fail("PERSISTENCE")
		end
		assert(row.id == id)
		if
			row.seed ~= seed
			or not config.equal(entries[1], row.searches[1])
			or not config.equal(entries[2], row.searches[2])
		then
			return fail("CONFLICT")
		end
		return resume(row)
	end
	return table.freeze({ enqueue = enqueue, get = get, cancel = cancel, claim = claim, repair = repair })
end
return table.freeze(Pairing)
