--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Result = require("../../../kernel/result")
local Spec = require("../../../../tools/fixtures/spec")
local Store = require("../../../kernel/store")
local Value = require("../../../kernel/value")

type World = typeof(Accounts.new())
type Holder = (unknown, number) -> string?

local CHARACTER = "character.a"
local REQUEST = { userId = 101, characterId = CHARACTER, sessionId = "session.1", acquisitionId = "acquire.1" }

local function requestWith(sessionId: string, acquisitionId: string): { [unknown]: unknown }
	return Spec.rawPatch(REQUEST, { sessionId = sessionId, acquisitionId = acquisitionId })
end

local function memoryWorld()
	local world = Accounts.new()
	world.commit(101, CHARACTER, "Example One")
	return world
end

local function created(): Accounts.Profile
	return assert(memoryWorld().admission().admit(REQUEST).profile)
end

local function bindingOver(world: World, now: number, store: Store.Port?, holder: Holder?)
	return Accounts.admission.binding({
		loadAccount = function(userId: number): unknown
			return world.repository.loadAccount(userId)
		end,
		store = store or world.scene.store,
		leaseKey = Accounts.leaseKey,
		profiles = Accounts.profiles,
		liveHolder = holder or Accounts.liveHolder,
		clock = Spec.always(now),
	})
end

local function lockedProfile(world: World, sessionId: string, expiresAt: number)
	local key = assert(Accounts.profiles.key(CHARACTER))
	local lock = { sessionId = sessionId, expiresAt = expiresAt }
	world.scene.values[key] = table.freeze(Spec.rawPatch(world.scene.values[key], { lock = lock }))
end

local function leaseRow(world: World): { [unknown]: unknown }
	return assert(Value.raw(world.scene.values[Accounts.leaseKey(CHARACTER)]))
end

return function(test: typeof(Bdd.create(...)))
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-profile-admission store binding", function()
		it("hydrates the committed character and shares the scoped lease with direct release", function()
			local world = memoryWorld()
			local binding = world.admission()
			local admitted = binding.admit(REQUEST)
			expect(admitted.ok):toBe(true)
			local profile = assert(Value.raw(world.scene.values["profile/" .. CHARACTER]))
			Spec.is(profile.characterId, CHARACTER, leaseRow(world).expiresAt, 190)
			local revision = assert(admitted.lease).revision
			local competing = requestWith("foreign", "foreign")
			expect(binding.admit(competing).reason):toBe("lease_held")
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 10, 180).ok):toBe(false)
			expect(binding.release(101, CHARACTER, "foreign", "foreign", revision)):toEqual({
				ok = false,
				reason = "release_failed",
			})
			expect(leaseRow(world).sessionId):toBe("session.1")
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", revision)):toEqual({ ok = true })
			expect(leaseRow(world).sessionId):toBeNil()
		end)

		it("renews the admission lease and releases only the renewed revision", function()
			local world = memoryWorld()
			local binding = world.admission()
			local admitted = binding.admit(REQUEST)
			local revision = assert(admitted.lease).revision
			local renewed = binding.lease.renew(CHARACTER, "session.1", "acquire.1", revision)
			expect(renewed.ok):toBe(true)
			local next = assert(renewed.value).revision
			expect(next):toBe(revision + 1)
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", revision).ok):toBe(false)
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", next).ok):toBe(true)
			expect(binding.lease.acquire(CHARACTER, "next", "next", 11, 180).ok):toBe(true)
		end)

		it("keeps a lapsed lease while its holder's profile session is live, then allows takeover", function()
			local world = memoryWorld()
			local binding = world.admission()
			expect(binding.admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 480)
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).reason):toBe("lease_held")
			expect(leaseRow(world).sessionId):toBe("session.1")
			lockedProfile(world, "session.1", 200)
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(true)
			expect(leaseRow(world).sessionId):toBe("foreign")
		end)

		it("keeps a lapsed lease when the live-holder hook throws", function()
			local world = memoryWorld()
			expect(world.admission().admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 200)
			local binding = bindingOver(world, 300, nil, function(): string?
				error("holder unavailable")
			end)
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(false)
			expect(leaseRow(world).sessionId):toBe("session.1")
		end)

		it("reads the holder's profile outside the atomic lease update", function()
			local world = memoryWorld()
			local inside = false
			local reads = 0
			local port = {
				read = function(key: string)
					assert(not inside, "profile read inside an atomic update")
					reads += 1
					return world.scene.store.read(key)
				end,
				update = function(key: string, transform: (unknown) -> unknown)
					return world.scene.store.update(key, function(current: unknown): unknown
						inside = true
						local value = transform(current)
						inside = false
						return value
					end)
				end,
			}
			local binding = bindingOver(world, 300, port)
			expect(binding.admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 200)
			Spec.is(binding.lease.acquire(CHARACTER, "next", "next", 600, 180).ok, true, reads > 0, true)
		end)

		it("consumes a departure fence once and refuses its replay by a later arrival", function()
			local world = memoryWorld()
			local binding = world.admission()
			local departure = binding.lease.acquire(CHARACTER, "door", "departure", 1, 180)
			expect(departure.ok):toBe(true)
			local fence = assert(departure.value).revision
			expect(binding.lease.release(CHARACTER, "door", "departure", fence).ok):toBe(true)
			local arrived = binding.admit(REQUEST)
			expect(arrived.ok):toBe(true)
			local claim = {
				characterId = CHARACTER,
				sessionId = "session.1",
				acquisitionId = "acquire.1",
				revision = assert(arrived.lease).revision,
				fence = fence,
				atUnix = 10,
			}
			expect(binding.fence(claim)):toEqual({ ok = true })
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", claim.revision).ok):toBe(true)
			local nextArrival = binding.admit(requestWith("server.2", "arrival.2"))
			expect(nextArrival.ok):toBe(true)
			claim.sessionId = "server.2"
			claim.acquisitionId = "arrival.2"
			claim.revision = assert(nextArrival.lease).revision
			expect(binding.fence(claim).ok):toBe(false)
			expect(assert(Value.raw(leaseRow(world).arrival)).sessionId):toBe("session.1")
			expect(binding.release(101, CHARACTER, "server.2", "arrival.2", claim.revision).ok):toBe(true)
		end)

		it("releases its lease when the profile store read fails", function()
			local world = memoryWorld()
			local key = assert(Accounts.profiles.key(CHARACTER))
			local binding = bindingOver(world, 10, {
				read = function(read: string)
					return if read == key then Result.fail("store_failure") else world.scene.store.read(read)
				end,
				update = world.scene.store.update,
			})
			local result = binding.admit(REQUEST)
			Spec.is(result.reason, "profile_read_failed", result.releaseReason, nil)
			Spec.is(leaseRow(world).sessionId, nil, world.scene.values[key], nil)
		end)

		it("returns a concurrent winner's profile instead of claiming its own create", function()
			local world = memoryWorld()
			local key = assert(Accounts.profiles.key(CHARACTER))
			local winner = created()
			local binding = bindingOver(world, 10, {
				read = world.scene.store.read,
				update = function(updated: string, transform: (unknown) -> unknown)
					if updated == key then
						transform(nil)
						world.scene.values[key] = winner
					end
					return world.scene.store.update(updated, transform)
				end,
			})
			local result = binding.admit(REQUEST)
			expect(result.ok):toBe(true)
			Spec.equal(result.profile, winner, world.scene.values[key], winner)
		end)
	end)
end
