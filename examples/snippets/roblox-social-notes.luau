--!strict

local Notes = require("@play/src/core/social/notes")
local Records = require("@play/src/roblox/social-records")
local SocialNotes = require("@play/src/roblox/social-notes")

type Host = {
	now: number,
	serial: number,
	stored: { [number]: { Notes.Note } },
	names: { [number]: string },
	notified: { number },
}

local host: Host = { now = 100, serial = 0, stored = {}, names = { "player-1", "player-2" }, notified = {} }
local catalog: { Notes.Phrase } = { { id = "greeting", text = "Well met" } }
local function listed(userId: number): Records.InboxResult
	return { ok = true, notes = table.clone(host.stored[userId] or {}), reason = nil }
end
local inbox: Records.Inbox = {
	inbox = listed,
	deliver = function(fromUserId: number, fromName: string, toUserId: number, phraseId: string): Records.InboxResult
		host.serial += 1
		local notes = host.stored[toUserId] or {}
		host.stored[toUserId] = notes
		table.insert(notes, {
			id = "note-" .. host.serial,
			fromUserId = fromUserId,
			fromName = fromName,
			phraseId = phraseId,
			sentAtSec = host.now,
			read = false,
		})
		return listed(toUserId)
	end,
	markRead = function(userId: number, noteId: string): Records.InboxResult
		for index, note in host.stored[userId] or {} do
			if note.id == noteId then
				local marked = table.clone(note)
				marked.read = true
				host.stored[userId][index] = marked
				return listed(userId)
			end
		end
		return { ok = false, notes = nil, reason = "note_unknown" }
	end,
}
local function clock(): number
	return host.now
end
local function fellowshipOf(_userId: number): SocialNotes.FellowshipView | false
	return false
end
local function nearby(userId: number): { SocialNotes.Candidate }
	return { { userId = 3 - userId, displayName = host.names[3 - userId], source = "nearby" } }
end
local function nameFor(userId: number): string?
	return host.names[userId]
end
local deps: SocialNotes.Dependencies = {
	phraseNotes = inbox,
	phraseCatalog = function(): unknown
		return catalog
	end,
	clock = clock,
	filterPreset = function(_userId: number, _text: string): string?
		return nil
	end,
	notifyNote = function(userId: number)
		table.insert(host.notified, userId)
	end,
}

local notes = SocialNotes.configure({
	phrases = function(_catalog: unknown): { Notes.Phrase }?
		return catalog
	end,
	live = function(stored: { Notes.Note }, _now: number): { Notes.Note }
		return stored
	end,
	presetLabel = "Set phrases",
	sendIntervalSec = 3,
}).create(deps, fellowshipOf, nearby, nameFor)
local sent = notes.send(1, 2, "greeting")
local hurried = notes.send(1, 2, "greeting")
local loaded = notes.refresh(2)
local view = notes.projection(2)

assert(sent.ok and host.notified[1] == 2)
assert(not hurried.ok and hurried.reason == "note_cooldown")
assert(loaded.ok and view.loaded and view.label == "Set phrases")
assert(#view.notes == 1 and view.notes[1].fromName == "player-1" and view.notes[1].text == "Well met")
assert(notes.recipients(1)[1].userId == 2 and notes.recipients(1)[1].source == "nearby")
assert(notes.markRead(2, view.notes[1].id).ok and notes.projection(2).notes[1].read)
host.now = 104
assert(notes.send(1, 2, "farewell").reason == "phrase_unknown")
assert(notes.send(2, 2, "greeting").reason == "recipient_unknown")
assert(notes.send(2, 1, "greeting").reason == "note_cooldown")
host.now = 107
assert(notes.send(2, 1, "greeting").ok and notes.send(2, 1, "greeting").reason == "note_cooldown")
notes.forget(2)
assert(not notes.projection(2).loaded)

local function decoded(_catalog: unknown): { Notes.Phrase }?
	return catalog
end
local function kept(stored: { Notes.Note }, _now: number): { Notes.Note }
	return stored
end
local lenient = SocialNotes.configure({
	phrases = decoded,
	live = kept,
	presetLabel = "Set phrases",
	sendIntervalSec = 3,
	attemptIntervalSec = 1,
}).create(deps, fellowshipOf, nearby, nameFor)
host.now = 200
assert(lenient.send(1, 1, "greeting").reason == "recipient_unknown")
assert(lenient.send(1, 2, "greeting").reason == "note_cooldown")
host.now = 201
assert(lenient.send(1, 2, "greeting").ok)
host.now = 203
assert(lenient.send(1, 2, "greeting").reason == "note_cooldown")
