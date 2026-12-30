--!strict
--!native

export type Refusal = "PEER_LIMIT" | "ACTIVE_LIMIT" | "FULL"
export type Inbox<Row, Entry> = {
	ids: { string },
	rows: { [string]: Row },
	pending: { [string]: Entry },
}
export type Config<Row, Entry> = {
	activeLimit: number,
	peerLimit: number,
	retainedLimit: number,
	open: (row: Row) -> boolean,
	updatedAt: (row: Row) -> number,
	rowPeer: (row: Row) -> number?,
	entryPeer: (entry: Entry) -> number?,
	token: (entry: Entry) -> string,
	newer: (current: Row, incoming: Row) -> boolean,
}

local Inbox = {}

local function limit(value: number, name: string)
	assert(value >= 1 and value % 1 == 0 and value < math.huge, "invalid " .. name)
end

function Inbox.rules<Row, Entry>(config: Config<Row, Entry>)
	limit(config.activeLimit, "active limit")
	limit(config.peerLimit, "peer limit")
	limit(config.retainedLimit, "retained limit")

	local function reserve(
		inbox: Inbox<Row, Entry>,
		id: string,
		entry: Entry,
		pinned: ((id: string) -> boolean)?
	): (Refusal?, string?)
		local evicted: string? = nil
		if not table.find(inbox.ids, id) then
			local peer = config.entryPeer(entry)
			local active, paired = 0, 0
			local oldest: string? = nil
			local oldestAt = math.huge
			for rowId, row in inbox.rows do
				if config.open(row) then
					active += 1
					if peer ~= nil and config.rowPeer(row) == peer then
						paired += 1
					end
				elseif inbox.pending[rowId] == nil and not (pinned and pinned(rowId)) then
					local at = config.updatedAt(row)
					if at < oldestAt or (at == oldestAt and oldest ~= nil and rowId < oldest) then
						oldest, oldestAt = rowId, at
					end
				end
			end
			for pendingId, waiting in inbox.pending do
				if inbox.rows[pendingId] == nil then
					active += 1
					if peer ~= nil and config.entryPeer(waiting) == peer then
						paired += 1
					end
				end
			end
			if peer ~= nil and paired >= config.peerLimit then
				return "PEER_LIMIT", nil
			end
			if active >= config.activeLimit then
				return "ACTIVE_LIMIT", nil
			end
			if #inbox.ids >= config.retainedLimit then
				if oldest == nil then
					return "FULL", nil
				end
				table.remove(inbox.ids, assert(table.find(inbox.ids, oldest)))
				inbox.rows[oldest] = nil
				evicted = oldest
			end
			table.insert(inbox.ids, id)
		end
		inbox.pending[id] = entry
		return nil, evicted
	end

	local function project(inbox: Inbox<Row, Entry>, id: string, row: Row, token: string?): boolean
		local current = inbox.rows[id]
		local replaced = current == nil or config.newer(current, row)
		if replaced then
			inbox.rows[id] = row
		end
		local waiting = inbox.pending[id]
		if waiting ~= nil and token ~= nil and config.token(waiting) == token then
			inbox.pending[id] = nil
		end
		return replaced
	end

	local function ordered(inbox: Inbox<Row, Entry>): { Row }
		local ids: { string } = {}
		local updatedAt: { [string]: number } = {}
		for id, row in inbox.rows do
			table.insert(ids, id)
			updatedAt[id] = config.updatedAt(row)
		end
		table.sort(ids, function(left: string, right: string): boolean
			local a, b = updatedAt[left], updatedAt[right]
			return if a == b then left < right else a > b
		end)
		local rows: { Row } = {}
		for _, id in ids do
			table.insert(rows, inbox.rows[id])
		end
		return rows
	end

	return table.freeze({ reserve = reserve, project = project, ordered = ordered })
end

return table.freeze(Inbox)
