--!strict

local AccountLease = require("../core/identity/account-lease")
local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local CreationHost = require("./character-creation")
local Result = require("../kernel/result")
local Scene = require("./internal/specs/creation-scene")
local Spec = require("../../tools/fixtures/spec")
local Store = require("../../tools/fixtures/persistence/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Selection = Accounts.Selection

local harness, request, identify, approve = Scene.harness, Scene.request, Scene.identify, Scene.approve
local trace, lease, claim, revisioned = Scene.trace, Scene.lease, Scene.claim, Scene.revisioned
local PREPARED = "load lease prepared lease claim lease name_owned lease profile_prepared lease"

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
			expect(world.calls):toEqual(trace(PREPARED .. " committed lease release lease_released false"))
			local account = world.account()
			Spec.is(account.activeCreation, false, account.note, "kept")
			Spec.is(#account.roster.characters, 1, #account.profiles, 1, #account.receipts, 1)
			expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 51, 180).ok):toBe(true)
		end)

		it("refuses filtered names and filter outages before any account or name write", function()
			for _, reason in { "name_filtered", "name_filter_unavailable" } do
				local world = harness()
				world.approval.verdict, world.approval.reason = false, reason
				expect(world.create().error):toBe(reason)
				Spec.is(#world.calls, 0, world.identities.count, 0)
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
			expect(world.create().ok):toBe(true)
			table.clear(world.calls)
			local replay = world.create()
			expect(replay.ok and replay.selection.characterId):toBe("character.1")
			expect(world.calls):toEqual(trace("load"))
			local second = world.authority.submit(101, request("Example Two"))
			Spec.is(second.ok and second.selection.characterId, "character.2", #world.account().receipts, 2)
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
			Spec.is(spare.ok, false, world.account().activeCreation, false)
			expect(world.accounts.repository.claimName(claim(202, "other", "Example Spare")).ok):toBe(true)
		end)

		it(
			"rolls back the name and frees the lease when a roster commit faults after the profile is prepared",
			function()
				local world = harness()
				world.faults.fail("compareAndSwapAccount:committed", "roster_commit_fault")
				expect(world.create().error):toBe("roster_commit_fault")
				expect(world.calls):toEqual(
					trace(PREPARED .. " committed lease rolling_back lease vacate lease aborted lease release false")
				)
				local account = world.account()
				Spec.is(#account.roster.characters, 0, #account.receipts, 0)
				expect(world.accounts.repository.claimName(claim(202, "other")).ok):toBe(true)
			end
		)

		it("releases only the lease when the name is already taken before ownership", function()
			local world = harness()
			assert(world.accounts.repository.claimName(claim(202, "other")).ok)
			expect(world.create().error):toBe("name_taken")
			expect(world.calls):toEqual(
				trace("load lease prepared lease claim lease rolling_back lease aborted lease release false")
			)
			expect(world.account().activeCreation):toBe(false)
		end)

		for _, phase in { "name_owned", "profile_prepared" } do
			it("refuses a failed " .. phase .. " write and admits the character on the next submit", function()
				local world = harness()
				world.faults.fail("compareAndSwapAccount:" .. phase, phase .. "_fault", true)
				expect(world.create().error):toBe(phase .. "_fault")
				world.clock.now += 1000
				expect(world.create().ok):toBe(true)
				local account = world.account()
				Spec.is(account.activeCreation, false, #account.roster.characters, 1, #account.receipts, 1)
			end)
		end

		for _, phase in { "prepared", "name_owned", "profile_prepared", "committed", "lease_released", "false" } do
			it("finishes the creation forward after the " .. phase .. " write commits but its reply is lost", function()
				local world = harness()
				world.faults.loseReply(world.accounts.repository, phase)
				expect(world.create().ok):toBe(false)
				local settled = world.create()
				expect(settled.ok and settled.selection.characterId):toBe("character.1")
				local account = world.account()
				Spec.is(account.activeCreation, false, #account.roster.characters, 1, world.identities.count, 1)
			end)
		end

		it("never releases a committed name when lease release faults and resumes exactly", function()
			local world = harness()
			world.faults.fail("releaseAccountLease:", "lease_fault", true)
			expect(world.create().error):toBe("lease_fault")
			table.clear(world.calls)
			expect(world.create().ok):toBe(true)
			expect(world.calls):toEqual(trace("load lease release lease_released false"))
		end)

		it("reacquires the lease after a terminal-clear fault before releasing and clearing an abort", function()
			local world = harness()
			world.faults.fail("compareAndSwapAccount:profile_prepared", "profile_fault")
			world.faults.fail("compareAndSwapAccount:false", "clear_fault", true)
			expect(world.create().error):toBe("account_conflict")
			table.clear(world.calls)
			expect(world.create().error):toBe("creation_aborted")
			expect(world.calls):toEqual(trace("load lease aborted release false"))
			expect(world.account().activeCreation):toBe(false)
		end)

		it("resumes a persisted rollback without a new identity or name claim", function()
			local world = harness()
			world.faults.fail("compareAndSwapAccount:profile_prepared", "profile_fault")
			world.faults.fail("releaseName:", "name_release_fault", true)
			expect(world.create().error):toBe("name_release_fault")
			table.clear(world.calls)
			expect(world.create()):toEqual({
				ok = false,
				error = "creation_aborted",
				selection = nil,
			})
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual(trace("load lease vacate lease aborted lease release false"))
		end)

		it("stops a rollback at a foreign name release or a failed durable boundary", function()
			for _, reason in { "name_not_owned", "name_readback_invalid" } do
				local world = harness()
				world.faults.fail("compareAndSwapAccount:profile_prepared", "profile_fault")
				world.faults.fail("releaseName:", reason)
				Spec.is(world.create().error, reason, world.calls[#world.calls], "releaseName:")
			end
			for _, boundary in { "rolling_back", "aborted" } do
				local world = harness()
				world.faults.fail("compareAndSwapAccount:profile_prepared", "profile_fault")
				world.faults.fail("compareAndSwapAccount:" .. boundary, boundary .. "_fault")
				expect(world.create().error):toBe("profile_fault")
				expect(world.calls[#world.calls]):toBe("compareAndSwapAccount:" .. boundary)
			end
		end)

		it("persists an expired-lease takeover before its next consequence", function()
			local world = harness()
			world.faults.onSecondLease(Spec.always("lease_held"))
			expect(world.create().error):toBe("lease_held")
			world.clock.now = 231
			table.clear(world.calls)
			expect(world.create().ok):toBe(true)
			expect({ world.calls[1], world.calls[2], world.calls[3], world.calls[4] }):toEqual(
				trace("load lease prepared claim")
			)
			Spec.is(world.identities.count, 1, world.account().activeCreation, false)
		end)

		it("stops a held or throwing lease readback before the name claim", function()
			for _, mode in { "held", "throw" } do
				local world = harness()
				world.faults.onSecondLease(function(): string?
					assert(mode ~= "throw", "lease callback leak")
					return "lease_held"
				end)
				local outcome = world.create()
				expect(outcome.error):toBe(if mode == "held" then "lease_held" else "authority_callback_failed")
				expect(world.calls[#world.calls]):toBe("acquireAccountLease:")
			end
		end)

		it("refuses a different request while one creation is pending and lets a stale writer lose", function()
			local world = harness()
			world.faults.fail("compareAndSwapAccount:name_owned", "session_lost", true)
			expect(world.create().error):toBe("session_lost")
			expect(world.authority.submit(101, request("Example Two")).error):toBe("receipt_conflict")
			local stale = world.account()
			expect(world.create().ok):toBe(true)
			local raced = world.accounts.repository.compareAndSwapAccount(stale, revisioned(stale, stale.revision + 1))
			Spec.is(raced.ok, false, #world.account().roster.characters, 1)
		end)

		it("contains repository, identity and clock throws behind one fixed error", function()
			for _, broken in { "loadAccount", "identity", "clock" } do
				local world = harness()
				world.faults.control.intercept = function(step: string): string?
					assert(broken ~= "loadAccount" or step ~= "loadAccount:", "repository leak")
					return nil
				end
				local authority = assert(Accounts.family.authority({
					repository = world.repository,
					now = function(): number
						assert(broken ~= "clock", "clock leak")
						return 50
					end,
					identity = function(): (string, string)
						assert(broken ~= "identity", "identity leak")
						return identify()
					end,
					approveName = approve,
				}))
				expect(authority.submit(101, request("Example One"))):toEqual({
					ok = false,
					error = "authority_callback_failed",
					selection = nil,
				})
			end
		end)

		it("refuses an authority without a catalog and a creation its catalog cannot present", function()
			local dependencies: CreationHost.AuthorityDependencies<Accounts.Extra> = {
				repository = harness().repository,
				now = Spec.always(50),
				identity = identify,
				approveName = approve,
			}
			local blind: CreationHost.Config<Accounts.Extra, Selection> =
				{ policy = Accounts.policy, account = Accounts.accounts }
			expect(select(2, CreationHost.create(blind).authority(dependencies))):toBe("catalog_invalid")
			local mute: CreationHost.Config<Accounts.Extra, Selection> = {
				policy = Accounts.policy,
				account = Accounts.accounts,
				catalog = { offered = Accounts.catalog.offered, present = Spec.none },
			}
			local silent = assert(CreationHost.create(mute).authority(dependencies))
			expect(silent.submit(101, request("Example One")).error):toBe("invalid_authorship")
		end)
	end)

	describe("roblox character-creation repository", function()
		local function refused<T>(outcome: Result.Result<T>, reason: string)
			expect(Result.reason(outcome)):toBe(reason)
		end
		local function refusedExactly<T>(outcome: Result.Result<T>, reason: string)
			expect(outcome):toEqual({ ok = false, reason = reason })
		end
		local function repository(options: Store.Options?)
			return Accounts.new(options).repository
		end

		it("initializes one account and applies exact idempotent compare-and-swap revisions", function()
			local repo = repository()
			local loaded = Result.unwrap(repo.loadAccount(101))
			expect(loaded.revision):toBe(0)
			local first = revisioned(loaded, 1)
			local committed = Result.unwrap(repo.compareAndSwapAccount(loaded, first))
			Spec.is(committed.revision, 1, repo.compareAndSwapAccount(loaded, first).ok, true)
			expect(repo.compareAndSwapAccount(committed, revisioned(committed, 2)).ok):toBe(true)
			refusedExactly(repo.compareAndSwapAccount(loaded, first), "account_conflict")
			local other = assert(Accounts.accounts.empty(202))
			refused(repo.compareAndSwapAccount(other, revisioned(other, 1)), "account_conflict")
			refused(repo.compareAndSwapAccount(committed, revisioned(committed, 4)), "account_transition_invalid")
			refused(repo.loadAccount(0), "identity_invalid")
		end)

		it("claims, collides, releases, replays and reclaims one canonical name", function()
			local repo = repository()
			refused(repo.releaseName("Example One", 101, string.rep("x", 200)), "name_release_invalid")
			local first = Result.unwrap(repo.claimName(claim(101, "character.a")))
			Spec.is(first.revision, 0, repo.claimName(claim(101, "character.a", nil, 80)).ok, true)
			refusedExactly(repo.claimName(claim(202, "character.b", "EXAMPLE ONE")), "name_taken")
			refused(repo.releaseName("Example One", 202, "character.b"), "name_not_owned")
			local released = Result.unwrap(repo.releaseName("Example One", 101, "character.a"))
			Spec.is(released.claim, false, repo.releaseName("Example One", 101, "character.a").ok, true)
			local reclaimed = Result.unwrap(repo.claimName(claim(202, "character.b")))
			expect(reclaimed.revision):toBe(2)
		end)

		it("replaces an orphaned claim only for the same account's prepared creation", function()
			local accounts = Accounts.new()
			local repo = accounts.repository
			assert(repo.claimName(claim(101, "abandoned", "Example One", 10)).ok)
			refused(repo.claimName(claim(202, "other", "Example One", 10)), "name_taken")
			refused(repo.claimName(claim(101, "next", "Example One", 10)), "name_taken")
			accounts.begin(101, "next", "Example One")
			local replaced = Result.unwrap(repo.claimName(claim(101, "next", "Example One", 10)))
			local owner = replaced.claim
			expect(owner ~= false and owner.characterId):toBe("next")
		end)

		it("acquires, fences, renews, releases and replays an account lease", function()
			local repo = repository()
			local first = Result.unwrap(repo.acquireAccountLease(101, "session.a", "acquisition.a", 100, 180))
			Spec.is(first.revision, 1, first.fence, 1)
			expect(repo.acquireAccountLease(101, "session.a", "acquisition.a", 101, 180).ok):toBe(true)
			refusedExactly(repo.acquireAccountLease(101, "session.b", "acquisition.b", 279, 180), "lease_held")
			local takeover = Result.unwrap(repo.acquireAccountLease(101, "session.b", "acquisition.b", 280, 180))
			Spec.is(takeover.revision, 2, takeover.fence, 2)
			local renewed = Result.unwrap(repo.renewAccountLease(101, "session.b", "acquisition.b", 2, 2, 300, 180))
			Spec.is(renewed.revision, 3, renewed.fence, 2, renewed.expiresAtUnix, 480)
			refused(repo.renewAccountLease(101, "session.a", "acquisition.a", 3, 2, 301, 180), "lease_not_owned")
			local released = Result.unwrap(repo.releaseAccountLease(101, "session.b", "acquisition.b", 3, 2))
			Spec.is(released.revision, 4, released.sessionId, false)
			expect(repo.releaseAccountLease(101, "session.b", "acquisition.b", 3, 2).ok):toBe(true)
			refused(repo.renewAccountLease(101, "session.b", "acquisition.b", 4, 2, 302, 180), "lease_absent")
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
			refused(repo.compareAndSwapAccount(loaded, revisioned(loaded, 1)), "retry_exhausted")
			expect(repo.compareAndSwapAccount(loaded, revisioned(loaded, 1)).ok):toBe(true)
			armed = true
			expect(repo.claimName(claim(101, "character.a")).ok):toBe(true)
			armed = true
			refused(repo.releaseName("Example One", 101, "character.a"), "retry_exhausted")
			expect(repo.releaseName("Example One", 101, "character.a").ok):toBe(true)
			armed = true
			refused(repo.acquireAccountLease(101, "s", "a", 100, 180), "retry_exhausted")
			local acquired = Result.unwrap(repo.acquireAccountLease(101, "s", "a", 100, 180))
			armed = true
			refused(repo.releaseAccountLease(101, "s", "a", acquired.revision, acquired.fence), "retry_exhausted")
			expect(repo.releaseAccountLease(101, "s", "a", acquired.revision, acquired.fence).ok):toBe(true)
			armed = true
			refused(repo.loadAccount(303), "retry_exhausted")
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
					return Spec.rawPatch(raw, { activeDeletion = false })
				end,
				upgrade = function(account: Accounts.State): unknown
					if account.note ~= "old" then
						return nil
					end
					return Spec.rawPatch(account, { note = "new" })
				end,
				preserve = function(existing: Accounts.State, desired: Accounts.State): unknown
					return Spec.rawPatch(desired, { note = existing.note })
				end,
			}
			local family = CreationHost.create(hooked)
			local scene, keys = Store.new(Spec.always(10)), Accounts.new()
			local repo = assert(family.repository({
				accounts = scene.backend,
				names = scene.backend,
				leases = scene.backend,
				accountKeyFor = keys.accountKey,
				nameKeyFor = keys.nameKey,
				leaseKeyFor = keys.leaseKey,
			}))
			local empty = assert(Accounts.accounts.empty(101))
			local legacy = Spec.rawPatch(empty, { revision = 0, activeDeletion = Spec.NIL, note = "old" })
			scene.seed("account/101", legacy)
			local loaded = Result.unwrap(repo.loadAccount(101))
			Spec.is(loaded.activeDeletion, false, loaded.note, "new")
			local desired = Spec.rawPatch(loaded, { revision = 1, note = "overwritten" })
			local saved = Result.unwrap(repo.compareAndSwapAccount(loaded, desired))
			expect(saved.note):toBe("new")
			expect(repo.compareAndSwapAccount(assert(Accounts.accounts.empty(101)), desired).ok):toBe(false)
		end)

		it("amends an account through a guarded update and returns the amendment's own refusal", function()
			local repo = repository()
			local loaded = Result.unwrap(repo.loadAccount(101))
			local amended = repo.amendAccount(101, function(raw: unknown): (unknown, string?)
				local current = assert(Accounts.accounts.validateStored(raw))
				return Spec.rawPatch(current, { revision = current.revision + 1, note = "amended" }), nil
			end)
			local saved = Result.unwrap(amended)
			Spec.is(saved.note, "amended", saved.revision, loaded.revision + 1)
			local rejected = repo.amendAccount(101, function(raw: unknown): (unknown, string?)
				return raw, "quota_exhausted"
			end)
			refusedExactly(rejected, "quota_exhausted")
		end)

		it("refuses an unreadable account and inexact repository dependencies", function()
			local accounts = Accounts.new()
			accounts.scene.seed(assert(accounts.accountKey(101)), { userId = 101, corrupt = true })
			refusedExactly(accounts.repository.loadAccount(101), "account_readback_invalid")
			local scene = Store.new(Spec.always(10))
			local unkeyed = assert(Accounts.family.repository({
				accounts = scene.backend,
				names = scene.backend,
				leases = scene.backend,
				accountKeyFor = Spec.none,
				nameKeyFor = Spec.none,
				leaseKeyFor = Spec.none,
			}))
			refused(unkeyed.loadAccount(101), "identity_invalid")
			refused(unkeyed.acquireAccountLease(101, "s", "a", 1, 180), "identity_invalid")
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
			local released = Spec.rawPatch(lease(2, 1), { sessionId = false, acquisitionId = false, expiresAtUnix = 0 })
			expect(AccountLease.cleared(Result.ok(released), 101, 1, 1)):toBe(true)
			expect(select(2, AccountLease.cleared(Result.ok(released), 101, 2, 1))):toBe("lease_readback_invalid")
			expect(select(2, AccountLease.cleared(Result.ok({}), 101, 1, 1))):toBe("lease_readback_invalid")
		end)
	end)
end
