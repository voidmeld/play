--!strict

local Deletion = require("../../core/identity/deletion")
local Fields = require("../../core/internal/fields")
local Ledgers = require("./deletion-ledger")
local Ops = require("./account-ops")
local Restoration = require("./deletion-restoration")
local Roster = require("../../core/identity/roster")
local Transition = require("../../core/internal/transition")

local OPEN_PHASES = Fields.set("prepared")

return function<E>(host: Restoration.Host<E>, repayAll: (number) -> boolean)
	local aggregate, accounts, keeper, now = host.account, host.accounts, host.persistence, host.now
	local roster, transaction = Roster.create(host.policy), Deletion.create(host.policy)

	return function(need: Ops.Need, stop: Ops.Stop, userId: number, characterId: string): Deletion.State
		repayAll(userId)
		local account = need(accounts.load(userId))
		local pending = account.activeDeletion
		local live: Ops.Live<E, Deletion.State>
		if pending == false then
			stop(if account.activeCreation ~= false then "creation_in_progress" else nil)
			local characters = account.roster.characters
			local row = characters[need(Ops.indexOf(characters, characterId), "character_absent")]
			local operationId = need(host.identify(), "identity_generation_failed")
			local lease = need(accounts.acquire(userId, operationId))
			local prepared = transaction.prepare(nil, {
				userId = userId,
				operationId = operationId,
				characterId = row.characterId,
				displayName = row.displayName,
				requestedAtUnix = now(),
				fence = lease.fence,
				leaseRevision = lease.revision,
			})
			stop(if prepared.ok then nil else prepared.reason)
			local opened = need(prepared.state)
			local desired = need(aggregate.transitionDeletion(account, opened))
			live = { account = need(accounts.swap(account, desired)), state = opened }
		else
			local state = need(transaction.validate(pending), "account_readback_invalid")
			stop(if state.characterId ~= characterId then "deletion_in_progress" else nil)
			live = { account = account, state = state }
		end

		local saga = Ops.saga({
			userId = userId,
			ledger = accounts,
			live = live,
			held = function(state: Deletion.State): Transition.Phased
				return state
			end,
			open = OPEN_PHASES,
			transition = aggregate.transitionDeletion,
			clear = aggregate.clearDeletionTerminal,
			takeover = transaction.takeover,
			requestRollback = transaction.requestRollback,
			need = need,
			stop = stop,
		})

		local function witness(): unknown
			local state = live.state
			return {
				characterId = state.characterId,
				operationId = state.operationId,
				fingerprint = state.fingerprint,
				fence = state.fence,
				atUnix = now(),
			}
		end

		local function entomb(): string?
			local held, state = live.account, live.state
			local index = Ops.indexOf(held.roster.characters, state.characterId)
			if index == nil then
				return "character_absent"
			end
			local written = keeper.entombCharacter(userId, {
				schemaVersion = Ledgers.SCHEMA_VERSION,
				userId = userId,
				characterId = state.characterId,
				deletedAtUnix = now(),
				operationId = state.operationId,
				fingerprint = state.fingerprint,
				fence = state.fence,
				character = held.roster.characters[index],
				profile = held.profiles[index],
				receipt = held.receipts[index],
			})
			return Ops.refusal(written, "tombstone_write_failed")
		end

		local function unwind(reason: string)
			saga.unwind(reason, function()
				stop(Ops.refusal(keeper.restoreCharacter(witness()), "persistence_restore_failed"))
				stop(Restoration.lifted(keeper, userId, live.state.characterId))
			end)
		end

		local function rollback(reason: string?)
			if reason == nil then
				return
			end
			saga.rollback(reason, nil, function(): Deletion.Result
				return transaction.observeRollback(live.state, saga.receipt("aborted"))
			end)
			unwind(reason)
		end

		if live.state.phase == "prepared" then
			saga.lease()
			rollback(entomb())
			rollback(Ops.refusal(keeper.retireCharacter(witness()), "persistence_retire_failed"))
			local base = live.account.roster
			local removedOk, removed = pcall(roster.removeStored, base, live.state.characterId)
			if not removedOk then
				rollback("character_absent")
			end
			local event = saga.event({ base = base, readback = removed })
			rollback(saga.apply(transaction.observeRoster(live.state, event)))
		end
		if live.state.phase == "rolling_back" then
			rollback("deletion_aborted")
		end
		if live.state.phase == "aborted" then
			unwind("deletion_aborted")
		end
		if live.state.phase == "roster_removed" then
			saga.lease()
			local state = live.state
			stop(accounts.vacate(state.displayName, userId, state.characterId, "name_readback_invalid"))
			saga.lease()
			stop(saga.apply(transaction.observeNameRelease(live.state, saga.event({ readbackReceived = true }))))
		end
		if live.state.phase == "name_released" then
			saga.lease()
			saga.release()
			stop(saga.apply(transaction.observeLeaseRelease(live.state, saga.receipt("released"))))
		end
		stop(if live.state.phase ~= "lease_released" then "deletion_incomplete" else nil)
		saga.clear()
		return live.state
	end
end
