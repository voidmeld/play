--!strict

local PhraseNoteCore = require("../core/social/notes")
local Read = require("../core/internal/read")
local Records = require("./social-records")

export type Response = { ok: boolean, reason: string? }
export type Recipient = { read userId: number, read displayName: string, read source: "guild" | "nearby" | "recent" }
export type Candidate = { read userId: number, read displayName: string, read source: "nearby" | "recent" }
export type Projection = {
	read available: boolean,
	read hidden: boolean,
	read loaded: boolean,
	read notes: { { read id: string, read fromName: string, read text: string, read read: boolean } },
	read phrases: { PhraseNoteCore.Phrase },
	read label: string?,
}
export type Dependencies = {
	read phraseNotes: Records.Inbox?,
	read phraseCatalog: (() -> unknown)?,
	read clock: () -> number,
	read notePermitted: ((number, number) -> string?)?,
	read filterPreset: ((number, string) -> string?)?,
	read notifyNote: ((number) -> ())?,
	read canReadNotes: ((number) -> boolean)?,
}
export type FellowshipView = { read members: { { read userId: number, read displayName: string } } }
export type Service = {
	read recipients: (number) -> { Recipient },
	read projection: (number) -> Projection,
	read send: (number, number, string) -> Response,
	read refresh: (number) -> Response,
	read markRead: (number, string) -> Response,
	read noticed: (number) -> (),
	read forget: (number) -> (),
}

type Phrase = PhraseNoteCore.Phrase
type NoteRow = { read id: string, read fromName: string, read text: string, read read: boolean }
export type Config = {
	read phrases: (unknown) -> { PhraseNoteCore.Phrase }?,
	read live: ({ PhraseNoteCore.Note }, number) -> { PhraseNoteCore.Note },
	read presetLabel: string,
	read sendIntervalSec: number,
}
export type API = {
	read create: (
		Dependencies,
		(number) -> FellowshipView | false,
		(number) -> { Candidate },
		(number) -> string?
	) -> Service,
}
local function configure(config: Config): API
	config = table.freeze(table.clone(config))
	assert(config.sendIntervalSec >= 0 and config.sendIntervalSec < math.huge, "invalid note interval")

	local function create(
		deps: Dependencies,
		fellowshipProjection: (number) -> FellowshipView | false,
		candidateProjection: (number) -> { Candidate },
		memberNameFor: (number) -> string?
	): Service
		local lastNoteSentAtByUser: { [number]: number } = {}
		local noNotes: { NoteRow } = {}
		table.freeze(noNotes)
		local inboxCache: { [number]: { PhraseNoteCore.Note } } = {}
		local function refuse(reason: string): Response
			return { ok = false, reason = reason }
		end

		local function phraseCatalog(): { PhraseNoteCore.Phrase }
			return if deps.phraseCatalog == nil then {} else config.phrases(deps.phraseCatalog()) or {}
		end

		local function phraseText(phraseId: string): string?
			for _, phrase in phraseCatalog() do
				if phrase.id == phraseId then
					return phrase.text
				end
			end
			return nil
		end

		local function noteRecipients(actorUserId: number)
			local rows: { Recipient } = {}
			local seen: { [number]: boolean } = { [actorUserId] = true }
			local function offer(userId: number, displayName: string, source: "guild" | "nearby" | "recent")
				if not seen[userId] then
					seen[userId] = true
					local recipient: Recipient = { userId = userId, displayName = displayName, source = source }
					rows[#rows + 1] = table.freeze(recipient)
				end
			end
			local projected: FellowshipView | false = fellowshipProjection(actorUserId)
			for _, member in if projected ~= false then projected.members else {} do
				offer(member.userId, member.displayName, "guild")
			end
			for _, candidate in candidateProjection(actorUserId) do
				offer(candidate.userId, candidate.displayName, candidate.source)
			end
			return rows
		end

		local function settled(userId: number, outcome: Records.InboxResult): Response
			if outcome.ok then
				inboxCache[userId] = outcome.notes
			end
			return { ok = outcome.ok, reason = outcome.reason }
		end

		local function noteInboxRefresh(userId: number): Response
			if deps.phraseNotes == nil then
				return refuse("notes_unavailable")
			end
			return settled(userId, deps.phraseNotes.inbox(userId))
		end

		local function noteSend(actorUserId: number, targetUserId: number, phraseId: string): Response
			if deps.phraseNotes == nil then
				return refuse("notes_unavailable")
			end
			local text = phraseText(phraseId)
			if text == nil then
				return refuse("phrase_unknown")
			end
			local nowSec = deps.clock()
			local last = lastNoteSentAtByUser[actorUserId]
			if last ~= nil and nowSec - last < config.sendIntervalSec then
				return refuse("note_cooldown")
			end
			lastNoteSentAtByUser[actorUserId] = nowSec
			local known = Read.indexOf(noteRecipients(actorUserId), function(recipient: Recipient): boolean
				return recipient.userId == targetUserId
			end)
			if known == nil then
				return refuse("recipient_unknown")
			end
			local senderName = memberNameFor(actorUserId)
			if senderName == nil then
				return refuse("name_unavailable")
			end
			local denied = if deps.notePermitted ~= nil then deps.notePermitted(actorUserId, targetUserId) else nil
			if denied ~= nil then
				return refuse(denied)
			end
			if deps.filterPreset == nil then
				return refuse("notes_unavailable")
			end
			local filterRefusal = deps.filterPreset(actorUserId, text)
			if filterRefusal ~= nil then
				return refuse(filterRefusal)
			end
			local delivered = deps.phraseNotes.deliver(actorUserId, senderName, targetUserId, phraseId)
			if delivered.ok then
				if inboxCache[targetUserId] ~= nil then
					noteInboxRefresh(targetUserId)
				end
				if deps.notifyNote ~= nil then
					deps.notifyNote(targetUserId)
				end
			end
			return { ok = delivered.ok, reason = delivered.reason }
		end

		local function noteMarkRead(userId: number, noteId: string): Response
			if deps.phraseNotes == nil then
				return refuse("notes_unavailable")
			end
			local cached = inboxCache[userId]
			if cached ~= nil then
				local index = Read.indexOf(cached, function(note: PhraseNoteCore.Note): boolean
					return note.id == noteId
				end)
				if index == nil then
					return refuse("note_unknown")
				elseif cached[index].read then
					return { ok = true, reason = nil }
				end
			end
			return settled(userId, deps.phraseNotes.markRead(userId, noteId))
		end

		local function shown(hidden: boolean, loaded: boolean, notes: { NoteRow }, phrases: { Phrase }): Projection
			local view: Projection = {
				available = true,
				hidden = hidden,
				loaded = loaded,
				notes = notes,
				phrases = phrases,
				label = config.presetLabel,
			}
			return table.freeze(view)
		end

		local function notesProjection(userId: number): Projection
			if deps.phraseNotes == nil then
				local none: Projection =
					{ available = false, hidden = false, loaded = false, notes = noNotes, phrases = {} }
				return table.freeze(none)
			end
			local phrases = phraseCatalog()
			if deps.canReadNotes ~= nil and not deps.canReadNotes(userId) then
				return shown(true, false, noNotes, phrases)
			end
			local cached = inboxCache[userId]
			local notes: { NoteRow }, texts: { [string]: string } = {}, {}
			for _, phrase in phrases do
				texts[phrase.id] = texts[phrase.id] or phrase.text
			end
			for _, note in if cached ~= nil then config.live(cached, deps.clock()) else {} do
				local text = texts[note.phraseId]
				if text ~= nil then
					table.insert(
						notes,
						table.freeze({ id = note.id, fromName = note.fromName, text = text, read = note.read })
					)
				end
			end
			return shown(false, cached ~= nil, table.freeze(notes), phrases)
		end

		return table.freeze({
			recipients = noteRecipients,
			projection = notesProjection,
			send = noteSend,
			refresh = noteInboxRefresh,
			markRead = noteMarkRead,
			noticed = function(userId: number)
				if inboxCache[userId] ~= nil then
					noteInboxRefresh(userId)
				end
			end,
			forget = function(userId: number)
				lastNoteSentAtByUser[userId] = nil
				inboxCache[userId] = nil
			end,
		})
	end

	return table.freeze({ create = create })
end

return table.freeze({ configure = configure })
