--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Party = {
	realmId: string,
	leaderId: string,
	characterId: string,
	connected: boolean,
	absentSinceSec: number?,
	closed: boolean?,
}
export type Unit = { partyId: string, joinedAtSec: number, membershipRevision: number }
export type Invite = { byPartyId: string, expiresAtSec: number }
export type Transfer = { partyId: string, expiresAtSec: number }
export type Order = { kind: string, objectiveId: string, byPartyId: string, byActorId: string?, atSec: number }
export type State = {
	schemaVersion: number,
	warbandId: string,
	realmId: string,
	revision: number,
	lastClockSec: number,
	units: { Unit },
	commanderPartyId: string?,
	commanderAbsentSinceSec: number?,
	assistants: { string },
	invites: { [string]: Invite },
	transfer: Transfer?,
	order: Order?,
	rallyObjectiveId: string?,
	targetObjectiveId: string?,
	rallyByActorId: string?,
	targetByActorId: string?,
}
export type Event = {
	kind: string,
	actorPartyId: string,
	actorId: string,
	expectedRevision: number,
	targetPartyId: string?,
	membershipRevision: number?,
	orderKind: string?,
	objectiveId: string?,
}
export type Parties = { [string]: Party }
export type Result = { ok: boolean, state: State?, reason: string? }

export type Config = {
	maxParties: number,
	inviteSeconds: number,
	transferSeconds: number,
	successionSeconds: number,
	orders: { [string]: boolean },
	realms: { [string]: boolean },
	maxId: number,
	maxInteger: number,
	maxAssistants: number,
}

local need, check = Read.need, Read.check

local UNIT_FIELDS = Fields.set("partyId", "joinedAtSec", "membershipRevision")
local INVITE_FIELDS = Fields.set("byPartyId", "expiresAtSec")
local TRANSFER_FIELDS = Fields.set("partyId", "expiresAtSec")
local ORDER_FIELDS = Fields.set("kind", "objectiveId", "byPartyId", "byActorId", "atSec")
local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"warbandId",
	"realmId",
	"revision",
	"lastClockSec",
	"units",
	"commanderPartyId",
	"commanderAbsentSinceSec",
	"assistants",
	"invites",
	"transfer",
	"order",
	"rallyObjectiveId",
	"targetObjectiveId",
	"rallyByActorId",
	"targetByActorId"
)

local function unitIndex(state: State, partyId: string): number?
	return Read.indexOf(state.units, function(unit: Unit): boolean
		return unit.partyId == partyId
	end)
end

local function unitOf(state: State, partyId: string): Unit?
	local index = unitIndex(state, partyId)
	return if index ~= nil then state.units[index] else nil
end

local function copy(state: State): State
	local copied = table.clone(state)
	copied.units = Read.cloneArray(state.units, table.clone)
	copied.assistants = table.clone(state.assistants)
	copied.invites = table.clone(state.invites)
	return copied
end

local function successor(state: State, parties: Parties): string?
	local best: Unit? = nil
	for _, unit in state.units do
		local party = parties[unit.partyId]
		if party ~= nil and party.connected then
			local prior = if best ~= nil then parties[best.partyId] else nil
			if
				best == nil
				or unit.joinedAtSec < best.joinedAtSec
				or (unit.joinedAtSec == best.joinedAtSec and prior ~= nil and party.characterId < prior.characterId)
			then
				best = unit
			end
		end
	end
	return if best ~= nil then best.partyId else nil
end

local function command(state: State, partyId: string): boolean
	return state.commanderPartyId == partyId or table.find(state.assistants, partyId) ~= nil
end

local function dismiss(state: State, partyId: string)
	local index = table.find(state.assistants, partyId)
	if index ~= nil then
		table.remove(state.assistants, index)
	end
end

local function install(state: State, partyId: string)
	state.commanderPartyId = partyId
	state.commanderAbsentSinceSec = nil
	state.transfer = nil
	dismiss(state, partyId)
end

local function refused(reason: string): Result
	return { ok = false, reason = reason }
end

local System = {}

function System.warband(config: Config)
	local Core = {}
	Core.MAX_PARTIES = config.maxParties
	Core.INVITE_SECONDS = config.inviteSeconds
	Core.TRANSFER_SECONDS = config.transferSeconds
	Core.SUCCESSION_SECONDS = config.successionSeconds
	Core.ORDERS = table.freeze(table.clone(config.orders))
	local REALMS = table.freeze(table.clone(config.realms))

	local function text(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function integer(value: unknown): number?
		return if type(value) == "number"
				and value >= 0
				and value < config.maxInteger
				and value % 1 == 0
			then value
			else nil
	end

	local function readInvite(value: unknown): Invite?
		local raw = need(Value.record(value, INVITE_FIELDS, false, false))
		return { byPartyId = need(text(raw.byPartyId)), expiresAtSec = need(integer(raw.expiresAtSec)) }
	end

	local function readTransfer(value: unknown): Transfer?
		local raw = need(Value.record(value, TRANSFER_FIELDS, false, false))
		return { partyId = need(text(raw.partyId)), expiresAtSec = need(integer(raw.expiresAtSec)) }
	end

	local function readOrder(value: unknown): Order?
		local raw = need(Value.record(value, ORDER_FIELDS, false, false))
		return {
			kind = need(Read.known(Core.ORDERS, raw.kind)),
			objectiveId = need(text(raw.objectiveId)),
			byPartyId = need(text(raw.byPartyId)),
			byActorId = Read.optional(raw.byActorId, text),
			atSec = need(integer(raw.atSec)),
		}
	end

	local function readState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			check(raw.schemaVersion == 1)
			local seen: { [string]: boolean } = {}
			local units = Read.records(raw.units, Core.MAX_PARTIES, UNIT_FIELDS, function(row): Unit
				local partyId = need(text(row.partyId))
				check(not seen[partyId])
				seen[partyId] = true
				return {
					partyId = partyId,
					joinedAtSec = need(integer(row.joinedAtSec)),
					membershipRevision = need(integer(row.membershipRevision)),
				}
			end, false)
			local function member(partyId: unknown): string?
				return Read.known(seen, partyId)
			end
			local commanderPartyId = Read.optional(raw.commanderPartyId, member)
			local assistants = need(Read.arrayOf(raw.assistants, config.maxAssistants, member, false))
			for index, id in assistants do
				check(id ~= commanderPartyId and table.find(assistants, id) == index)
			end
			return {
				schemaVersion = 1,
				warbandId = need(text(raw.warbandId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				revision = need(integer(raw.revision)),
				lastClockSec = need(integer(raw.lastClockSec)),
				units = units,
				commanderPartyId = commanderPartyId,
				commanderAbsentSinceSec = Read.optional(raw.commanderAbsentSinceSec, integer),
				assistants = assistants,
				invites = need(Read.mapOf(Value.raw(raw.invites), math.huge, text, readInvite)),
				transfer = Read.optional(raw.transfer, readTransfer),
				order = Read.optional(raw.order, readOrder),
				rallyObjectiveId = Read.optional(raw.rallyObjectiveId, text),
				targetObjectiveId = Read.optional(raw.targetObjectiveId, text),
				rallyByActorId = Read.optional(raw.rallyByActorId, text),
				targetByActorId = Read.optional(raw.targetByActorId, text),
			}
		end)
	end

	function Core.project<T>(value: T): T?
		return if readState(value) == nil then nil else value
	end

	function Core.found(
		warbandId: string,
		partyId: string,
		party: Party,
		membershipRevision: number,
		now: number
	): Result
		local state: State = {
			schemaVersion = 1,
			warbandId = warbandId,
			realmId = party.realmId,
			revision = 1,
			lastClockSec = now,
			units = { { partyId = partyId, joinedAtSec = now, membershipRevision = membershipRevision } },
			commanderPartyId = partyId,
			assistants = {},
			invites = {},
		}
		if
			text(party.leaderId) == nil
			or text(party.characterId) == nil
			or not party.connected
			or readState(state) == nil
		then
			return refused("warband_invalid")
		end
		return { ok = true, state = state }
	end

	local function observe(state: State, parties: Parties, now: number): boolean
		local pruned, removedCommander = false, false
		for index = #state.units, 1, -1 do
			local id = state.units[index].partyId
			local party = parties[id]
			if party ~= nil and party.closed then
				table.remove(state.units, index)
				dismiss(state, id)
				if state.commanderPartyId == id then
					state.commanderPartyId = nil
					state.commanderAbsentSinceSec = now
					removedCommander = true
				end
				if state.transfer ~= nil and state.transfer.partyId == id then
					state.transfer = nil
				end
				pruned = true
			end
		end
		local commander = if state.commanderPartyId ~= nil then parties[state.commanderPartyId] else nil
		if commander ~= nil and commander.connected then
			state.commanderAbsentSinceSec = nil
			return pruned
		end
		local absentSince = state.commanderAbsentSinceSec
			or (if commander ~= nil then commander.absentSinceSec else nil)
			or now
		state.commanderAbsentSinceSec = absentSince
		if removedCommander or now - absentSince >= Core.SUCCESSION_SECONDS then
			local id = successor(state, parties)
			if id ~= nil then
				install(state, id)
			end
		end
		return pruned
	end

	local function apply(state: State, event: Event, parties: Parties, now: number): string?
		local kind, actorPartyId, target = event.kind, event.actorPartyId, event.targetPartyId
		local actor = parties[actorPartyId]
		if actor == nil or not actor.connected or actor.leaderId ~= event.actorId then
			return "warband_not_leader"
		elseif actor.realmId ~= state.realmId then
			return "warband_wrong_realm"
		end
		local enlisted = unitOf(state, actorPartyId) ~= nil
		if kind == "accept" then
			local invite, membershipRevision = state.invites[actorPartyId], integer(event.membershipRevision)
			if
				invite == nil
				or invite.expiresAtSec <= now
				or not command(state, invite.byPartyId)
				or enlisted
				or #state.units >= Core.MAX_PARTIES
				or membershipRevision == nil
			then
				return "warband_invite_invalid"
			end
			table.insert(
				state.units,
				{ partyId = actorPartyId, joinedAtSec = now, membershipRevision = membershipRevision }
			)
			state.invites[actorPartyId] = nil
		elseif not enlisted then
			return "warband_not_member"
		elseif kind == "invite" then
			local recipient = if target ~= nil then parties[target] else nil
			if not command(state, actorPartyId) then
				return "warband_not_command"
			elseif
				target == nil
				or recipient == nil
				or not recipient.connected
				or recipient.realmId ~= state.realmId
				or unitOf(state, target) ~= nil
			then
				return "warband_invite_invalid"
			end
			state.invites[target] = { byPartyId = actorPartyId, expiresAtSec = now + Core.INVITE_SECONDS }
		elseif kind == "leave" or kind == "remove" then
			if kind == "remove" and state.commanderPartyId ~= actorPartyId then
				return "warband_not_commander"
			end
			local removed = if kind == "leave" then actorPartyId else target
			local index = if removed == nil then nil else unitIndex(state, removed)
			if removed == nil or index == nil then
				return "warband_not_member"
			end
			table.remove(state.units, index)
			dismiss(state, removed)
			if state.commanderPartyId == removed then
				state.commanderPartyId = successor(state, parties)
				state.commanderAbsentSinceSec = if state.commanderPartyId == nil then now else nil
				state.transfer = nil
				if state.commanderPartyId ~= nil then
					dismiss(state, state.commanderPartyId)
				end
			end
		elseif kind == "assistant" or kind == "transfer" then
			if state.commanderPartyId ~= actorPartyId then
				return "warband_not_commander"
			elseif target == nil or target == state.commanderPartyId or unitOf(state, target) == nil then
				return "warband_not_member"
			end
			if kind == "transfer" then
				state.transfer = { partyId = target, expiresAtSec = now + Core.TRANSFER_SECONDS }
			elseif table.find(state.assistants, target) ~= nil then
				dismiss(state, target)
			elseif #state.assistants < config.maxAssistants then
				table.insert(state.assistants, target)
			else
				return "warband_assistants_full"
			end
		elseif kind == "accept_transfer" then
			local transfer = state.transfer
			if transfer == nil or transfer.partyId ~= actorPartyId or transfer.expiresAtSec <= now then
				return "warband_transfer_invalid"
			end
			install(state, actorPartyId)
		elseif kind == "order" or kind == "rally" or kind == "marker" then
			local objectiveId = text(event.objectiveId)
			if not command(state, actorPartyId) then
				return "warband_not_command"
			elseif objectiveId == nil then
				return "warband_objective_invalid"
			end
			if kind == "order" then
				if event.orderKind == nil or not Core.ORDERS[event.orderKind] then
					return "warband_order_invalid"
				end
				state.order = {
					kind = event.orderKind,
					objectiveId = objectiveId,
					byPartyId = actorPartyId,
					byActorId = event.actorId,
					atSec = now,
				}
			elseif kind == "rally" then
				state.rallyObjectiveId, state.rallyByActorId = objectiveId, event.actorId
			else
				state.targetObjectiveId, state.targetByActorId = objectiveId, event.actorId
			end
		else
			return "warband_command_invalid"
		end
		return nil
	end

	function Core.transition(previous: State, event: Event, parties: Parties, now: number): Result
		if readState(previous) == nil or integer(now) == nil or now < previous.lastClockSec then
			return refused("warband_invalid")
		end
		local observing = event.kind == "observe"
		if not observing and event.expectedRevision ~= previous.revision then
			return refused("warband_stale")
		end
		local state = copy(previous)
		local pruned = observe(state, parties, now)
		local refusal: string? = if observing then nil else apply(state, event, parties, now)
		if refusal ~= nil then
			return refused(refusal)
		end
		if
			observing
			and not pruned
			and state.commanderPartyId == previous.commanderPartyId
			and state.commanderAbsentSinceSec == previous.commanderAbsentSinceSec
		then
			return { ok = true, state = previous }
		end
		state.lastClockSec = now
		state.revision += 1
		return { ok = true, state = state }
	end

	function Core.read(value: unknown): State?
		return readState(value)
	end

	Core.unitOf = unitOf
	Core.command = command

	return SocialShape.freezeDeep(Core)
end

return table.freeze(System)
