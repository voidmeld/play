--!strict
local Invitations = require("../../src/core/match/invitations")
local function memory<T>(copy: (T?) -> T): Invitations.Store<T>
	local rows: { [number]: T } = {}
	return {
		read = function(owner: number): (T?, string)
			return copy(rows[owner]), "READY"
		end,
		change = function(owner: number, transform: (T) -> string?): (T?, string)
			local value = copy(rows[owner])
			local reason = transform(value)
			if reason then
				return nil, reason
			end
			rows[owner] = value
			return copy(value), "SAVED"
		end,
	}
end
type Mail = Invitations.Mailbox<string, string>
type Outbox = Invitations.Outbox<string, string>
local function mail(): Invitations.Store<Mail>
	return memory(function(row: Mail?): Mail
		local data: Mail = { schemaVersion = 1, allowed = true, blocked = {}, entries = {} }
		if row then
			data.allowed = row.allowed
			data.blocked = table.clone(row.blocked)
			for id, item in row.entries do
				data.entries[id] = table.clone(item)
			end
		end
		return data
	end)
end
local function sent(): Invitations.Store<Outbox>
	return memory(function(row: Outbox?): Outbox
		local data: Outbox = { schemaVersion = 1, entries = {} }
		if row then
			for id, ref in row.entries do
				data.entries[id] = table.clone(ref)
			end
		end
		return data
	end)
end
return table.freeze({ mail = mail, sent = sent })
