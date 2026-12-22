--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Assembly = require("./roster-lobby-assembly")
local Bdd = require("@verify/src/bdd")
local Codec = require("../kernel/codec")
local Engine = require("../../tools/fixtures/engine")
local ProfileLayout = require("../core/persistence/profile-layout")
local ProfileStore = require("./profile-store")
local Result = require("../kernel/result")
local Roblox = require("@verify/src/roblox")
local Roster = require("../core/identity/roster")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Sheet = {
	userId: number,
	characterId: string,
	name: string,
	realmId: string,
	classId: string,
	level: number,
}
type Shape = {
	name: string,
	layout: ProfileLayout.Layout,
	created: (Value.Raw) -> Value.Raw,
	released: (Value.Raw, number) -> Value.Raw,
}

local USER = 101
local CHARACTER = "character.a"
local KEY = "profile/" .. CHARACTER
local LEASE_SECONDS = 180

local roster = Roster.create(Accounts.policy)

local shapes: { Shape } = {
	{
		name = "the default envelope",
		layout = ProfileLayout.envelope,
		created = function(data: Value.Raw): Value.Raw
			return { kind = "play.profile", version = 1, lock = { lockExpiry = 0 }, revision = 1, data = data }
		end,
		released = function(data: Value.Raw, revision: number): Value.Raw
			return { kind = "play.profile", version = 1, lock = { lockExpiry = 0 }, revision = revision, data = data }
		end,
	},
	{
		name = "a flat layout",
		layout = Accounts.flatLayout,
		created = function(data: Value.Raw): Value.Raw
			local row = table.clone(data)
			row.__revision = 1
			return row
		end,
		released = function(data: Value.Raw, revision: number): Value.Raw
			local row = table.clone(data)
			row.__revision = revision
			return row
		end,
	},
}

local function row(level: number): Value.Raw
	return {
		userId = USER,
		characterId = CHARACTER,
		name = "Example One",
		realmId = "red",
		classId = "fighter",
		level = level,
		version = 2,
	}
end

local function sheet(level: number): Sheet
	return {
		userId = USER,
		characterId = CHARACTER,
		name = "Example One",
		realmId = "red",
		classId = "fighter",
		level = level,
	}
end

local function decode(fields: Value.Raw): (Sheet?, string?)
	local userId, level = Value.whole(fields.userId, 1, 9007199254740991), Value.whole(fields.level, 1, 1000)
	local characterId, name, realmId, classId = fields.characterId, fields.name, fields.realmId, fields.classId
	if
		userId == nil
		or level == nil
		or type(characterId) ~= "string"
		or type(name) ~= "string"
		or type(realmId) ~= "string"
		or type(classId) ~= "string"
	then
		return nil, "profile_invalid"
	end
	return {
		userId = userId,
		characterId = characterId,
		name = name,
		realmId = realmId,
		classId = classId,
		level = level,
	},
		nil
end

local function encode(profile: Sheet): unknown
	return {
		version = 2,
		userId = profile.userId,
		characterId = profile.characterId,
		name = profile.name,
		realmId = profile.realmId,
		classId = profile.classId,
		level = profile.level,
	}
end

local function levelUp(profile: Sheet): (Sheet?, string?)
	profile.level += 1
	return profile, nil
end

local function request(sessionId: string)
	return { userId = USER, characterId = CHARACTER, sessionId = sessionId, acquisitionId = "admit:" .. sessionId }
end

local function world(layout: ProfileLayout.Layout?)
	local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
	local clock = Engine.clock(environment)
	local accounts = Accounts.new(nil, clock.clock)
	accounts.commit(USER, CHARACTER, "Example One")
	local serial = 0
	local config: Assembly.Config<Accounts.Extra, Accounts.Selection, Accounts.Profile> = {
		repository = accounts.repository,
		store = accounts.scene.store,
		layout = layout,
		keys = {
			lease = Accounts.leaseKey,
			tombstone = function(userId: number): string
				return "deleted/" .. tostring(userId)
			end,
		},
		leases = Accounts.leases,
		leaseRecord = Accounts.leaseRecord,
		leaseSeconds = LEASE_SECONDS,
		profiles = {
			key = Accounts.profiles.key,
			live = function(record: unknown, at: number): boolean
				return Accounts.liveHolder(record, at) ~= nil
			end,
			arrived = function(): boolean
				return false
			end,
		},
		admitter = function(ports: Assembly.AdmitterPorts<Accounts.Profile>)
			return Accounts.admission.admitter({
				loadAccount = ports.loadAccount,
				acquireLease = ports.acquireLease,
				releaseLease = ports.releaseLease,
				readProfile = ports.readProfile,
				createProfile = ports.createProfile,
				clock = ports.clock,
				profiles = Accounts.profiles,
			})
		end,
		creation = Accounts.family.authority,
		approveName = function(): (boolean, string?)
			return true, nil
		end,
		persistence = Accounts.deletion.persistence,
		deletion = Accounts.deletion.authority,
		roster = roster,
		guid = function(): string
			serial += 1
			return "g" .. tostring(serial)
		end,
		clock = clock.clock,
	}
	local lobby = assert(Assembly.assemble(config))
	local binding = accounts.admission(nil, layout)

	local function server(sessionId: string)
		return ProfileStore.create({
			store = accounts.scene.store,
			owner = Engine.owner(environment, environment.root),
			layout = layout,
			schema = {
				version = 2,
				versionField = "version",
				migrate = Codec.migrations({ version = 2, oldest = 2, versionField = "version", steps = {} }),
				decode = decode,
				encode = encode,
				create = function(_subjectId: string): Sheet
					return sheet(1)
				end,
			},
			sessionId = sessionId,
			keyFor = function(subjectId: string): string
				return "profile/" .. subjectId
			end,
			clock = clock.clock,
			schedule = clock.schedule,
			spawn = function(callback: () -> ()): () -> ()
				local pending = environment.scheduler.spawn(callback)
				return function()
					environment.scheduler.cancel(pending)
				end
			end,
			wait = function()
				environment.scheduler.wait(0.25)
			end,
			leaseSeconds = 30,
			renewalSeconds = 10,
			retrySeconds = 1,
			drainSeconds = 5,
		})
	end

	local function admitBound(sessionId: string, release: boolean)
		local admitted = binding.admit(request(sessionId))
		local lease = admitted.lease
		if release and admitted.ok and lease ~= nil then
			assert(binding.release(USER, CHARACTER, sessionId, lease.acquisitionId, lease.revision).ok)
		end
		return admitted
	end

	local function admitLobby(sessionId: string, release: boolean)
		local admitted = lobby.admit(request(sessionId))
		local lease = admitted.lease
		if release and admitted.ok and lease ~= nil then
			assert(lobby.accounts.releaseLease(USER, CHARACTER, sessionId, lease.acquisitionId, lease.revision).ok)
		end
		return admitted
	end

	return {
		clock = clock,
		values = accounts.scene.values,
		server = server,
		admitBound = admitBound,
		admitLobby = admitLobby,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	for _, shape in shapes do
		describe("profile store and character admission over one key in " .. shape.name, function()
			it("admits through both admissions what the profile store created, changed and released", function()
				local f = world(shape.layout)
				local store = f.server("server-a")
				local loaded = Result.unwrap(store.load(CHARACTER))
				expect(loaded.created):toBe(true)
				expect(store.commit(CHARACTER, levelUp).outcome):toBe("committed")
				local during = f.admitBound("session.1", true)
				expect(during.ok):toBe(true)
				expect(during.profile):toEqual(row(2))
				expect(f.admitLobby("session.2", true).profile):toEqual(row(2))
				expect(store.release(CHARACTER).ok):toBe(true)
				expect(f.values[KEY]):toEqual(shape.released(row(2), 3))
				local bound = f.admitBound("session.3", true)
				expect(bound.ok):toBe(true)
				expect(bound.profile):toEqual(row(2))
				local assembled = f.admitLobby("session.4", true)
				expect(assembled.ok):toBe(true)
				expect(assembled.profile):toEqual(row(2))
				expect(f.values[KEY]):toEqual(shape.released(row(2), 3))
				local again = Result.unwrap(f.server("server-b").load(CHARACTER))
				expect(again.created):toBe(false)
				expect(again.imported):toBe(false)
				expect(again.profile):toEqual(sheet(2))
				expect(again.revision):toBe(4)
			end)

			it("loads in the profile store what the store binding created", function()
				local f = world(shape.layout)
				local admitted = f.admitBound("session.1", true)
				expect(admitted.ok):toBe(true)
				expect(admitted.profile):toEqual(row(1))
				expect(f.values[KEY]):toEqual(shape.created(row(1)))
				local store = f.server("server-a")
				local loaded = Result.unwrap(store.load(CHARACTER))
				expect(loaded.created):toBe(false)
				expect(loaded.imported):toBe(false)
				expect(loaded.migratedFrom):toBe(nil)
				expect(loaded.profile):toEqual(sheet(1))
				expect(loaded.revision):toBe(2)
				expect(store.commit(CHARACTER, levelUp).outcome):toBe("committed")
				expect(store.release(CHARACTER).ok):toBe(true)
				expect(f.admitLobby("session.2", true).profile):toEqual(row(2))
				expect(f.admitBound("session.3", true).profile):toEqual(row(2))
			end)

			it("loads in the profile store what the lobby assembly created", function()
				local f = world(shape.layout)
				local admitted = f.admitLobby("session.1", true)
				expect(admitted.ok):toBe(true)
				expect(admitted.profile):toEqual(row(1))
				expect(f.values[KEY]):toEqual(shape.created(row(1)))
				local store = f.server("server-a")
				local loaded = Result.unwrap(store.load(CHARACTER))
				expect(loaded.created):toBe(false)
				expect(loaded.imported):toBe(false)
				expect(loaded.profile):toEqual(sheet(1))
				expect(loaded.revision):toBe(2)
				expect(store.commit(CHARACTER, levelUp).outcome):toBe("committed")
				expect(store.release(CHARACTER).ok):toBe(true)
				expect(f.admitBound("session.2", true).profile):toEqual(row(2))
				expect(f.admitLobby("session.3", true).profile):toEqual(row(2))
			end)

			it("keeps a lapsed character lease while the profile store's session is live", function()
				local f = world(shape.layout)
				expect(f.admitBound("session.1", false).ok):toBe(true)
				local store = f.server("server-a")
				expect(store.load(CHARACTER).ok):toBe(true)
				f.clock.advance(LEASE_SECONDS + 20)
				expect(store.holdsLock(CHARACTER)):toBe(true)
				expect(f.admitBound("session.2", true).reason):toBe("lease_held")
				expect(f.admitLobby("session.3", true).reason):toBe("lease_held")
				expect(store.release(CHARACTER).ok):toBe(true)
				local taken = f.admitBound("session.2", false)
				expect(taken.ok):toBe(true)
				expect(taken.profile):toEqual(row(1))
				expect(store.load(CHARACTER).ok):toBe(true)
				f.clock.advance(LEASE_SECONDS + 20)
				expect(f.admitLobby("session.3", true).reason):toBe("lease_held")
				expect(store.release(CHARACTER).ok):toBe(true)
				expect(f.admitLobby("session.3", true).ok):toBe(true)
			end)
		end)
	end

	describe("profile store and character admission over one key", function()
		it("refuse alike a format none of them reads and leave the stored value as it is", function()
			local f = world(ProfileLayout.envelope)
			local function newer(): Value.Raw
				return { kind = "play.profile", version = 2, lock = { lockExpiry = 0 }, revision = 7, data = row(4) }
			end
			f.values[KEY] = newer()
			expect(Result.reason(f.server("server-a").load(CHARACTER))):toBe("envelope_unsupported")
			expect(f.admitBound("session.1", true).reason):toBe("envelope_unsupported")
			expect(f.admitLobby("session.2", true).reason):toBe("envelope_unsupported")
			expect(f.values[KEY]):toEqual(newer())
		end)

		it("carry a bare profile stored before the layout through a layout that also reads the old shape", function()
			local upgrading: ProfileLayout.Layout = {
				read = function(raw: unknown): (ProfileLayout.Stored?, string?)
					local stored, reason = ProfileLayout.envelope.read(raw)
					if stored ~= nil or reason ~= "record_foreign" then
						return stored, reason
					end
					return { lock = { sessionId = nil, lockExpiry = 0 }, revision = nil, data = raw, ext = nil }, nil
				end,
				write = ProfileLayout.envelope.write,
			}
			local f = world(upgrading)
			f.values[KEY] = row(3)
			expect(f.admitBound("session.1", true).profile):toEqual(row(3))
			expect(f.admitLobby("session.2", true).profile):toEqual(row(3))
			expect(f.values[KEY]):toEqual(row(3))
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load(CHARACTER))
			expect(loaded.created):toBe(false)
			expect(loaded.imported):toBe(false)
			expect(loaded.profile):toEqual(sheet(3))
			expect(store.release(CHARACTER).ok):toBe(true)
			expect(f.values[KEY]):toEqual(shapes[1].released(row(3), 2))
			expect(f.admitBound("session.3", true).profile):toEqual(row(3))
			expect(f.admitLobby("session.4", true).profile):toEqual(row(3))

			local strict = world(ProfileLayout.envelope)
			strict.values[KEY] = row(3)
			expect(strict.admitBound("session.1", true).reason):toBe("record_foreign")
			expect(strict.admitLobby("session.2", true).reason):toBe("record_foreign")
			expect(strict.values[KEY]):toEqual(row(3))
		end)

		it("refuse an envelope when the admissions were given no layout, and still admit a bare profile", function()
			local f = world(nil)
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load(CHARACTER))
			expect(loaded.created):toBe(true)
			assert(store.release(CHARACTER).ok)
			local enveloped = shapes[1].released(row(1), 2)
			expect(f.values[KEY]):toEqual(enveloped)
			local bound = f.admitBound("session.1", true)
			expect(bound.ok):toBe(false)
			expect(bound.reason):toBe("layout_required")
			local lobby = f.admitLobby("session.2", true)
			expect(lobby.ok):toBe(false)
			expect(lobby.reason):toBe("layout_required")
			expect(f.values[KEY]):toEqual(enveloped)

			local bare = world(nil)
			bare.values[KEY] = row(3)
			expect(bare.admitBound("session.1", true).profile):toEqual(row(3))
			expect(bare.admitLobby("session.2", true).profile):toEqual(row(3))
			expect(bare.values[KEY]):toEqual(row(3))
		end)
	end)
end
