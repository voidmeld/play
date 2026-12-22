--!strict

local Bdd = require("@verify/src/bdd")
local NoteHost = require("./social-notes")
local Notes = require("../core/social/notes")
local Records = require("./social-records")
local Verify = require("@verify/src/core")

type Options = {
	withoutInbox: boolean?,
	withoutCatalog: boolean?,
	withoutFilter: boolean?,
	bare: boolean?,
	attemptIntervalSec: number?,
}

type Control = {
	clock: number,
	sequence: number,
	inboxReads: number,
	deliveries: number,
	deliverCalls: number,
	recipientReads: number,
	marks: number,
	inboxFails: boolean,
	deliverFails: boolean,
	markFails: boolean,
	hidden: boolean,
	contactRefusal: string?,
	filterRefusal: string?,
	notifyFails: boolean,
	permitFails: boolean,
	onPermit: (() -> ())?,
	onDeliver: (() -> ())?,
}

local function configure(sendIntervalSec: number, attemptIntervalSec: number?): NoteHost.API
	return NoteHost.configure({
		phrases = function(value: unknown): { Notes.Phrase }?
			local phrases: { Notes.Phrase } = {}
			if type(value) ~= "table" then
				return nil
			end
			for id, text in value do
				if type(id) == "string" and type(text) == "string" then
					table.insert(phrases, { id = id, text = text })
				end
			end
			table.sort(phrases, function(left: Notes.Phrase, right: Notes.Phrase): boolean
				return left.id < right.id
			end)
			return phrases
		end,
		live = function(notes: { Notes.Note }, nowSec: number): { Notes.Note }
			local kept: { Notes.Note } = {}
			for _, note in notes do
				if nowSec - note.sentAtSec < 50 then
					table.insert(kept, note)
				end
			end
			return kept
		end,
		presetLabel = "Set phrases",
		sendIntervalSec = sendIntervalSec,
		attemptIntervalSec = attemptIntervalSec,
	})
end

local function rig(options: Options?)
	local settings: Options = options or {}
	local control: Control = {
		clock = 100,
		sequence = 0,
		inboxReads = 0,
		deliveries = 0,
		deliverCalls = 0,
		recipientReads = 0,
		marks = 0,
		inboxFails = false,
		deliverFails = false,
		markFails = false,
		hidden = false,
		contactRefusal = nil,
		filterRefusal = nil,
		notifyFails = false,
		permitFails = false,
		onPermit = nil,
		onDeliver = nil,
	}
	local stored: { [number]: { Notes.Note } } = {}
	local phrases: { [string]: string } = { greeting = "Hello", thanks = "Thank you" }
	local names: { [number]: string } = { [1] = "One", [2] = "Two", [3] = "Three", [4] = "Four" }
	local members: { { read userId: number, read displayName: string } } = {
		{ userId = 1, displayName = "One" },
		{ userId = 2, displayName = "Two" },
	}
	local candidates: { NoteHost.Candidate } = {
		{ userId = 2, displayName = "Two again", source = "recent" },
		{ userId = 3, displayName = "Three", source = "nearby" },
		{ userId = 1, displayName = "One", source = "recent" },
		{ userId = 3, displayName = "Three again", source = "recent" },
	}
	local calls: { string } = {}
	local notified: { number } = {}
	local function snapshot(userId: number): { Notes.Note }
		local copy: { Notes.Note } = {}
		for _, note in stored[userId] or {} do
			table.insert(copy, table.clone(note))
		end
		return table.freeze(copy)
	end
	local inbox: Records.Inbox = {
		inbox = function(userId: number): Records.InboxResult
			control.inboxReads += 1
			if control.inboxFails then
				return { ok = false, notes = nil, reason = "store_unavailable" }
			end
			return { ok = true, notes = snapshot(userId), reason = nil }
		end,
		deliver = function(
			fromUserId: number,
			fromName: string,
			toUserId: number,
			phraseId: string
		): Records.InboxResult
			control.deliverCalls += 1
			if control.onDeliver ~= nil then
				control.onDeliver()
			end
			if control.deliverFails then
				return { ok = false, notes = nil, reason = "inbox_full" }
			end
			control.deliveries += 1
			control.sequence += 1
			local notes = stored[toUserId] or {}
			stored[toUserId] = notes
			table.insert(notes, {
				id = `note-{control.sequence}`,
				fromUserId = fromUserId,
				fromName = fromName,
				phraseId = phraseId,
				sentAtSec = control.clock,
				read = false,
			})
			return { ok = true, notes = snapshot(toUserId), reason = nil }
		end,
		markRead = function(userId: number, noteId: string): Records.InboxResult
			control.marks += 1
			if control.markFails then
				return { ok = false, notes = nil, reason = "store_unavailable" }
			end
			for _, note in stored[userId] or {} do
				if note.id == noteId then
					note.read = true
					return { ok = true, notes = snapshot(userId), reason = nil }
				end
			end
			return { ok = false, notes = nil, reason = "note_unknown" }
		end,
	}
	local function clock(): number
		return control.clock
	end
	local deps: NoteHost.Dependencies = if settings.bare
		then {
			phraseNotes = inbox,
			phraseCatalog = function(): unknown
				return phrases
			end,
			clock = clock,
			filterPreset = function(_userId: number, _text: string): string?
				return nil
			end,
		}
		else {
			phraseNotes = if settings.withoutInbox then nil else inbox,
			phraseCatalog = if settings.withoutCatalog
				then nil
				else function(): unknown
					return phrases
				end,
			clock = clock,
			notePermitted = function(actorUserId: number, targetUserId: number): string?
				table.insert(calls, `permit {actorUserId} {targetUserId}`)
				if control.onPermit ~= nil then
					control.onPermit()
				end
				if control.permitFails then
					error("permit_failed", 0)
				end
				return control.contactRefusal
			end,
			filterPreset = if settings.withoutFilter
				then nil
				else function(userId: number, text: string): string?
					table.insert(calls, `filter {userId} {text}`)
					return control.filterRefusal
				end,
			notifyNote = function(userId: number)
				if control.notifyFails then
					error("notify_failed", 0)
				end
				table.insert(notified, userId)
			end,
			canReadNotes = function(_userId: number): boolean
				return not control.hidden
			end,
		}
	local api = configure(3, settings.attemptIntervalSec)
	local service = api.create(deps, function(userId: number): NoteHost.FellowshipView | false
		return if userId == 4 then false else { members = members }
	end, function(_userId: number): { NoteHost.Candidate }
		control.recipientReads += 1
		return candidates
	end, function(userId: number): string?
		return names[userId]
	end)
	return {
		service = service,
		control = control,
		stored = stored,
		phrases = phrases,
		names = names,
		members = members,
		candidates = candidates,
		calls = calls,
		notified = notified,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("note host configuration", function()
		it("refuses a negative or unbounded send interval and accepts zero", function()
			for _, interval in { -1, math.huge } do
				expect(function()
					configure(interval)
				end):toThrowMatching("invalid note interval")
			end
			expect(table.isfrozen(configure(0))):toBe(true)
		end)
		it("refuses an attempt interval that is negative, not a number or above the send interval", function()
			for _, interval in { -0.5, 3.5, math.huge, math.nan } do
				expect(function()
					configure(3, interval)
				end):toThrowMatching("invalid note attempt interval")
			end
			expect(table.isfrozen(configure(3, 0))):toBe(true)
			expect(table.isfrozen(configure(3, 3))):toBe(true)
			expect(table.isfrozen(configure(0, 0))):toBe(true)
		end)
	end)
	describe("note host recipients", function()
		it("lists guild members first, then new candidates, each once and never the sender", function()
			local scene = rig()
			local rows = scene.service.recipients(1)
			expect(rows):toEqual({
				{ userId = 2, displayName = "Two", source = "guild" },
				{ userId = 3, displayName = "Three", source = "nearby" },
			})
			expect(table.isfrozen(rows[1])):toBe(true)
			expect(scene.service.recipients(2)[1]):toEqual({ userId = 1, displayName = "One", source = "guild" })
		end)
		it("falls back to candidates alone without a fellowship and leaves its sources unchanged", function()
			local scene = rig()
			table.freeze(scene.members)
			table.freeze(scene.candidates)
			expect(scene.service.recipients(4)):toEqual({
				{ userId = 2, displayName = "Two again", source = "recent" },
				{ userId = 3, displayName = "Three", source = "nearby" },
				{ userId = 1, displayName = "One", source = "recent" },
			})
			expect(#scene.candidates):toBe(4)
		end)
	end)
	describe("note host sending", function()
		it("delivers a permitted, filtered phrase under the sender name and notifies the recipient", function()
			local scene = rig()
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			expect(scene.calls):toEqual({ "permit 1 2", "filter 1 Hello" })
			expect(scene.notified):toEqual({ 2 })
			expect(scene.stored[2]):toEqual({
				{
					id = "note-1",
					fromUserId = 1,
					fromName = "One",
					phraseId = "greeting",
					sentAtSec = 100,
					read = false,
				},
			})
		end)
		it("is unavailable without an inbox for every operation", function()
			local scene = rig({ withoutInbox = true })
			local refusal = { ok = false, reason = "notes_unavailable" }
			expect(scene.service.send(1, 2, "greeting")):toEqual(refusal)
			expect(scene.service.refresh(1)):toEqual(refusal)
			expect(scene.service.markRead(1, "note-1")):toEqual(refusal)
			local projected = scene.service.projection(1)
			expect(projected):toEqual({
				available = false,
				hidden = false,
				loaded = false,
				notes = {},
				phrases = {},
			})
			expect(table.isfrozen(projected)):toBe(true)
			expect(table.isfrozen(projected.notes)):toBe(true)
			scene.service.noticed(1)
			scene.service.forget(1)
			expect(scene.calls):toEqual({})
		end)
		it("knows no phrases without a catalog", function()
			local scene = rig({ withoutCatalog = true })
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "phrase_unknown" })
			expect(scene.service.projection(1).phrases):toEqual({})
		end)
		it("allows the next send exactly at the interval and refuses one just inside it", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			scene.control.clock = 102.5
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "thanks").ok):toBe(true)
			expect(scene.control.deliveries):toBe(2)
		end)
		it("meters each sender separately and a cooldown refusal does not extend the wait", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			expect(scene.service.send(2, 1, "greeting").ok):toBe(true)
			scene.control.clock = 102
			expect(scene.service.send(1, 2, "greeting").reason):toBe("note_cooldown")
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "greeting").ok):toBe(true)
		end)
		it("does not start the cooldown for an unknown phrase", function()
			local scene = rig()
			expect(scene.service.send(1, 2, "missing").reason):toBe("phrase_unknown")
			expect(scene.service.send(1, 2, "greeting").ok):toBe(true)
		end)
		it("charges the interval for a send refused for its recipient, sender name, contact or filter", function()
			local function refused(
				arrange: (typeof(rig())) -> (),
				target: number,
				reason: string,
				withoutFilter: boolean?
			)
				local scene = rig({ withoutFilter = withoutFilter })
				arrange(scene)
				expect(scene.service.send(1, target, "greeting")):toEqual({ ok = false, reason = reason })
				scene.names[1] = "One"
				scene.control.contactRefusal = nil
				scene.control.filterRefusal = nil
				expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
				scene.control.clock = 102.999
				expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
				scene.control.clock = 103
				expect(scene.service.send(1, 2, "greeting").reason ~= "note_cooldown"):toBe(true)
				expect(scene.control.deliverCalls):toBe(if withoutFilter then 0 else 1)
			end
			refused(function(_scene) end, 9, "recipient_unknown")
			refused(function(scene)
				scene.names[1] = nil
			end, 2, "name_unavailable")
			refused(function(scene)
				scene.control.contactRefusal = "contact_denied"
			end, 2, "contact_denied")
			refused(function(scene)
				scene.control.filterRefusal = "filter_refused"
			end, 2, "filter_refused")
			refused(function(_scene) end, 2, "notes_unavailable", true)
		end)
		it("charges the interval for a delivery the inbox refuses", function()
			local scene = rig()
			scene.control.deliverFails = true
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "inbox_full" })
			scene.control.deliverFails = false
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			expect(scene.control.deliverCalls):toBe(2)
		end)
		it("asks the host once for a thousand sends at one instant, whichever host operation refuses", function()
			local function flood(arrange: (typeof(rig())) -> (), reason: string, expected: { string }, delivers: number)
				for _, attemptIntervalSec in { 3, 1 } do
					local scene = rig({ attemptIntervalSec = attemptIntervalSec })
					arrange(scene)
					local reasons: { [string]: number } = {}
					for _ = 1, 1000 do
						local refusal = scene.service.send(1, 2, "greeting").reason or "sent"
						reasons[refusal] = (reasons[refusal] or 0) + 1
					end
					expect(reasons):toEqual({ [reason] = 1, note_cooldown = 999 })
					expect(scene.calls):toEqual(expected)
					expect(scene.control.deliverCalls):toBe(delivers)
					expect(scene.control.recipientReads):toBe(1)
					expect(scene.control.inboxReads):toBe(0)
					expect(#scene.notified):toBe(if reason == "sent" then 1 else 0)
				end
			end
			flood(function(scene)
				scene.control.deliverFails = true
			end, "inbox_full", { "permit 1 2", "filter 1 Hello" }, 1)
			flood(function(scene)
				scene.control.filterRefusal = "filter_refused"
			end, "filter_refused", { "permit 1 2", "filter 1 Hello" }, 0)
			flood(function(scene)
				scene.control.contactRefusal = "contact_denied"
			end, "contact_denied", { "permit 1 2" }, 0)
			flood(function(_scene) end, "sent", { "permit 1 2", "filter 1 Hello" }, 1)
		end)
		it("lets a refused send retry after the shorter attempt interval and no sooner", function()
			local scene = rig({ attemptIntervalSec = 1 })
			scene.control.deliverFails = true
			expect(scene.service.send(1, 2, "greeting").reason):toBe("inbox_full")
			scene.control.clock = 100.999
			expect(scene.service.send(1, 2, "greeting").reason):toBe("note_cooldown")
			scene.control.clock = 101
			expect(scene.service.send(1, 2, "greeting").reason):toBe("inbox_full")
			scene.control.clock = 101.5
			expect(scene.service.send(1, 2, "greeting").reason):toBe("note_cooldown")
			scene.control.clock = 102
			scene.control.deliverFails = false
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			expect(scene.control.deliverCalls):toBe(3)
			scene.control.clock = 103.5
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 104.999
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 105
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
			expect(scene.control.deliverCalls):toBe(4)
		end)
		it("bounds host calls by the attempt interval for refused sends spread over time", function()
			local scene = rig({ attemptIntervalSec = 1 })
			scene.control.contactRefusal = "contact_denied"
			for step = 0, 399 do
				scene.control.clock = 100 + step / 100
				scene.service.send(1, 2, "greeting")
			end
			expect(#scene.calls):toBe(4)
			expect(scene.control.deliverCalls):toBe(0)
		end)
		it("refuses a sender's second send while their first is still in flight", function()
			for _, attemptIntervalSec in { 3, 0 } do
				local scene = rig({ attemptIntervalSec = attemptIntervalSec })
				local nested: { NoteHost.Response } = {}
				scene.control.onPermit = function()
					scene.control.onPermit = nil
					table.insert(nested, scene.service.send(1, 2, "thanks"))
					table.insert(nested, scene.service.send(2, 1, "thanks"))
				end
				expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
				expect(nested):toEqual({ { ok = false, reason = "note_cooldown" }, { ok = true, reason = nil } })
				expect(scene.control.deliveries):toBe(2)
			end
		end)
		it("holds the send interval while a send runs, then the attempt interval once it is refused", function()
			local scene = rig({ attemptIntervalSec = 1 })
			local responses: { NoteHost.Response } = {}
			scene.control.deliverFails = true
			scene.control.onDeliver = function()
				scene.control.onDeliver = nil
				coroutine.yield()
			end
			local first = coroutine.create(function()
				table.insert(responses, scene.service.send(1, 2, "greeting"))
			end)
			assert(coroutine.resume(first))
			scene.control.clock = 101.5
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			expect(scene.control.deliverCalls):toBe(1)
			assert(coroutine.resume(first))
			expect(responses):toEqual({ { ok = false, reason = "inbox_full" } })
			scene.control.deliverFails = false
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
		end)
		it("admits a send one interval after a send that is still running", function()
			local scene = rig()
			local responses: { NoteHost.Response } = {}
			scene.control.onDeliver = function()
				scene.control.onDeliver = nil
				coroutine.yield()
			end
			local first = coroutine.create(function()
				table.insert(responses, scene.service.send(1, 2, "greeting"))
			end)
			assert(coroutine.resume(first))
			scene.control.clock = 102.999
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
			assert(coroutine.resume(first))
			expect(responses):toEqual({ { ok = true, reason = nil } })
			expect(scene.control.deliveries):toBe(2)
			scene.control.clock = 105.999
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 106
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
		end)
		it("frees the sender at once when the attempt interval is zero and the send in flight is refused", function()
			local scene = rig({ attemptIntervalSec = 0 })
			local nested: { NoteHost.Response } = {}
			scene.control.contactRefusal = "contact_denied"
			scene.control.onPermit = function()
				scene.control.onPermit = nil
				table.insert(nested, scene.service.send(1, 2, "thanks"))
			end
			expect(scene.service.send(1, 2, "greeting").reason):toBe("contact_denied")
			expect(nested):toEqual({ { ok = false, reason = "note_cooldown" } })
			scene.control.contactRefusal = nil
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
		end)
		it("charges the attempt interval when a host operation throws before delivery", function()
			local scene = rig()
			scene.control.permitFails = true
			expect(function()
				scene.service.send(1, 2, "greeting")
			end):toThrowMatching("permit_failed")
			scene.control.permitFails = false
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			local short = rig({ attemptIntervalSec = 1 })
			short.control.permitFails = true
			expect(function()
				short.service.send(1, 2, "greeting")
			end):toThrowMatching("permit_failed")
			short.control.permitFails = false
			expect(short.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
			short.control.clock = 101
			expect(short.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
		end)
		it("starts the cooldown once the note is stored even when the notification throws", function()
			local scene = rig()
			scene.control.notifyFails = true
			expect(function()
				scene.service.send(1, 2, "greeting")
			end):toThrowMatching("notify_failed")
			expect(scene.control.deliveries):toBe(1)
			scene.control.notifyFails = false
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
		end)
		it("measures the cooldown from the clock read when the delivered send began", function()
			local scene = rig()
			scene.control.onDeliver = function()
				scene.control.onDeliver = nil
				scene.control.clock = 102
			end
			assert(scene.service.send(1, 2, "greeting").ok)
			scene.control.clock = 102.5
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
		end)
		it("keeps no cooldown for a sender forgotten while their send was in flight", function()
			local scene = rig()
			scene.control.onDeliver = function()
				scene.control.onDeliver = nil
				scene.service.forget(1)
			end
			assert(scene.service.send(1, 2, "greeting").ok)
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = true, reason = nil })
			expect(scene.service.send(1, 2, "thanks")):toEqual({ ok = false, reason = "note_cooldown" })
		end)
		it("keeps a returning sender's newer send guarded when their forgotten send finishes", function()
			local scene = rig({ attemptIntervalSec = 0 })
			local responses: { NoteHost.Response } = {}
			local parked: { [thread]: boolean } = {}
			scene.control.onDeliver = function()
				if parked[coroutine.running()] then
					coroutine.yield()
				end
			end
			local first = coroutine.create(function()
				table.insert(responses, scene.service.send(1, 2, "greeting"))
			end)
			parked[first] = true
			assert(coroutine.resume(first))
			scene.service.forget(1)
			local second = coroutine.create(function()
				table.insert(responses, scene.service.send(1, 2, "thanks"))
			end)
			parked[second] = true
			assert(coroutine.resume(second))
			assert(coroutine.resume(first))
			expect(responses):toEqual({ { ok = true, reason = nil } })
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "note_cooldown" })
			scene.control.deliverFails = true
			assert(coroutine.resume(second))
			scene.control.deliverFails = false
			expect(responses):toEqual({ { ok = true, reason = nil }, { ok = false, reason = "inbox_full" } })
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			expect(scene.control.deliveries):toBe(2)
		end)
		it("clears a sender's cooldown when the sender is forgotten", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			scene.service.forget(1)
			expect(scene.service.send(1, 2, "greeting").ok):toBe(true)
		end)
		it("refuses the sender themself and anyone outside the recipient list", function()
			local scene = rig()
			expect(scene.service.send(1, 1, "greeting").reason):toBe("recipient_unknown")
			scene.control.clock = 103
			expect(scene.service.send(1, 4, "greeting").reason):toBe("recipient_unknown")
			expect(scene.calls):toEqual({})
		end)
		it("refuses a sender without a display name by that reason and fails closed without a filter", function()
			local scene = rig()
			scene.names[1] = nil
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "name_unavailable" })
			expect(scene.calls):toEqual({})
			local unfiltered = rig({ withoutFilter = true })
			expect(unfiltered.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "notes_unavailable" })
			expect(unfiltered.calls):toEqual({ "permit 1 2" })
			expect(unfiltered.control.deliveries):toBe(0)
		end)
		it("checks contact permission before filtering and stores nothing on either refusal", function()
			local scene = rig()
			scene.control.contactRefusal = "contact_denied"
			scene.control.filterRefusal = "filter_refused"
			expect(scene.service.send(1, 2, "greeting").reason):toBe("contact_denied")
			expect(scene.calls):toEqual({ "permit 1 2" })
			scene.control.contactRefusal = nil
			scene.control.clock = 103
			expect(scene.service.send(1, 2, "thanks").reason):toBe("filter_refused")
			expect(scene.calls):toEqual({ "permit 1 2", "permit 1 2", "filter 1 Thank you" })
			expect(scene.control.deliveries):toBe(0)
			expect(scene.notified):toEqual({})
		end)
		it("reports a failed delivery without notifying or refreshing", function()
			local scene = rig()
			assert(scene.service.refresh(2).ok)
			scene.control.deliverFails = true
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = false, reason = "inbox_full" })
			expect(scene.notified):toEqual({})
			expect(scene.control.inboxReads):toBe(1)
		end)
		it("refreshes a recipient's inbox after delivery only when it is already loaded", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			expect(scene.control.inboxReads):toBe(0)
			expect(scene.service.projection(2).loaded):toBe(false)
			assert(scene.service.refresh(2).ok)
			scene.control.clock += 3
			assert(scene.service.send(1, 2, "thanks").ok)
			expect(scene.control.inboxReads):toBe(2)
			expect(#scene.service.projection(2).notes):toBe(2)
		end)
		it("sends with only the required operations bound", function()
			local scene = rig({ bare = true })
			expect(scene.service.send(1, 2, "greeting")):toEqual({ ok = true, reason = nil })
			assert(scene.service.refresh(2).ok)
			expect(scene.service.projection(2).hidden):toBe(false)
			expect(#scene.service.projection(2).notes):toBe(1)
		end)
	end)
	describe("note host inbox", function()
		it("projects loaded notes with phrase text, label and catalog, frozen", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			assert(scene.service.refresh(2).ok)
			local projected = scene.service.projection(2)
			expect(projected):toEqual({
				available = true,
				hidden = false,
				loaded = true,
				notes = { { id = "note-1", fromName = "One", text = "Hello", read = false } },
				phrases = { { id = "greeting", text = "Hello" }, { id = "thanks", text = "Thank you" } },
				label = "Set phrases",
			})
			expect(table.isfrozen(projected)):toBe(true)
			expect(table.isfrozen(projected.notes)):toBe(true)
			expect(table.isfrozen(projected.notes[1])):toBe(true)
		end)
		it("shows an unloaded inbox as empty until it is refreshed", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			local projected = scene.service.projection(2)
			expect(projected.loaded):toBe(false)
			expect(projected.notes):toEqual({})
			expect(projected.label):toBe("Set phrases")
		end)
		it("hides notes from a reader who may not read them while still offering phrases", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			assert(scene.service.refresh(2).ok)
			scene.control.hidden = true
			local projected = scene.service.projection(2)
			expect(projected):toEqual({
				available = true,
				hidden = true,
				loaded = false,
				notes = {},
				phrases = { { id = "greeting", text = "Hello" }, { id = "thanks", text = "Thank you" } },
				label = "Set phrases",
			})
			expect(table.isfrozen(projected)):toBe(true)
			expect(table.isfrozen(projected.notes)):toBe(true)
		end)
		it("omits notes whose phrase left the catalog and drops notes the liveness rule expires", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			scene.control.clock += 10
			assert(scene.service.send(1, 2, "thanks").ok)
			assert(scene.service.refresh(2).ok)
			scene.phrases.greeting = nil
			expect(scene.service.projection(2).notes):toEqual({
				{ id = "note-2", fromName = "One", text = "Thank you", read = false },
			})
			scene.phrases.greeting = "Hello"
			scene.control.clock = 150
			expect(#scene.service.projection(2).notes):toBe(1)
			scene.control.clock = 160
			expect(scene.service.projection(2).notes):toEqual({})
			expect(scene.service.projection(2).loaded):toBe(true)
		end)
		it("keeps the last loaded inbox when a refresh fails", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			assert(scene.service.refresh(2).ok)
			scene.control.inboxFails = true
			expect(scene.service.refresh(2)):toEqual({ ok = false, reason = "store_unavailable" })
			expect(#scene.service.projection(2).notes):toBe(1)
			expect(scene.service.refresh(3)):toEqual({ ok = false, reason = "store_unavailable" })
			expect(scene.service.projection(3).loaded):toBe(false)
		end)
		it("refreshes on notice only for a loaded inbox and stops after it is forgotten", function()
			local scene = rig()
			scene.service.noticed(2)
			expect(scene.control.inboxReads):toBe(0)
			assert(scene.service.refresh(2).ok)
			scene.service.noticed(2)
			expect(scene.control.inboxReads):toBe(2)
			scene.service.forget(2)
			scene.service.noticed(2)
			expect(scene.control.inboxReads):toBe(2)
			expect(scene.service.projection(2).loaded):toBe(false)
		end)
		it("marks a loaded note read once and answers repeats without another write", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			assert(scene.service.refresh(2).ok)
			expect(scene.service.markRead(2, "note-1")):toEqual({ ok = true, reason = nil })
			expect(scene.service.projection(2).notes[1].read):toBe(true)
			expect(scene.service.markRead(2, "note-1")):toEqual({ ok = true, reason = nil })
			expect(scene.control.marks):toBe(1)
		end)
		it("refuses a note missing from the loaded inbox without asking the store", function()
			local scene = rig()
			assert(scene.service.refresh(2).ok)
			expect(scene.service.markRead(2, "note-9")):toEqual({ ok = false, reason = "note_unknown" })
			expect(scene.control.marks):toBe(0)
		end)
		it("asks the store when the inbox is not loaded and adopts its answer", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			expect(scene.service.markRead(2, "note-9")):toEqual({ ok = false, reason = "note_unknown" })
			expect(scene.service.projection(2).loaded):toBe(false)
			expect(scene.service.markRead(2, "note-1").ok):toBe(true)
			expect(scene.control.marks):toBe(2)
			expect(scene.service.projection(2).loaded):toBe(true)
			expect(scene.service.projection(2).notes[1].read):toBe(true)
		end)
		it("keeps a note unread when the store fails to mark it", function()
			local scene = rig()
			assert(scene.service.send(1, 2, "greeting").ok)
			assert(scene.service.refresh(2).ok)
			scene.control.markFails = true
			expect(scene.service.markRead(2, "note-1")):toEqual({ ok = false, reason = "store_unavailable" })
			expect(scene.service.projection(2).notes[1].read):toBe(false)
			scene.control.markFails = false
			expect(scene.service.markRead(2, "note-1").ok):toBe(true)
		end)
	end)
end
