--!strict

local Actions = require("./social-party-actions")
local PartyHost = require("../party")
local Read = require("../../core/internal/read")
local Receipts = require("../../core/internal/receipts")

type Outcome = PartyHost.PartyOutcome
export type Refusal = { accountId: string, reason: string }

local Roster = {}

function Roster.copy(log: { Refusal }): { Refusal }
	return Read.cloneArray(log, table.clone)
end

function Roster.create(
	ports: Actions.Dependencies,
	logs: { { Refusal } },
	limit: number,
	report: (string, string) -> ()
)
	local rosters: { [string]: { [string]: boolean } } = {}

	local function note(accountId: string, reason: string?)
		if reason then
			local refusal = { accountId = accountId, reason = reason }
			for _, log in logs do
				Receipts.push(log, refusal, limit)
			end
			report(accountId, reason)
		end
	end

	local function sync(outcome: Outcome): Outcome
		local party = outcome.party
		if not outcome.ok or party == nil then
			return outcome
		end
		local partyId = party.partyId
		local current: { [string]: boolean } = {}
		for _, member in if party.disbandedAt == nil then party.members else {} do
			current[member.accountId] = true
		end
		for accountId in rosters[partyId] or {} do
			if not current[accountId] then
				note(accountId, ports.projectPartyMembership(accountId, nil))
			end
		end
		for accountId in current do
			note(accountId, ports.projectPartyMembership(accountId, partyId))
		end
		rosters[partyId] = current
		if ports.projectPartySnapshot ~= nil then
			local refusal = ports.projectPartySnapshot(party)
			for accountId in if refusal then current else {} do
				note(accountId, refusal)
			end
		end
		return outcome
	end

	return {
		note = note,
		synced = function(operation: (unknown) -> Outcome): (unknown) -> Outcome
			return function(request: unknown): Outcome
				return sync(operation(request))
			end
		end,
		sync = sync,
	}
end

return table.freeze(Roster)
