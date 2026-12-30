--!strict
--!native

export type Config = { period: number, anchor: number, maximumPoints: number }
export type Ledger = {
	schemaVersion: number,
	points: number,
	achievedAt: number,
	receipts: { [string]: boolean },
	opponents: { [string]: string },
}
export type Contribution = {
	read matchId: string,
	read move: number,
	read userId: number,
	read opponentId: number,
	read points: number,
	read at: number,
	read ranked: boolean,
	read human: boolean,
	read eligible: boolean,
}
export type Entry = { userId: number, points: number, achievedAt: number, name: string, image: string }
export type Row = Entry & { rank: number }
export type Page = {
	rows: { Row },
	own: Row?,
	nextCursor: number?,
	startsAt: number,
	endsAt: number,
	friends: boolean,
	updating: boolean?,
}
export type Index = { entries: { Entry }, seen: { [number]: Entry }, safe: number, lastPacked: number? }
export type Store = {
	get: (string) -> (boolean, unknown),
	update: (string, (unknown) -> unknown?) -> (boolean, unknown),
}
export type Projection<S> = {
	ledger: Store,
	decode: (unknown) -> Ledger,
	key: (number, number, S) -> string,
	ordered: (number, S) -> Store,
}
export type Turn = {
	read revision: number,
	read player: number,
	read kind: string,
	read points: number,
	read at: number?,
}
export type Batch = {
	progress: Store,
	key: string,
	revision: number,
	maximumRevision: number,
	history: { read [number]: Turn },
	minimumPerPlayer: number,
	limit: number,
	scoringKind: string,
	emit: (number, number, number, number) -> boolean,
}

local Board = {}
local MAX = 9007199254740991

local function whole(n: number, low: number, high: number)
	assert(n >= low and n <= high and n % 1 == 0, "invalid leaderboard integer")
end

function Board.empty(): Ledger
	return { schemaVersion = 1, points = 0, achievedAt = 0, receipts = {}, opponents = {} }
end

function Board.index(): Index
	return { entries = {}, seen = {}, safe = 0 }
end

local function before(a: Entry, b: Entry): boolean
	if a.points ~= b.points then
		return a.points > b.points
	end
	if a.achievedAt ~= b.achievedAt then
		return a.achievedAt < b.achievedAt
	end
	return a.userId < b.userId
end

function Board.pinned(page: Page): Row?
	local own = page.own
	if own then
		for _, row in page.rows do
			if own.userId == row.userId then
				return nil
			end
		end
	end
	return own
end

function Board.rules(config: Config)
	local period, anchor, cap = config.period, config.anchor, config.maximumPoints
	whole(period, 1, MAX)
	whole(anchor, 0, MAX)
	whole(cap, 1, MAX)
	assert(cap * period + (period - 1) <= MAX, "packed score exceeds exact integer range")

	local function start(at: number): number
		whole(at, 0, MAX)
		return math.floor((at - anchor) / period) * period + anchor
	end
	local function packed(points: number, at: number): number
		whole(points, 0, cap)
		return points * period + (period - 1 - (at - start(at)))
	end
	local function points(value: number): number
		whole(value, 0, cap * period + (period - 1))
		return math.floor(value / period)
	end
	local function post(ledger: Ledger, move: Contribution): Ledger
		whole(move.points, 0, MAX)
		whole(move.move, 1, MAX)
		whole(move.at, 0, MAX)
		if
			not move.ranked
			or not move.human
			or not move.eligible
			or move.userId == move.opponentId
			or move.points == 0
		then
			return ledger
		end
		local token = move.matchId .. ":" .. tostring(move.move)
		local peer = tostring(move.opponentId)
		local first = ledger.opponents[peer]
		if ledger.receipts[token] or (first and first ~= move.matchId) then
			return ledger
		end
		local nextLedger = table.clone(ledger)
		nextLedger.receipts = table.clone(ledger.receipts)
		nextLedger.opponents = table.clone(ledger.opponents)
		nextLedger.receipts[token] = true
		nextLedger.opponents[peer] = move.matchId
		nextLedger.points = ledger.points + math.min(cap - ledger.points, move.points)
		if nextLedger.points > ledger.points then
			nextLedger.achievedAt = math.max(move.at, ledger.achievedAt)
		end
		return nextLedger
	end

	local function append(index: Index, at: number, user: number, value: number, name: string, image: string)
		whole(user, 1, MAX)
		local last = index.lastPacked
		assert(not index.seen[user] and (not last or value <= last), "inconsistent ranking stream")
		local score = points(value)
		local entry: Entry = {
			userId = user,
			points = score,
			achievedAt = start(at) + (period - 1 - value % period),
			name = name,
			image = image,
		}
		if last ~= value then
			index.safe = #index.entries
		end
		index.lastPacked = value
		index.seen[user] = entry
		table.insert(index.entries, entry)
	end

	local function page(
		entries: { Entry },
		actor: number,
		cursor: number,
		limit: number,
		at: number,
		friends: { [number]: boolean }?,
		updating: boolean?
	): Page
		whole(cursor, 0, MAX)
		whole(limit, 1, 100)
		local sorted: { Entry } = {}
		local prior: Entry? = nil
		local ordered = true
		for _, entry in entries do
			if entry.points > 0 and (not friends or actor == entry.userId or friends[entry.userId]) then
				ordered = ordered and (prior == nil or before(prior, entry))
				prior = entry
				table.insert(sorted, entry)
			end
		end
		if not ordered then
			table.sort(sorted, before)
		end
		local rows: { Row } = {}
		local own: Row? = nil
		for rank, entry in sorted do
			local visible = rank > cursor and rank - cursor <= limit
			if visible or actor == entry.userId then
				local row: Row = {
					userId = entry.userId,
					points = entry.points,
					achievedAt = entry.achievedAt,
					name = entry.name,
					image = entry.image,
					rank = rank,
				}
				if visible then
					table.insert(rows, row)
				end
				if actor == entry.userId then
					own = row
				end
			end
		end
		local first = start(at)
		local more = #rows > 0 and (updating or cursor + #rows < #sorted)
		return {
			rows = rows,
			own = own,
			startsAt = first,
			endsAt = first + period,
			friends = friends ~= nil,
			updating = updating,
			nextCursor = if more then cursor + #rows else nil,
		}
	end
	local function prefix(index: Index, complete: boolean): { Entry }
		local values: { Entry } = {}
		table.move(index.entries, 1, if complete then #index.entries else index.safe, 1, values)
		return values
	end

	local function writer<S>(host: Projection<S>)
		local function project(user: number, first: number, scope: S, value: Ledger): boolean
			if value.points == 0 then
				return true
			end
			assert(start(value.achievedAt) == first, "score belongs to another period")
			local score = packed(value.points, value.achievedAt)
			local ok, raw = host.ordered(first, scope).update(tostring(user), function(current: unknown): unknown?
				if current == nil then
					return score
				end
				assert(type(current) == "number")
				points(current)
				return math.max(score, current)
			end)
			if not ok or type(raw) ~= "number" or raw < score then
				return false
			end
			points(raw)
			return true
		end
		local function save(move: Contribution, scope: S): boolean
			local first = start(move.at)
			local expected: Ledger? = nil
			local ok, raw = host.ledger.update(host.key(move.userId, first, scope), function(current: unknown): unknown?
				local ledger = host.decode(current)
				assert(ledger.points == 0 or start(ledger.achievedAt) == first, "score belongs to another period")
				expected = post(ledger, move)
				return expected
			end)
			if not ok or raw == nil or not expected then
				return false
			end
			local saved = host.decode(raw)
			local token = move.matchId .. ":" .. tostring(move.move)
			local peer = tostring(move.opponentId)
			if
				saved.points ~= expected.points
				or saved.achievedAt ~= expected.achievedAt
				or saved.receipts[token] ~= expected.receipts[token]
				or saved.opponents[peer] ~= expected.opponents[peer]
			then
				return false
			end
			return project(move.userId, first, scope, saved)
		end
		local function repair(user: number, at: number, scope: S): boolean
			local first = start(at)
			local ok, raw = host.ledger.get(host.key(user, first, scope))
			return ok and project(user, first, scope, host.decode(raw))
		end
		return table.freeze({ post = save, repair = repair })
	end

	return table.freeze({
		start = start,
		packed = packed,
		points = points,
		post = post,
		page = page,
		writer = writer,
		append = append,
		prefix = prefix,
	})
end

function Board.batch(batch: Batch): (boolean, string)
	whole(batch.limit, 1, MAX)
	whole(batch.minimumPerPlayer, 1, MAX)
	whole(batch.maximumRevision, 1, MAX)
	whole(batch.revision, 0, batch.maximumRevision)
	local counts = { 0, 0 }
	local prior = 0
	for _, turn in batch.history do
		whole(turn.revision, prior + 1, batch.revision)
		prior = turn.revision
		if turn.kind == batch.scoringKind and turn.points > 0 then
			whole(turn.player, 1, 2)
			counts[turn.player] += 1
		end
	end
	if math.min(counts[1], counts[2]) < batch.minimumPerPlayer then
		return true, "INELIGIBLE"
	end
	local function cursor(raw: unknown): number
		if raw == nil then
			return 0
		end
		assert(type(raw) == "number")
		whole(raw, 0, batch.maximumRevision)
		return raw
	end
	local ok, raw = batch.progress.get(batch.key)
	if not ok then
		return false, "PERSISTENCE"
	end
	local through = cursor(raw)
	if through >= batch.revision then
		return true, "POSTED"
	end
	local emitted = 0
	for _, turn in batch.history do
		if turn.revision <= through then
			continue
		end
		if turn.kind == batch.scoringKind and turn.points > 0 and turn.at ~= nil then
			if emitted == batch.limit then
				break
			end
			if not batch.emit(turn.revision, turn.player, turn.points, turn.at) then
				return false, "PERSISTENCE"
			end
			emitted += 1
		end
		through = turn.revision
	end
	local written, confirmed = batch.progress.update(batch.key, function(current: unknown): unknown?
		return math.max(cursor(current), through)
	end)
	if not written or confirmed == nil or cursor(confirmed) < through then
		return false, "PERSISTENCE"
	end
	if through < batch.revision then
		return false, "PENDING"
	end
	return true, "POSTED"
end

return table.freeze(Board)
