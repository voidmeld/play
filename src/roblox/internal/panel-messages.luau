--!strict

local Notes = require("../social-notes")
local PartyView = require("./panel-party")
local Pen = require("./panel-pen")
local Types = require("./panel-types")

local AUDIENCE_LABELS: { [string]: string } =
	{ party = "Group", realm = "Realm", guild = "Guild", lfg = "LFG", whisper = "Private", ["local"] = "Local" }

local View = {}

function View.compose(
	projection: Types.Projection,
	recipientUserId: number | false
): ({ Notes.Recipient }, Notes.Recipient | false, { { id: string, text: string } })
	local recipients: { Notes.Recipient } = table.clone(projection.noteRecipients or {})
	local selected: Notes.Recipient | false = false
	for _, recipient in recipients do
		if recipient.userId == recipientUserId then
			selected = recipient
		end
	end
	local notes = projection.notes
	local shown = selected ~= false and type(notes) == "table" and notes.available and not notes.hidden
	return recipients, selected, if shown and type(notes) == "table" then notes.phrases else {}
end

function View.chat(pen: Pen.Pen)
	local t, chosen, projection = pen.t, pen.state.chatScope, pen.projection
	local audience = if chosen ~= "whisper" and AUDIENCE_LABELS[chosen] ~= nil
		then chosen
		elseif string.sub(chosen, 1, 8) == "whisper:" then "whisper"
		else "local"
	pen.note("ChatAudience", "Chat Audience · %s", t("chat." .. audience, AUDIENCE_LABELS[audience]))
	local function scope(key: string, value: string, target: string)
		pen.button(key, value, function()
			pen.host.chatScope(target)
		end)
	end
	scope("ChatLocal", t("ChatLocal", "Use local chat"), "local")
	scope("ChatRealm", t("ChatRealm", "Use realm chat"), "realm")
	scope("ChatLFG", t("ChatLFG", "Find a group in this zone"), "lfg")
	if type(projection.party) == "table" then
		scope("ChatParty", t("ChatParty", "Use group chat"), "party")
	end
	if type(projection.fellowship) == "table" then
		scope("ChatGuild", t("ChatGuild", "Use guild chat"), "guild")
	end
	local whispering: { [number]: boolean } = {}
	for _, whisper in projection.whispers or {} do
		local userId, value = whisper.userId, t("WhisperChat", "Talk Privately with %s", whisper.displayName)
		whispering[userId] = true
		scope("WhisperChat_" .. userId, value, "whisper:" .. whisper.channelName)
	end
	for _, candidate in projection.candidates or {} do
		local userId, displayName = candidate.userId, candidate.displayName
		if not whispering[userId] then
			pen.actOn("WhisperOpen", "whisper_open", userId, "Open a Private Chat with %s", displayName)
		end
		pen.safety(userId, displayName)
	end
	PartyView.report(pen, "ChatReportPointer")
end

function View.notes(pen: Pen.Pen)
	local t, note, notes = pen.t, pen.note, pen.projection.notes
	note("NotesHeading", "Notes")
	if type(notes) ~= "table" or notes.available ~= true then
		note("NotesUnavailable", "Notes are unavailable right now.")
		return
	elseif notes.hidden == true then
		note("NotesHidden", "Your chat settings hide notes.")
		return
	end
	local prefix = (notes.label or "") .. " · "
	if notes.loaded == true and #notes.notes == 0 then
		note("NotesEmpty", "No notes yet.")
	end
	for _, entry in notes.notes do
		local id, fresh = entry.id, if entry.read then "" else t("NoteNew", "New · ")
		local value = prefix .. fresh .. entry.fromName .. ": " .. entry.text
		pen.append({ key = "Note_" .. id, kind = "presetLabel", text = value })
		if not entry.read then
			pen.actFor("NoteRead", id, { kind = "note_read", noteId = id }, "Mark Read")
		end
	end
	local recipients, selected, phrases = View.compose(pen.projection, pen.state.noteRecipientId)
	if #recipients == 0 then
		note("NoteNoRecipients", "Send notes to guildmates or allies near you.")
		return
	end
	pen.label(
		"NoteTo",
		if selected ~= false
			then t("To", "To · %s", selected.displayName)
			else t("NoteChoose", "Choose who to send a note to")
	)
	for _, recipient in recipients do
		local userId, origin = recipient.userId, recipient.source
		local source = if origin == "guild" then t("source.guild", "Guild") else PartyView.source(pen, origin)
		pen.button(
			"NoteTo_" .. userId,
			t("NoteToRecipient", "Note to %s · %s", recipient.displayName, source),
			function()
				pen.host.selectNoteRecipient(userId)
			end
		)
	end
	if selected == false then
		return
	end
	for _, phrase in phrases do
		pen.append({
			key = "NotePhrase_" .. phrase.id,
			kind = "presetButton",
			text = prefix .. phrase.text,
			activated = function()
				pen.host.send({ kind = "note_send", targetUserId = selected.userId, phraseId = phrase.id })
			end,
		})
	end
end

return table.freeze(View)
