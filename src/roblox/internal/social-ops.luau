--!strict

local Codec = require("../../kernel/codec")
local Group = require("../../core/social/group")
local Result = require("../../kernel/result")
local Store = require("../../kernel/store")
local Value = require("../../kernel/value")

export type Decision<T> = { read write: unknown, read refusal: string?, read keep: boolean?, read held: T? }
export type Settled<T> = {
	read ok: boolean,
	read kept: boolean,
	read held: T?,
	read value: unknown,
	read reason: string?,
}
export type Refused = { ok: false, state: nil, replayed: boolean, reason: string }
export type Seat<M> = { ok: boolean, membership: M?, reason: string? }
export type Seating<M> = {
	read claimMembership: (number, string) -> Seat<M>,
	read confirmMembership: (number, string) -> Seat<M>,
}
export type Relate = (number, { number }, number) -> Group.Relations?
export type Admission = {
	read groupId: string,
	read realmId: string,
	read members: { read [number]: { read userId: number } },
	read prefer: number?,
	read inviterUserId: number,
	read candidateUserId: number,
	read accepting: boolean,
	read nowSec: number,
	read realmFor: (number) -> string?,
	read relationsFor: Relate?,
	read mayInvite: (number) -> boolean,
}
export type Admit = (unknown, unknown, unknown, Group.Authority?) -> Group.Decision

local Ops = {}

function Ops.callable(raw: Value.Raw?, ...: string): boolean
	for _, name in { ... } do
		if raw == nil or type(raw[name]) ~= "function" then
			return false
		end
	end
	return raw ~= nil
end

function Ops.storable(raw: unknown): boolean
	return Ops.callable(Value.raw(raw), "read", "update")
end

function Ops.refused(reason: string): Refused
	return { ok = false, state = nil, replayed = false, reason = reason }
end

function Ops.transact<K, T>(store: Store.Port, keyFor: (K) -> string, id: K, decide: (unknown) -> Decision<T>): Settled<T>
	local last: Decision<T>? = nil
	local expected: Result.Result<unknown> = Result.ok(nil)
	local outcome = store.update(keyFor(id), function(current: unknown): unknown
		last = nil
		local decision = decide(current)
		last = decision
		if decision.keep then
			expected = Codec.copyData(current)
		end
		return decision.write
	end)
	local decision = last
	if decision ~= nil and decision.keep then
		local observed = Store.confirm(store, keyFor(id), expected)
		return {
			ok = observed.ok,
			kept = true,
			held = if observed.ok then decision.held else nil,
			value = nil,
			reason = Result.reason(observed),
		}
	end
	return {
		ok = outcome.ok,
		kept = false,
		held = nil,
		value = if outcome.ok then outcome.value else nil,
		reason = (decision and decision.refusal) or Result.reason(outcome),
	}
end

function Ops.confirmSeat<M>(records: Seating<M>, userId: number, fellowshipId: string): (Seat<M>, boolean)
	local confirmed = records.confirmMembership(userId, fellowshipId)
	if confirmed.ok or confirmed.reason ~= "membership_moved" then
		return confirmed, false
	end
	local reclaimed = records.claimMembership(userId, fellowshipId)
	return if reclaimed.ok then records.confirmMembership(userId, fellowshipId) else reclaimed, true
end

function Ops.userIds(members: { read [number]: { read userId: number } }): { number }
	local ids: { number } = {}
	for _, member in members do
		table.insert(ids, member.userId)
	end
	return ids
end

function Ops.audience(userId: number, members: { read [number]: { read userId: number } }): { number }
	local audience: { number } = { userId }
	for _, member in members do
		if member.userId ~= userId then
			table.insert(audience, member.userId)
		end
	end
	return audience
end

function Ops.relations(relationsFor: Relate?, userId: number, others: { number }, nowSec: number): Group.Relations?
	return if relationsFor == nil then nil else relationsFor(userId, others, nowSec)
end

function Ops.admission(admit: Admit, request: Admission): Group.Decision
	local candidate, nowSec, accepting = request.candidateUserId, request.nowSec, request.accepting
	local memberRelations: { Group.Relations } = {}
	local memberIds: { number } = {}
	local named: number? = nil
	for _, member in request.members do
		table.insert(memberIds, member.userId)
		local relations = Ops.relations(request.relationsFor, member.userId, { candidate }, nowSec)
		if relations ~= nil then
			table.insert(memberRelations, relations)
			if member.userId == request.prefer or named == nil then
				named = member.userId
			end
		end
	end
	local own = Ops.relations(request.relationsFor, candidate, memberIds, nowSec)
	if accepting and named == nil then
		if request.relationsFor == nil then
			return { ok = true, reason = nil }
		end
		return if own == nil
			then { ok = false, reason = "relations_missing" }
			else Group.subjectAllows(own, candidate, memberIds)
	end
	local decision = admit(
		{ members = memberRelations, subject = own },
		{
			groupId = request.groupId,
			inviterUserId = if accepting and named ~= nil then named else request.inviterUserId,
			candidateUserId = candidate,
		},
		nowSec,
		{
			validate = function(
				groupId: string,
				operation: string,
				inviter: number,
				invited: number,
				_at: number
			): boolean
				if
					groupId ~= request.groupId
					or operation ~= "admit"
					or request.realmFor(invited) ~= request.realmId
				then
					return false
				end
				return accepting or (request.mayInvite(inviter) and request.realmFor(inviter) == request.realmId)
			end,
		}
	)
	return if decision.ok and own ~= nil then Group.subjectAllows(own, candidate, memberIds) else decision
end

return table.freeze(Ops)
