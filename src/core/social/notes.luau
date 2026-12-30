--!strict
--!native

local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Note = {
	id: string,
	fromUserId: number,
	fromName: string,
	phraseId: string,
	sentAtSec: number,
	read: boolean,
}
export type State = {
	schemaVersion: number,
	ownerUserId: number,
	notes: { Note },
	receiptOrder: { string },
}
export type Result = { ok: boolean, state: State?, changed: boolean, reason: string? }
export type Phrase = { id: string, text: string }

export type Catalog = { label: string, phrases: { Phrase } }
export type Delivery = { noteId: string, fromUserId: number, fromName: string, phraseId: string }
export type Config = {
	maxNotes: number,
	maxNameLength: number,
	maxIdLength: number,
	maxPhraseIdLength: number,
	maxPhraseTextLength: number,
	maxReceipts: number,
	maxPhrases: number,
	noteTtlSec: number,
	maxTime: number,
	presetLabel: string,
}

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local STATE_FIELDS = Fields.set("schemaVersion", "ownerUserId", "notes", "receiptOrder")
local NOTE_FIELDS = Fields.set("id", "fromUserId", "fromName", "phraseId", "sentAtSec", "read")
local DELIVERY_FIELDS = Fields.set("noteId", "fromUserId", "fromName", "phraseId")
local PHRASE_FIELDS = Fields.set("id", "text")
local CATALOG_FIELDS = Fields.set("label", "phrases")

local function result(state: State?, changed: boolean, reason: string?): Result
	return freezeDeep({ ok = reason == nil, state = state, changed = changed, reason = reason })
end

local System = {}

function System.notes(config: Config)
	local SCHEMA_VERSION = 1
	config = table.clone(config)
	local MAX_TIME = config.maxTime

	local function readPhraseId(value: unknown): string
		local id = need(Value.opaque(value, config.maxPhraseIdLength))
		check(string.match(id, "^[%l_]+$") ~= nil)
		return id
	end

	local function readNote(raw: Value.Raw, id: unknown, sentAtSec: unknown, read: unknown): Note
		return {
			id = need(Value.opaque(id, config.maxIdLength)),
			fromUserId = need(Value.whole(raw.fromUserId, 1, MAX_TIME)),
			fromName = need(Value.opaque(raw.fromName, config.maxNameLength)),
			phraseId = readPhraseId(raw.phraseId),
			sentAtSec = need(Value.whole(sentAtSec, 0, MAX_TIME)),
			read = need(SocialShape.boolean(read)),
		}
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, true), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local seen: { [string]: boolean } = {}
			return {
				schemaVersion = SCHEMA_VERSION,
				ownerUserId = need(Value.whole(raw.ownerUserId, 1, MAX_TIME)),
				notes = Read.records(raw.notes, config.maxNotes, NOTE_FIELDS, function(row): Note
					local note = readNote(row, row.id, row.sentAtSec, row.read)
					check(not seen[note.id])
					seen[note.id] = true
					return note
				end, false),
				receiptOrder = need(
					Read.uniqueStrings(raw.receiptOrder, config.maxReceipts, config.maxIdLength, false)
				),
			}
		end)
	end

	local project, admit = Ledger.trust(config, copyState)

	local PhraseNoteCore = {
		MAX_NOTES = config.maxNotes,
		MAX_PHRASES = config.maxPhrases,
		NOTE_TTL_SEC = config.noteTtlSec,
		PRESET_LABEL = config.presetLabel,
		MAX_NAME_LENGTH = config.maxNameLength,
	}

	function PhraseNoteCore.emptyState(ownerUserId: unknown): State?
		local ownerId = Value.whole(ownerUserId, 1, MAX_TIME)
		if ownerId == nil then
			return nil
		end
		return freezeDeep({ schemaVersion = SCHEMA_VERSION, ownerUserId = ownerId, notes = {}, receiptOrder = {} })
	end

	function PhraseNoteCore.projectState(value: unknown): State?
		local state = copyState(value)
		return if state == nil then nil else admit(state)
	end

	function PhraseNoteCore.phrases(catalog: unknown): { Phrase }?
		return freezeDeep(Read.from(Value.record(catalog, CATALOG_FIELDS, true), function(raw): { Phrase }
			check(raw.label == config.presetLabel)
			local seen: { [string]: boolean } = {}
			return Read.records(raw.phrases, config.maxPhrases, PHRASE_FIELDS, function(row): Phrase
				local id, text = readPhraseId(row.id), need(Value.opaque(row.text, config.maxPhraseTextLength))
				check(
					string.match(text, "^%u[%a ]*%a$") ~= nil
						and string.find(text, "  ", 1, true) == nil
						and not seen[id]
				)
				seen[id] = true
				return { id = id, text = text }
			end, false)
		end))
	end

	function PhraseNoteCore.deliver(previous: unknown, request: unknown, nowSecValue: unknown): Result
		local state = project(previous)
		if state == nil then
			return result(nil, false, "invalid_state")
		end
		local note = Read.from(Value.record(request, DELIVERY_FIELDS, true), function(raw): Note
			return readNote(raw, raw.noteId, nowSecValue, false)
		end)
		if note == nil then
			return result(state, false, "invalid_request")
		end
		if note.fromUserId == state.ownerUserId then
			return result(state, false, "self_target")
		end
		if table.find(state.receiptOrder, note.id) ~= nil then
			return result(state, false)
		end
		local delivered = table.clone(state)
		delivered.notes = PhraseNoteCore.live(state.notes, note.sentAtSec)
		local repeated = Read.indexOf(delivered.notes, function(held: Note): boolean
			return held.id == note.id
		end)
		delivered.receiptOrder = table.clone(state.receiptOrder)
		Receipts.push(delivered.notes, note, config.maxNotes)
		Receipts.push(delivered.receiptOrder, note.id, config.maxReceipts)
		return result(if repeated == nil then admit(delivered) else delivered, true)
	end

	function PhraseNoteCore.markRead(previous: unknown, noteId: unknown): Result
		local state = project(previous)
		if state == nil then
			return result(nil, false, "invalid_state")
		end
		if Value.opaque(noteId, config.maxIdLength) == nil then
			return result(state, false, "invalid_request")
		end
		for index, note in state.notes do
			if note.id == noteId and note.read then
				return result(state, false)
			elseif note.id == noteId then
				local opened, marked = table.clone(state), table.clone(note)
				opened.notes, marked.read = table.clone(state.notes), true
				opened.notes[index] = marked
				return result(admit(opened), true)
			end
		end
		return result(state, false, "note_unknown")
	end

	function PhraseNoteCore.live(notes: { Note }, nowSec: number): { Note }
		local kept: { Note } = {}
		for _, note in notes do
			if note.sentAtSec + config.noteTtlSec > nowSec then
				table.insert(kept, note)
			end
		end
		return kept
	end

	return freezeDeep(PhraseNoteCore)
end

return table.freeze(System)
