--!strict

local Rig = require("@play/src/roblox/equipment-rig")

type Owner = { disposed: boolean, resources: number }

local active: Owner? = nil
local owners: { Owner } = {}
local function settle<T...>(prior: Owner?, ok: boolean, ...: T...): T...
	active = prior
	if not ok then
		error((...), 0)
	end
	return ...
end
local ownership: Rig.Ownership<Owner, number> = {
	current = function(): Owner?
		return active
	end,
	create = function(): Owner
		local owner = { disposed = false, resources = 0 }
		table.insert(owners, owner)
		return owner
	end,
	run = function<T...>(owner: Owner, build: () -> T...): T...
		local prior = active
		active = owner
		return settle(prior, pcall(build))
	end,
	dispose = function(owner: Owner)
		owner.disposed = true
		owner.resources = 0
	end,
	checkpoint = function(owner: Owner): number
		return owner.resources
	end,
	rollback = function(owner: Owner, checkpoint: number)
		owner.resources = checkpoint
	end,
}

local now = 0
local function step()
	now += 1
end
local function clock(): number
	return now
end
local built: { [string]: string } = {}
local cache: Rig.MeshCache<string, string> = {
	peek = function(key: string): string?
		return built[key]
	end,
	get = function(key: string): string?
		if key == "missing" then
			return nil
		end
		built[key] = "mesh:" .. key
		return built[key]
	end,
}
local adopted: { string } = {}
local reports: { string } = {}
local function adopt(mesh: string)
	table.insert(adopted, mesh)
end
local function report(reason: string)
	table.insert(reports, reason)
end

local attached: { string } = {}
local refusals: { string } = {}
local batchHost: Rig.BatchHost<string, string, Owner> = {
	slot = function(application: string): string
		return application
	end,
	pieceSlot = function(piece: string): string?
		return (string.gsub(piece, "^mesh:", ""))
	end,
	permitted = function(application: string): string?
		return if application == "back" then "slot_locked" else nil
	end,
	createOwner = ownership.create,
	run = ownership.run,
	dispose = ownership.dispose,
	make = function(application: string): ({ string }?, string?)
		return { "mesh:" .. application }, nil
	end,
	attach = function(_application: string, piece: string): string?
		table.insert(attached, piece)
		return nil
	end,
	assertCurrent = function() end,
	refused = function(application: string, reason: string)
		table.insert(refusals, application .. ":" .. reason)
	end,
}
local state: Rig.BatchState<string, Owner> = { accessoryOwners = {} }
local retiredOwners: { [Owner]: boolean } = {}
local retiredPieces: { [string]: boolean } = {}

local lifetime = Rig.lifetime(ownership, adopt, report)
local meshes = Rig.meshCache(cache, 2)
local mesh = lifetime.attempt(function(): string?
	return meshes.resolve("head", step, clock)
end)
assert(mesh == "mesh:head" and not meshes.isInFlight("head"))
local refused = lifetime.attempt(function(): string?
	assert(ownership.current()).resources = 3
	return nil
end)
assert(refused == nil and owners[2].resources == 0)
local applied, failures = Rig.applyBatch(batchHost, state, { "head", "back" }, {}, {}, {}, retiredOwners, retiredPieces)
assert(#applied == 1 and failures[1].reason == "slot_locked")
lifetime.disposeLoose()

assert(#owners == 3 and owners[1].disposed and owners[2].disposed and not owners[3].disposed)
assert(state.accessoryOwners["mesh:head"] == owners[3] and attached[1] == "mesh:head")
assert(refusals[1] == "back:slot_locked" and next(retiredOwners) == nil and next(retiredPieces) == nil)
assert(not pcall(meshes.resolve, "missing", step, clock) and not meshes.isInFlight("missing"))
meshes.refuse("head")
assert(meshes.isRefused("head") and meshes.refusedCount() == 1 and not pcall(meshes.resolve, "head", step, clock))
meshes.reset()
assert(meshes.refusedCount() == 0 and meshes.resolve("head", step, clock) == "mesh:head")
local fresh, stale = pcall(lifetime.afterExternal, function(): boolean
	return false
end, true, "mesh:late")
assert(not fresh and stale == lifetime.stale and adopted[1] == "mesh:late" and owners[4].disposed and #reports == 0)
assert(now == 0)
