--!strict

local Bdd = require("@verify/src/bdd")
local NoteHost = require("./social-notes")
local Notes = require("../core/social/notes")
local Records = require("./social-records")
local Verify = require("@verify/src/core")

local PHRASES: { Notes.Phrase } = { { id = "greeting", text = "Hello" } }

local function service(senderName: string?, readable: boolean): NoteHost.Service
	local inbox: Records.Inbox = {
		inbox = function(_userId: number): Records.InboxResult
			return { ok = true, notes = {}, reason = nil }
		end,
		deliver = function(_from: number, _name: string, _to: number, _phraseId: string): Records.InboxResult
			return { ok = true, notes = {}, reason = nil }
		end,
		markRead = function(_userId: number, _noteId: string): Records.InboxResult
			return { ok = false, notes = nil, reason = "note_unknown" }
		end,
	}
	return NoteHost.configure({
		phrases = function(_value: unknown): { Notes.Phrase }?
			return PHRASES
		end,
		live = function(notes: { Notes.Note }, _now: number): { Notes.Note }
			return notes
		end,
		presetLabel = "Set phrases",
		sendIntervalSec = 3,
	}).create({
		phraseNotes = inbox,
		phraseCatalog = function(): unknown
			return PHRASES
		end,
		clock = function(): number
			return 100
		end,
		filterPreset = function(_userId: number, _text: string): string?
			return nil
		end,
		canReadNotes = function(_userId: number): boolean
			return readable
		end,
	}, function(_userId: number): NoteHost.FellowshipView | false
		return false
	end, function(_userId: number): { NoteHost.Candidate }
		return { { userId = 2, displayName = "Two", source = "nearby" } }
	end, function(_userId: number): string?
		return senderName
	end)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("note host", function()
		it("refuses a sender without a display name by that reason", function()
			expect(service("One", true).send(1, 2, "greeting").ok):toBe(true)
			expect(service(nil, true).send(1, 2, "greeting")):toEqual({ ok = false, reason = "name_unavailable" })
		end)

		it("hides notes from a reader who may not read them and still names the preset list", function()
			local projected = service("One", false).projection(2)
			expect(projected):toEqual({
				available = true,
				hidden = true,
				loaded = false,
				notes = {},
				phrases = PHRASES,
				label = "Set phrases",
			})
			expect(table.isfrozen(projected.notes)):toBe(true)
		end)
	end)
end
