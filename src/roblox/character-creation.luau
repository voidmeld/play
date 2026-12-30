--!strict

local Account = require("../core/identity/account")
local AccountLease = require("../core/identity/account-lease")
local Creation = require("../core/identity/creation")
local Fields = require("../core/internal/fields")
local NameRecord = require("../core/identity/name-record")
local Ops = require("./internal/account-ops")
local Policy = require("../core/identity/policy")
local Read = require("../core/internal/read")
local Repositories = require("./internal/creation-repository")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Shape = require("../core/internal/shape")
local Transition = require("../core/internal/transition")
local Value = require("../kernel/value")

type Lease = AccountLease.Lease
type Names = NameRecord.Record
type CreationState = Creation.State

export type StoreOutcome = Repositories.StoreOutcome
export type Store = Repositories.Store
export type Amend = Repositories.Amend
export type Repository<E> = Repositories.Repository<E>
export type Ledger<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type RepositoryDependencies = Repositories.RepositoryDependencies
export type Choice = {
	read displayName: string,
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Created = Choice & { read characterId: string }
export type Catalog<S> = {
	read name: ((string) -> string?)?,
	read offered: (Choice) -> boolean,
	read present: (Created) -> S?,
}
export type Refused = { read ok: false, read error: string, read selection: nil? }
export type Accepted<S> = { read ok: true, read error: nil?, read selection: S }
export type Outcome<S> = Refused | Accepted<S>
export type Authority<S> = {
	read submit: (unknown, unknown) -> Outcome<S>,
	read lookup: (unknown, unknown) -> Outcome<S>,
}
export type AuthorityDependencies<E> = {
	read repository: Ledger<E>,
	read now: () -> number,
	read identity: () -> (string, string),
	read approveName: (number, string) -> (boolean, string?),
}
export type AccountKernel<E> = Repositories.AccountKernel<E>
export type Config<E, S> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read catalog: Catalog<S>?,
	read accountLeaseSeconds: number?,
	read revive: ((unknown) -> unknown)?,
	read upgrade: ((Account.Account<E>) -> unknown)?,
	read preserve: ((Account.Account<E>, Account.Account<E>) -> unknown)?,
}
export type Family<E, S> = {
	read ACCOUNT_LEASE_SECONDS: number,
	read repository: (RepositoryDependencies) -> (Repository<E>?, string?),
	read authority: (AuthorityDependencies<E>) -> (Authority<S>?, string?),
}

local AUTHORITY_FIELDS = Fields.set("repository", "now", "identity", "approveName")
local CATALOG_FIELDS = Fields.set("name", "offered", "present")
local REQUEST_FIELDS = Fields.set("name", "realmId", "peopleId", "classId", "appearancePresetId")
local OPEN_PHASES = Fields.set("prepared", "name_owned", "profile_prepared")
local LEDGER_METHODS = {
	"loadAccount",
	"compareAndSwapAccount",
	"claimName",
	"releaseName",
	"acquireAccountLease",
	"releaseAccountLease",
}

local function create<E, S>(config: Config<E, S>): Family<E, S>
	local leaseSeconds = config.accountLeaseSeconds or 180
	assert(Ops.owner(leaseSeconds) ~= nil, "character-creation accountLeaseSeconds must be positive")
	local aggregate = config.account
	local transaction = Creation.create(config.policy)
	local names = NameRecord.create(config.policy)
	local roster = Roster.create(config.policy)

	local function repository(raw: RepositoryDependencies): (Repository<E>?, string?)
		if not Repositories.accepts(raw) then
			return nil, "dependencies_invalid"
		end
		return Repositories.create(raw, config, names), nil
	end

	local function authority(raw: AuthorityDependencies<E>): (Authority<S>?, string?)
		if
			Value.record(raw, AUTHORITY_FIELDS, true) == nil
			or Value.hasMetatable(raw.repository)
			or not Ops.methods(raw.repository, LEDGER_METHODS)
			or type(raw.now) ~= "function"
			or type(raw.identity) ~= "function"
			or type(raw.approveName) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local catalog = config.catalog
		if
			catalog == nil
			or Value.record(catalog, CATALOG_FIELDS) == nil
			or type(catalog.offered) ~= "function"
			or type(catalog.present) ~= "function"
			or (catalog.name ~= nil and type(catalog.name) ~= "function")
		then
			return nil, "catalog_invalid"
		end
		local repo, now, identity, approveName = raw.repository, raw.now, raw.identity, raw.approveName
		local normalize = catalog.name
			or function(name: string): string?
				local ok, normalized = config.policy.validateName(name)
				return if ok then normalized else nil
			end
		local ledger = Ops.ledger({
			repository = repo,
			validate = aggregate.validate,
			equal = aggregate.equal,
			validateName = names.validate,
			strict = true,
			now = now,
			leaseSeconds = leaseSeconds,
		})

		local function refused(reason: string?): Outcome<S>
			local out: Refused = { ok = false, error = reason or "authority_refused", selection = nil }
			return table.freeze(out)
		end

		local function presented(state: Created): Outcome<S>
			local selection = catalog.present({
				characterId = state.characterId,
				displayName = state.displayName,
				realmId = state.realmId,
				peopleId = state.peopleId,
				classId = state.classId,
				appearancePresetId = state.appearancePresetId,
			})
			if selection == nil then
				return refused("invalid_authorship")
			end
			local out: Accepted<S> = { ok = true, error = nil, selection = selection }
			return table.freeze(out)
		end

		local function chosen(requestValue: unknown): Choice?
			return Read.from(Value.record(requestValue, REQUEST_FIELDS, true), function(request): Choice
				local need = Read.need
				local name = need(Shape.string(request.name))
				local choice = {
					realmId = need(Shape.string(request.realmId)),
					peopleId = need(Shape.string(request.peopleId)),
					classId = need(Shape.string(request.classId)),
					appearancePresetId = need(Shape.string(request.appearancePresetId)),
					displayName = need(Shape.string(normalize(name))),
				}
				return table.freeze(choice)
			end)
		end

		local function submitted(need: Ops.Need, stop: Ops.Stop, rawUserId: unknown, requestValue: unknown): Outcome<S>
			local userId = need(Ops.owner(rawUserId), "identity_invalid")
			local choice = need(chosen(requestValue), "invalid_authorship")
			if catalog.offered(choice) ~= true then
				return refused("invalid_authorship")
			end
			local approved, moderationReason = approveName(userId, choice.displayName)
			if approved ~= true then
				return refused(moderationReason or "name_filter_unavailable")
			end
			local account = need(ledger.load(userId))
			local active = account.activeCreation
			local live: Ops.Live<E, CreationState>
			if active == false then
				local replay = aggregate.receiptFor(account, choice)
				if replay ~= nil then
					return presented(replay)
				end
				local characterId, operationId = identity()
				if type(characterId) ~= "string" or type(operationId) ~= "string" then
					return refused("identity_generation_failed")
				end
				local lease = need(ledger.acquire(userId, operationId))
				local prepared = transaction.prepare(nil, {
					userId = userId,
					operationId = operationId,
					characterId = characterId,
					displayName = choice.displayName,
					realmId = choice.realmId,
					peopleId = choice.peopleId,
					classId = choice.classId,
					appearancePresetId = choice.appearancePresetId,
					createdAtUnix = now(),
					fence = lease.fence,
					leaseRevision = lease.revision,
				})
				if not prepared.ok then
					return refused(prepared.reason)
				end
				local desired = need(aggregate.transition(account, prepared.state))
				live = { account = need(ledger.swap(account, desired)), state = prepared.state }
			else
				local pending = need(transaction.validate(active), "account_readback_invalid")
				if
					pending.displayName ~= choice.displayName
					or pending.realmId ~= choice.realmId
					or pending.peopleId ~= choice.peopleId
					or pending.classId ~= choice.classId
					or pending.appearancePresetId ~= choice.appearancePresetId
				then
					return refused("receipt_conflict")
				end
				live = { account = account, state = pending }
			end

			local saga = Ops.saga({
				userId = userId,
				ledger = ledger,
				live = live,
				held = function(state: CreationState): Transition.Phased
					return state
				end,
				open = OPEN_PHASES,
				transition = aggregate.transition,
				clear = aggregate.clearTerminal,
				takeover = transaction.takeover,
				requestRollback = transaction.requestRollback,
				need = need,
				stop = stop,
			})

			local function rollback(reason: string?)
				if reason == nil then
					return
				end
				saga.rollback(reason, function()
					local state = live.state
					if state.rollbackNeedsNameRelease then
						saga.lease()
						stop(ledger.vacate(state.displayName, state.userId, state.characterId, reason))
					end
				end, function(): Creation.Result
					return transaction.observeRollback(
						live.state,
						saga.event({
							profileReadback = saga.stamped("aborted"),
							nameReadbackReceived = live.state.rollbackNeedsNameRelease,
						})
					)
				end)
				saga.unwind(reason)
			end

			if live.state.phase == "prepared" then
				saga.lease()
				local plan = need(transaction.plan(live.state), "authority_callback_failed")
				local claimed, claimReason = Ops.valueOf(repo.claimName(plan.claim), true, "name_readback_invalid")
				if claimReason == "name_taken" or claimReason == "revision_exhausted" then
					rollback(claimReason)
				end
				stop(claimReason)
				local claim = need(names.validate(claimed), "name_readback_invalid").claim
				if claim == false then
					return refused("name_readback_invalid")
				end
				saga.lease()
				local observed = transaction.observeName(live.state, saga.event({ readback = claim }))
				rollback(observed.reason)
				stop(saga.apply(observed))
			end
			if live.state.phase == "rolling_back" then
				rollback("creation_aborted")
			end
			if live.state.phase == "aborted" then
				saga.unwind("creation_aborted")
			end
			if live.state.phase == "name_owned" then
				saga.lease()
				rollback(saga.apply(transaction.observeProfile(live.state, saga.receipt("prepared"))))
			end
			if live.state.phase == "profile_prepared" then
				saga.lease()
				local plan = need(transaction.plan(live.state), "authority_callback_failed")
				local base = live.account.roster
				local rosterOk, nextRoster = pcall(roster.add, base, plan.character)
				if not rosterOk then
					rollback("roster_conflict")
				end
				local event = saga.event({ base = base, readback = nextRoster })
				rollback(saga.apply(transaction.observeRoster(live.state, event)))
			end
			if live.state.phase == "committed" then
				saga.lease()
				saga.release()
				stop(saga.apply(transaction.observeLeaseRelease(live.state, saga.receipt("released"))))
			end
			if live.state.phase == "lease_released" then
				saga.clear()
				return presented(live.state)
			end
			return refused("creation_incomplete")
		end

		local function looked(need: Ops.Need, stop: Ops.Stop, rawUserId: unknown, requestValue: unknown): Outcome<S>
			local owner = need(Ops.owner(rawUserId), "identity_invalid")
			local choice = need(chosen(requestValue), "invalid_authorship")
			local loaded, reason = Ops.valueOf(repo.loadAccount(owner), true, "account_readback_invalid")
			stop(reason)
			return presented(need(aggregate.receiptFor(loaded, choice), "receipt_absent"))
		end

		local function guarded(run: (Ops.Need, Ops.Stop, unknown, unknown) -> Outcome<S>)
			return function(userId: unknown, request: unknown): Outcome<S>
				return Ops.attempt(refused, "authority_callback_failed", function(need: Ops.Need, stop: Ops.Stop)
					return run(need, stop, userId, request)
				end)
			end
		end

		local service: Authority<S> = { submit = guarded(submitted), lookup = guarded(looked) }
		return table.freeze(service), nil
	end

	local family: Family<E, S> = {
		ACCOUNT_LEASE_SECONDS = leaseSeconds,
		repository = repository,
		authority = authority,
	}
	return table.freeze(family)
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
