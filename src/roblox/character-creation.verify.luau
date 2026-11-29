--!strict

local AccountLease = require("../core/identity/account-lease")
local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local CreationHost = require("./character-creation")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Fault = (string, unknown) -> Result.Failure?
type Selection = Accounts.Selection

local function request(name: string, realmId: string?, classId: string?)
	return {
		name = name,
		realmId = realmId or "red",
		peopleId = "first",
		classId = classId or "fighter",
		appearancePresetId = "preset.first",
	}
end

local function phaseOf(desired: unknown): string
	local row = Value.raw(desired)
	local creation = if row == nil then nil else Value.raw(row.activeCreation)
	if creation ~= nil and type(creation.phase) == "string" then
		return creation.phase
	end
	return "false"
end

local function faultAt(phase: string, reason: string, once: boolean?): Fault
	local fired = false
	return function(name: string, desired: unknown): Result.Failure?
		if name == "compareAndSwapAccount" and phaseOf(desired) == phase and not (once and fired) then
			fired = true
			return Result.fail(reason)
		end
		return nil
	end
end

local function harness(fault: Fault?)
	local clock = { now = 50 }
	local accounts = Accounts.new(nil, function(): number
		return clock.now
	end)
	local source = accounts.repository
	local calls: { string } = {}
	local function gate(name: string, desired: unknown): Result.Failure?
		table.insert(calls, name .. ":" .. (if name == "compareAndSwapAccount" then phaseOf(desired) else ""))
		return if fault then fault(name, desired) else nil
	end
	local repository: CreationHost.Ledger<Accounts.Extra> = {
		loadAccount = function(userId: unknown)
			return gate("loadAccount", nil) or source.loadAccount(userId)
		end,
		compareAndSwapAccount = function(expected: unknown, desired: unknown)
			return gate("compareAndSwapAccount", desired) or source.compareAndSwapAccount(expected, desired)
		end,
		claimName = function(requested: unknown)
			return gate("claimName", nil) or source.claimName(requested)
		end,
		releaseName = function(displayName: unknown, userId: unknown, characterId: unknown)
			return gate("releaseName", nil) or source.releaseName(displayName, userId, characterId)
		end,
		acquireAccountLease = function(
			userId: unknown,
			session: unknown,
			acquisition: unknown,
			at: unknown,
			ttl: unknown
		)
			return gate("acquireAccountLease", nil) or source.acquireAccountLease(userId, session, acquisition, at, ttl)
		end,
		releaseAccountLease = function(
			userId: unknown,
			session: unknown,
			acquisition: unknown,
			revision: unknown,
			fence: unknown
		)
			return gate("releaseAccountLease", nil)
				or source.releaseAccountLease(userId, session, acquisition, revision, fence)
		end,
	}
	local identities = { count = 0 }
	local approval: { verdict: boolean, reason: string? } = { verdict = true, reason = nil }
	local authority = assert(Accounts.family.authority({
		repository = repository,
		now = function(): number
			return clock.now
		end,
		identity = function(): (string, string)
			identities.count += 1
			return "character." .. tostring(identities.count), "create." .. tostring(identities.count)
		end,
		approveName = function(_userId: number, _name: string): (boolean, string?)
			return approval.verdict, approval.reason
		end,
	}))
	local function account(userId: number?): Accounts.State
		return Result.unwrap(source.loadAccount(userId or 101))
	end
	return {
		accounts = accounts,
		authority = authority,
		repository = repository,
		account = account,
		calls = calls,
		clock = clock,
		identities = identities,
		approval = approval,
	}
end

local COMMIT_TRACE = {
	"loadAccount:",
	"acquireAccountLease:",
	"compareAndSwapAccount:prepared",
	"acquireAccountLease:",
	"claimName:",
	"acquireAccountLease:",
	"compareAndSwapAccount:name_owned",
	"acquireAccountLease:",
	"compareAndSwapAccount:profile_prepared",
	"acquireAccountLease:",
	"compareAndSwapAccount:committed",
	"acquireAccountLease:",
	"releaseAccountLease:",
	"compareAndSwapAccount:lease_released",
	"compareAndSwapAccount:false",
}

local function lease(revision: number, fence: number)
	return {
		schemaVersion = 1,
		userId = 101,
		revision = revision,
		fence = fence,
		sessionId = "create.1",
		acquisitionId = "create.1",
		expiresAtUnix = 230,
	}
end

local function claim(userId: number, characterId: string, displayName: string?, at: number?)
	return {
		displayName = displayName or "Example One",
		userId = userId,
		characterId = characterId,
		claimedAtUnix = at or 50,
		schemaVersion = 1,
	}
end

local function revisioned(account: Accounts.State, revision: number): { [unknown]: unknown }
	local row = table.clone(assert(Value.raw(account)))
	row.revision = revision
	return row
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-creation authority", function()
		it("commits a character through every phase, releases its lease and clears the terminal", function()
			local world = harness()
			local created = world.authority.submit(101, request(" Example One "))
			expect(created):toEqual({
				ok = true,
				error = nil,
				selection = { characterId = "character.1", name = "Example One", realmId = "red", classId = "fighter" },
			})
			expect(world.calls):toEqual(COMMIT_TRACE)
			local account = world.account()
			expect(account.activeCreation):toBe(false)
			expect(#account.roster.characters):toBe(1)
			expect(#account.profiles):toBe(1)
			expect(#account.receipts):toBe(1)
			expect(account.note):toBe("kept")
			expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 51, 180).ok):toBe(true)
		end)

		it("refuses filtered names and filter outages before any account or name write", function()
			for _, reason in { "name_filtered", "name_filter_unavailable" } do
				local world = harness()
				world.approval.verdict, world.approval.reason = false, reason
				expect(world.authority.submit(101, request("Example One")).error):toBe(reason)
				expect(#world.calls):toBe(0)
				expect(world.identities.count):toBe(0)
			end
		end)

		it("refuses requests outside the catalog or with malformed fields before any write", function()
			local world = harness()
			local foreign = request("Example One")
			foreign.realmId = "violet"
			local unpaired = request("Example One")
			unpaired.appearancePresetId = "preset.second"
			for _, invalid in { foreign, unpaired, request("x"), { name = "Example One" } } do
				expect(world.authority.submit(101, invalid).error):toBe("invalid_authorship")
			end
			expect(world.authority.submit(0, request("Example One")).error):toBe("identity_invalid")
			expect(#world.calls):toBe(0)
		end)

		it("replays one exact committed request without a new identity and admits a second character", function()
			local world = harness()
			expect(world.authority.submit(101, request("Example One")).ok):toBe(true)
			table.clear(world.calls)
			local replay = world.authority.submit(101, request("Example One"))
			expect(replay.ok and replay.selection.characterId):toBe("character.1")
			expect(world.calls):toEqual({ "loadAccount:" })
			local second = world.authority.submit(101, request("Example Two"))
			expect(second.ok and second.selection.characterId):toBe("character.2")
			expect(#world.account().receipts):toBe(2)
			local looked = world.authority.lookup(101, request("Example Two"))
			expect(looked.ok and looked.selection.characterId):toBe("character.2")
			expect(world.authority.lookup(101, request("Example Three")).error):toBe("receipt_absent")
		end)

		it("fills an account to its roster cap and refuses the next character without leaking its name", function()
			local world = harness()
			local index = 0
			for _, realmId in { "red", "green", "blue" } do
				for _, classId in { "fighter", "ranger", "mystic", "fighter" } do
					index += 1
					local outcome =
						world.authority.submit(101, request("Example " .. string.rep("a", index), realmId, classId))
					expect(outcome.error):toBeNil()
				end
			end
			expect(#world.account().roster.characters):toBe(Accounts.policy.accountLimit)
			local spare = world.authority.submit(101, request("Example Spare"))
			expect(spare.ok):toBe(false)
			expect(world.account().activeCreation):toBe(false)
			expect(world.accounts.repository.claimName(claim(202, "other", "Example Spare")).ok):toBe(true)
		end)

		it(
			"rolls back the name and frees the lease when a roster commit faults after the profile is prepared",
			function()
				local world = harness(faultAt("committed", "roster_commit_fault"))
				expect(world.authority.submit(101, request("Example One")).error):toBe("roster_commit_fault")
				expect(world.calls):toEqual({
					"loadAccount:",
					"acquireAccountLease:",
					"compareAndSwapAccount:prepared",
					"acquireAccountLease:",
					"claimName:",
					"acquireAccountLease:",
					"compareAndSwapAccount:name_owned",
					"acquireAccountLease:",
					"compareAndSwapAccount:profile_prepared",
					"acquireAccountLease:",
					"compareAndSwapAccount:committed",
					"acquireAccountLease:",
					"compareAndSwapAccount:rolling_back",
					"acquireAccountLease:",
					"releaseName:",
					"acquireAccountLease:",
					"compareAndSwapAccount:aborted",
					"acquireAccountLease:",
					"releaseAccountLease:",
					"compareAndSwapAccount:false",
				})
				local account = world.account()
				expect(#account.roster.characters):toBe(0)
				expect(#account.receipts):toBe(0)
				expect(world.accounts.repository.claimName(claim(202, "other")).ok):toBe(true)
			end
		)

		it("releases only the lease when the name is already taken before ownership", function()
			local world = harness()
			assert(world.accounts.repository.claimName(claim(202, "other")).ok)
			expect(world.authority.submit(101, request("Example One")).error):toBe("name_taken")
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:prepared",
				"acquireAccountLease:",
				"claimName:",
				"acquireAccountLease:",
				"compareAndSwapAccount:rolling_back",
				"acquireAccountLease:",
				"compareAndSwapAccount:aborted",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:false",
			})
			expect(world.account().activeCreation):toBe(false)
		end)

		for _, phase in { "name_owned", "profile_prepared" } do
			it("refuses a failed " .. phase .. " write and admits the character on the next submit", function()
				local world = harness(faultAt(phase, phase .. "_fault", true))
				expect(world.authority.submit(101, request("Example One")).error):toBe(phase .. "_fault")
				world.clock.now += 1000
				expect(world.authority.submit(101, request("Example One")).ok):toBe(true)
				local account = world.account()
				expect(account.activeCreation):toBe(false)
				expect(#account.roster.characters):toBe(1)
				expect(#account.receipts):toBe(1)
			end)
		end

		for _, phase in { "prepared", "name_owned", "profile_prepared", "committed", "lease_released", "false" } do
			it("finishes the creation forward after the " .. phase .. " write commits but its reply is lost", function()
				local lost = true
				local world: typeof(harness()) = harness()
				world = harness(function(name: string, desired: unknown): Result.Failure?
					if name == "compareAndSwapAccount" and lost and phaseOf(desired) == phase then
						lost = false
						world.accounts.repository.compareAndSwapAccount(world.account(), desired)
						return Result.fail("reply_lost")
					end
					return nil
				end)
				expect(world.authority.submit(101, request("Example One")).ok):toBe(false)
				local settled = world.authority.submit(101, request("Example One"))
				expect(settled.ok and settled.selection.characterId):toBe("character.1")
				local account = world.account()
				expect(account.activeCreation):toBe(false)
				expect(#account.roster.characters):toBe(1)
				expect(world.identities.count):toBe(1)
			end)
		end

		it("never releases a committed name when lease release faults and resumes exactly", function()
			local failed = false
			local world = harness(function(name: string): Result.Failure?
				if name == "releaseAccountLease" and not failed then
					failed = true
					return Result.fail("lease_fault")
				end
				return nil
			end)
			expect(world.authority.submit(101, request("Example One")).error):toBe("lease_fault")
			table.clear(world.calls)
			expect(world.authority.submit(101, request("Example One")).ok):toBe(true)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:lease_released",
				"compareAndSwapAccount:false",
			})
		end)

		it("reacquires the lease after a terminal-clear fault before releasing and clearing an abort", function()
			local clearFault = true
			local world = harness(function(name: string, desired: unknown): Result.Failure?
				if name == "compareAndSwapAccount" and phaseOf(desired) == "profile_prepared" then
					return Result.fail("profile_fault")
				end
				if name == "compareAndSwapAccount" and phaseOf(desired) == "false" and clearFault then
					clearFault = false
					return Result.fail("clear_fault")
				end
				return nil
			end)
			expect(world.authority.submit(101, request("Example One")).error):toBe("account_conflict")
			table.clear(world.calls)
			expect(world.authority.submit(101, request("Example One")).error):toBe("creation_aborted")
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:aborted",
				"releaseAccountLease:",
				"compareAndSwapAccount:false",
			})
			expect(world.account().activeCreation):toBe(false)
		end)

		it("resumes a persisted rollback without a new identity or name claim", function()
			local releaseFault = true
			local world = harness(function(name: string, desired: unknown): Result.Failure?
				if name == "compareAndSwapAccount" and phaseOf(desired) == "profile_prepared" then
					return Result.fail("profile_fault")
				end
				if name == "releaseName" and releaseFault then
					return Result.fail("name_release_fault")
				end
				return nil
			end)
			expect(world.authority.submit(101, request("Example One")).error):toBe("name_release_fault")
			releaseFault = false
			table.clear(world.calls)
			expect(world.authority.submit(101, request("Example One"))):toEqual({
				ok = false,
				error = "creation_aborted",
				selection = nil,
			})
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"releaseName:",
				"acquireAccountLease:",
				"compareAndSwapAccount:aborted",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:false",
			})
		end)

		it("stops a rollback at a foreign name release or a failed durable boundary", function()
			for _, reason in { "name_not_owned", "name_readback_invalid" } do
				local world = harness(function(name: string, desired: unknown): Result.Failure?
					if name == "compareAndSwapAccount" and phaseOf(desired) == "profile_prepared" then
						return Result.fail("profile_fault")
					end
					return if name == "releaseName" then Result.fail(reason) else nil
				end)
				expect(world.authority.submit(101, request("Example One")).error):toBe(reason)
				expect(world.calls[#world.calls]):toBe("releaseName:")
			end
			for _, boundary in { "rolling_back", "aborted" } do
				local world = harness(function(name: string, desired: unknown): Result.Failure?
					if name == "compareAndSwapAccount" and phaseOf(desired) == "profile_prepared" then
						return Result.fail("profile_fault")
					end
					if name == "compareAndSwapAccount" and phaseOf(desired) == boundary then
						return Result.fail(boundary .. "_fault")
					end
					return nil
				end)
				expect(world.authority.submit(101, request("Example One")).error):toBe("profile_fault")
				expect(world.calls[#world.calls]):toBe("compareAndSwapAccount:" .. boundary)
			end
		end)

		it("persists an expired-lease takeover before its next consequence", function()
			local acquires = 0
			local world = harness(function(name: string): Result.Failure?
				if name == "acquireAccountLease" then
					acquires += 1
					if acquires == 2 then
						return Result.fail("lease_held")
					end
				end
				return nil
			end)
			expect(world.authority.submit(101, request("Example One")).error):toBe("lease_held")
			world.clock.now = 231
			table.clear(world.calls)
			expect(world.authority.submit(101, request("Example One")).ok):toBe(true)
			expect({ world.calls[1], world.calls[2], world.calls[3], world.calls[4] }):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:prepared",
				"claimName:",
			})
			expect(world.identities.count):toBe(1)
			expect(world.account().activeCreation):toBe(false)
		end)

		it("stops a held or throwing lease readback before the name claim", function()
			for _, mode in { "held", "throw" } do
				local acquires = 0
				local world = harness(function(name: string): Result.Failure?
					if name == "acquireAccountLease" then
						acquires += 1
						if acquires == 2 and mode == "throw" then
							error("lease callback leak")
						end
						return if acquires == 2 then Result.fail("lease_held") else nil
					end
					return nil
				end)
				local outcome = world.authority.submit(101, request("Example One"))
				expect(outcome.error):toBe(if mode == "held" then "lease_held" else "authority_callback_failed")
				expect(world.calls[#world.calls]):toBe("acquireAccountLease:")
			end
		end)

		it("refuses a different request while one creation is pending and lets a stale writer lose", function()
			local world = harness(faultAt("name_owned", "session_lost", true))
			expect(world.authority.submit(101, request("Example One")).error):toBe("session_lost")
			expect(world.authority.submit(101, request("Example Two")).error):toBe("receipt_conflict")
			local stale = world.account()
			expect(world.authority.submit(101, request("Example One")).ok):toBe(true)
			local raced = world.accounts.repository.compareAndSwapAccount(stale, revisioned(stale, stale.revision + 1))
			expect(raced.ok):toBe(false)
			expect(#world.account().roster.characters):toBe(1)
		end)

		it("contains repository, identity and clock throws behind one fixed error", function()
			for _, broken in { "loadAccount", "identity", "clock" } do
				local world = harness(function(name: string): Result.Failure?
					if broken == "loadAccount" and name == "loadAccount" then
						error("repository leak")
					end
					return nil
				end)
				local authority = assert(Accounts.family.authority({
					repository = world.repository,
					now = function(): number
						if broken == "clock" then
							error("clock leak")
						end
						return 50
					end,
					identity = function(): (string, string)
						if broken == "identity" then
							error("identity leak")
						end
						return "character.1", "create.1"
					end,
					approveName = function(): (boolean, string?)
						return true, nil
					end,
				}))
				expect(authority.submit(101, request("Example One"))):toEqual({
					ok = false,
					error = "authority_callback_failed",
					selection = nil,
				})
			end
		end)

		it("refuses an authority without a catalog and a creation its catalog cannot present", function()
			local world = harness()
			local partial: CreationHost.Catalog<Selection> = {
				offered = Accounts.catalog.offered,
				present = function(_created: CreationHost.Created): Selection?
					return nil
				end,
			}
			local blind: CreationHost.Config<Accounts.Extra, Selection> =
				{ policy = Accounts.policy, account = Accounts.accounts }
			expect(select(
				2,
				CreationHost.create(blind).authority({
					repository = world.repository,
					now = function(): number
						return 50
					end,
					identity = function(): (string, string)
						return "character.1", "create.1"
					end,
					approveName = function(): (boolean, string?)
						return true, nil
					end,
				})
			)):toBe("catalog_invalid")
			local mute: CreationHost.Config<Accounts.Extra, Selection> =
				{ policy = Accounts.policy, account = Accounts.accounts, catalog = partial }
			local silent = assert(CreationHost.create(mute).authority({
				repository = world.repository,
				now = function(): number
					return 50
				end,
				identity = function(): (string, string)
					return "character.1", "create.1"
				end,
				approveName = function(): (boolean, string?)
					return true, nil
				end,
			}))
			expect(silent.submit(101, request("Example One")).error):toBe("invalid_authorship")
		end)
	end)

	describe("roblox character-creation repository", function()
		local function repository(options: Scene.Options?)
			return Accounts.new(options).repository
		end

		it("initializes one account and applies exact idempotent compare-and-swap revisions", function()
			local repo = repository()
			local loaded = Result.unwrap(repo.loadAccount(101))
			expect(loaded.revision):toBe(0)
			local first = revisioned(loaded, 1)
			local committed = Result.unwrap(repo.compareAndSwapAccount(loaded, first))
			expect(committed.revision):toBe(1)
			expect(repo.compareAndSwapAccount(loaded, first).ok):toBe(true)
			expect(repo.compareAndSwapAccount(committed, revisioned(committed, 2)).ok):toBe(true)
			expect(repo.compareAndSwapAccount(loaded, first)):toEqual({ ok = false, reason = "account_conflict" })
			local other = assert(Accounts.accounts.empty(202))
			expect(Result.reason(repo.compareAndSwapAccount(other, revisioned(other, 1)))):toBe("account_conflict")
			expect(Result.reason(repo.compareAndSwapAccount(committed, revisioned(committed, 4)))):toBe(
				"account_transition_invalid"
			)
			expect(Result.reason(repo.loadAccount(0))):toBe("identity_invalid")
		end)

		it("claims, collides, releases, replays and reclaims one canonical name", function()
			local repo = repository()
			expect(Result.reason(repo.releaseName("Example One", 101, string.rep("x", 200)))):toBe(
				"name_release_invalid"
			)
			local first = Result.unwrap(repo.claimName(claim(101, "character.a")))
			expect(first.revision):toBe(0)
			expect(repo.claimName(claim(101, "character.a", nil, 80)).ok):toBe(true)
			expect(repo.claimName(claim(202, "character.b", "EXAMPLE ONE"))):toEqual({
				ok = false,
				reason = "name_taken",
			})
			expect(Result.reason(repo.releaseName("Example One", 202, "character.b"))):toBe("name_not_owned")
			local released = Result.unwrap(repo.releaseName("Example One", 101, "character.a"))
			expect(released.claim):toBe(false)
			expect(repo.releaseName("Example One", 101, "character.a").ok):toBe(true)
			local reclaimed = Result.unwrap(repo.claimName(claim(202, "character.b")))
			expect(reclaimed.revision):toBe(2)
		end)

		it("replaces an orphaned claim only for the same account's prepared creation", function()
			local accounts = Accounts.new()
			local repo = accounts.repository
			assert(repo.claimName(claim(101, "abandoned", "Example One", 10)).ok)
			expect(Result.reason(repo.claimName(claim(202, "other", "Example One", 10)))):toBe("name_taken")
			expect(Result.reason(repo.claimName(claim(101, "next", "Example One", 10)))):toBe("name_taken")
			accounts.begin(101, "next", "Example One")
			local replaced = Result.unwrap(repo.claimName(claim(101, "next", "Example One", 10)))
			local owner = replaced.claim
			expect(owner ~= false and owner.characterId):toBe("next")
		end)

		it("acquires, fences, renews, releases and replays an account lease", function()
			local repo = repository()
			local first = Result.unwrap(repo.acquireAccountLease(101, "session.a", "acquisition.a", 100, 180))
			expect({ first.revision, first.fence }):toEqual({ 1, 1 })
			expect(repo.acquireAccountLease(101, "session.a", "acquisition.a", 101, 180).ok):toBe(true)
			expect(repo.acquireAccountLease(101, "session.b", "acquisition.b", 279, 180)):toEqual({
				ok = false,
				reason = "lease_held",
			})
			local takeover = Result.unwrap(repo.acquireAccountLease(101, "session.b", "acquisition.b", 280, 180))
			expect({ takeover.revision, takeover.fence }):toEqual({ 2, 2 })
			local renewed = Result.unwrap(repo.renewAccountLease(101, "session.b", "acquisition.b", 2, 2, 300, 180))
			expect({ renewed.revision, renewed.fence, renewed.expiresAtUnix }):toEqual({ 3, 2, 480 })
			expect(Result.reason(repo.renewAccountLease(101, "session.a", "acquisition.a", 3, 2, 301, 180))):toBe(
				"lease_not_owned"
			)
			local released = Result.unwrap(repo.releaseAccountLease(101, "session.b", "acquisition.b", 3, 2))
			expect({ released.revision, released.sessionId }):toEqual({ 4, false })
			expect(repo.releaseAccountLease(101, "session.b", "acquisition.b", 3, 2).ok):toBe(true)
			expect(Result.reason(repo.renewAccountLease(101, "session.b", "acquisition.b", 4, 2, 302, 180))):toBe(
				"lease_absent"
			)
		end)

		it("resumes account, name and lease writes exactly after a lost write response", function()
			local armed = false
			local repo = repository({
				fault = function(): string?
					if not armed then
						return nil
					end
					armed = false
					return "retry_exhausted"
				end,
			})
			local loaded = Result.unwrap(repo.loadAccount(101))
			armed = true
			expect(Result.reason(repo.compareAndSwapAccount(loaded, revisioned(loaded, 1)))):toBe("retry_exhausted")
			expect(repo.compareAndSwapAccount(loaded, revisioned(loaded, 1)).ok):toBe(true)
			armed = true
			expect(repo.claimName(claim(101, "character.a")).ok):toBe(true)
			armed = true
			expect(Result.reason(repo.releaseName("Example One", 101, "character.a"))):toBe("retry_exhausted")
			expect(repo.releaseName("Example One", 101, "character.a").ok):toBe(true)
			armed = true
			expect(Result.reason(repo.acquireAccountLease(101, "s", "a", 100, 180))):toBe("retry_exhausted")
			local acquired = Result.unwrap(repo.acquireAccountLease(101, "s", "a", 100, 180))
			armed = true
			expect(Result.reason(repo.releaseAccountLease(101, "s", "a", acquired.revision, acquired.fence))):toBe(
				"retry_exhausted"
			)
			expect(repo.releaseAccountLease(101, "s", "a", acquired.revision, acquired.fence).ok):toBe(true)
			armed = true
			expect(Result.reason(repo.loadAccount(303))):toBe("retry_exhausted")
		end)

		it("stays deterministic when every update callback reruns against its first output", function()
			local repo = repository({ rerun = true })
			local loaded = Result.unwrap(repo.loadAccount(101))
			expect(repo.compareAndSwapAccount(loaded, revisioned(loaded, 1)).ok):toBe(true)
			expect(repo.claimName(claim(101, "character.a")).ok):toBe(true)
			expect(repo.releaseName("Example One", 101, "character.a").ok):toBe(true)
			local acquired = Result.unwrap(repo.acquireAccountLease(101, "s", "a", 100, 180))
			local renewed =
				Result.unwrap(repo.renewAccountLease(101, "s", "a", acquired.revision, acquired.fence, 120, 180))
			expect(repo.releaseAccountLease(101, "s", "a", renewed.revision, renewed.fence).ok):toBe(true)
		end)

		it("revives, upgrades and preserves extension fields through the configured hooks", function()
			local hooked: CreationHost.Config<Accounts.Extra, Selection> = {
				policy = Accounts.policy,
				account = Accounts.accounts,
				revive = function(raw: unknown): unknown
					local row = Value.raw(raw)
					if row == nil or row.activeDeletion ~= nil then
						return raw
					end
					local revived = table.clone(row)
					revived.activeDeletion = false
					return revived
				end,
				upgrade = function(account: Accounts.State): unknown
					if account.note ~= "old" then
						return nil
					end
					local row = revisioned(account, account.revision)
					row.note = "new"
					return row
				end,
				preserve = function(existing: Accounts.State, desired: Accounts.State): unknown
					local row = revisioned(desired, desired.revision)
					row.note = existing.note
					return row
				end,
			}
			local family = CreationHost.create(hooked)
			local scene = Scene.new(function(): number
				return 10
			end)
			local repo = assert(family.repository({
				accounts = scene.backend,
				names = scene.backend,
				leases = scene.backend,
				accountKeyFor = function(userId: number): string?
					return "account/" .. tostring(userId)
				end,
				nameKeyFor = function(name: string): string?
					return "name/" .. name
				end,
				leaseKeyFor = function(userId: number): string?
					return "lease/" .. tostring(userId)
				end,
			}))
			local legacy = revisioned(assert(Accounts.accounts.empty(101)), 0)
			legacy.activeDeletion = nil
			legacy.note = "old"
			scene.seed("account/101", legacy)
			local loaded = Result.unwrap(repo.loadAccount(101))
			expect({ loaded.activeDeletion, loaded.note }):toEqual({ false, "new" })
			local desired = revisioned(loaded, 1)
			desired.note = "overwritten"
			local saved = Result.unwrap(repo.compareAndSwapAccount(loaded, desired))
			expect(saved.note):toBe("new")
			expect(repo.compareAndSwapAccount(assert(Accounts.accounts.empty(101)), desired).ok):toBe(false)
		end)

		it("amends an account through a guarded update and returns the amendment's own refusal", function()
			local repo = repository()
			local loaded = Result.unwrap(repo.loadAccount(101))
			local amended = repo.amendAccount(101, function(raw: unknown): (unknown, string?)
				local current = assert(Accounts.accounts.validateStored(raw))
				local row = revisioned(current, current.revision + 1)
				row.note = "amended"
				return row, nil
			end)
			expect(amended.ok and amended.value.note):toBe("amended")
			expect(amended.ok and amended.value.revision):toBe(loaded.revision + 1)
			local refused = repo.amendAccount(101, function(raw: unknown): (unknown, string?)
				return raw, "quota_exhausted"
			end)
			expect(refused):toEqual({ ok = false, reason = "quota_exhausted" })
		end)

		it("refuses an unreadable account and inexact repository dependencies", function()
			local accounts = Accounts.new()
			accounts.scene.seed(assert(accounts.accountKey(101)), { userId = 101, corrupt = true })
			expect(accounts.repository.loadAccount(101)):toEqual({ ok = false, reason = "account_readback_invalid" })
			local scene = Scene.new(function(): number
				return 10
			end)
			local key = function(_value: unknown): string?
				return nil
			end
			local unkeyed = assert(Accounts.family.repository({
				accounts = scene.backend,
				names = scene.backend,
				leases = scene.backend,
				accountKeyFor = key,
				nameKeyFor = key,
				leaseKeyFor = key,
			}))
			expect(Result.reason(unkeyed.loadAccount(101))):toBe("identity_invalid")
			expect(Result.reason(unkeyed.acquireAccountLease(101, "s", "a", 1, 180))):toBe("identity_invalid")
		end)
	end)

	describe("identity account-lease readbacks", function()
		it("accepts only a live lease held by the operation and only an exact release", function()
			local held = lease(1, 1)
			expect(Accounts.family.ACCOUNT_LEASE_SECONDS):toBe(180)
			expect(AccountLease.held(Result.ok(held), 101, "create.1", 50)).never:toBeNil()
			for _, refusal in
				{
					{ AccountLease.held(Result.ok(held), 101, "create.2", 50) },
					{ AccountLease.held(Result.ok(held), 202, "create.1", 50) },
					{ AccountLease.held(Result.ok(held), 101, "create.1", 230) },
					{ AccountLease.held(Result.ok(lease(1, 1.5)), 101, "create.1", 50) },
				}
			do
				expect(refusal[2]):toBe("lease_readback_invalid")
			end
			expect(select(2, AccountLease.held(Result.fail("lease_held"), 101, "create.1", 50))):toBe("lease_held")
			local released = {
				schemaVersion = 1,
				userId = 101,
				revision = 2,
				fence = 1,
				sessionId = false,
				acquisitionId = false,
				expiresAtUnix = 0,
			}
			expect(AccountLease.cleared(Result.ok(released), 101, 1, 1)):toBe(true)
			expect(select(2, AccountLease.cleared(Result.ok(released), 101, 2, 1))):toBe("lease_readback_invalid")
			expect(select(2, AccountLease.cleared(Result.ok({}), 101, 1, 1))):toBe("lease_readback_invalid")
		end)
	end)
end
