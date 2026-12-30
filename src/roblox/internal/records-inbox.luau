--!strict

local Notes = require("../../core/social/notes")
local Ops = require("./social-ops")
local ResultEnvelope = require("../../kernel/result")
local StorePort = require("../../kernel/store")

type Store = StorePort.Port
export type InboxCore = {
	emptyState: (unknown) -> Notes.State?,
	projectState: (unknown) -> Notes.State?,
	deliver: (unknown, unknown, unknown) -> Notes.Result,
	markRead: (unknown, unknown) -> Notes.Result,
}
export type InboxDependencies = {
	store: Store,
	keyFor: (number) -> string,
	clock: () -> number,
	guid: () -> string,
	core: InboxCore,
	invalid: string,
}
export type InboxResult = { ok: boolean, notes: { Notes.Note }?, reason: string? }
export type Inbox = {
	read inbox: (number) -> InboxResult,
	read deliver: (number, string, number, string) -> InboxResult,
	read markRead: (number, string) -> InboxResult,
}
local function refused(reason: string): InboxResult
	return { ok = false, notes = nil, reason = reason }
end

return function(deps: InboxDependencies)
	local function stateOf(current: unknown, userId: number): Notes.State?
		return if current == nil then deps.core.emptyState(userId) else deps.core.projectState(current)
	end

	local function projected(state: Notes.State?): InboxResult
		return if state == nil then refused(deps.invalid) else { ok = true, notes = state.notes, reason = nil }
	end

	local function update(userId: number, step: (Notes.State) -> Notes.Result): InboxResult
		local settled = Ops.transact(
			deps.store,
			deps.keyFor,
			userId,
			function(current: unknown): Ops.Decision<Notes.State>
				local state = stateOf(current, userId)
				if state == nil then
					return { write = nil, refusal = deps.invalid }
				end
				local stepped = step(state)
				if not stepped.ok then
					return { write = nil, refusal = stepped.reason }
				end
				return if stepped.changed
					then { write = stepped.state }
					else { write = nil, keep = stepped.state ~= nil, held = stepped.state }
			end
		)
		if not settled.ok then
			return refused(settled.reason or "not_durable")
		end
		return projected(if settled.kept then settled.held else deps.core.projectState(settled.value))
	end

	local function inbox(userId: number): InboxResult
		local outcome = deps.store.read(deps.keyFor(userId))
		if not outcome.ok then
			return refused(ResultEnvelope.reason(outcome) or "not_durable")
		end
		return projected(stateOf(outcome.value, userId))
	end

	local function deliver(fromUserId: number, fromName: string, toUserId: number, phraseId: string): InboxResult
		if fromUserId == toUserId then
			return refused("self_target")
		end
		local noteId = deps.guid()
		local sentAtSec = deps.clock()
		return update(toUserId, function(state: Notes.State): Notes.Result
			return deps.core.deliver(state, {
				noteId = noteId,
				fromUserId = fromUserId,
				fromName = fromName,
				phraseId = phraseId,
			}, sentAtSec)
		end)
	end

	local function markRead(userId: number, noteId: string): InboxResult
		return update(userId, function(state: Notes.State): Notes.Result
			return deps.core.markRead(state, noteId)
		end)
	end

	return { inbox = inbox, deliver = deliver, markRead = markRead }
end
