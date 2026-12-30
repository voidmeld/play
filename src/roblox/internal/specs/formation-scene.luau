--!strict

local Formation = require("../../../core/social/formation")
local Formations = require("../../social-formation")
local Groups = require("../../../core/social/group")
local Homes = require("../../../core/social/guildhome")
local Social = require("../../../../tools/fixtures/social")
local SocialHost = require("../../social-host")
local Spec = require("../../../../tools/fixtures/spec")
local Transfer = require("../../profile-transfer")
local Value = require("../../../kernel/value")

local inviters: { unknown } = {}
local Scene = { inviters = inviters }

local group = Groups.group(Social.group)
local homeConfig = table.clone(Social.homes)
homeConfig.realms = { realm_a = true, realm_b = true }
local homes = Homes.guildhome(homeConfig)
local catalog = { slots = { { id = "home", hubId = "hub", realmId = "realm_a", label = "Home" } } }

local function admit(adm: unknown, reqv: unknown, at: unknown, auth: Groups.Authority?): Groups.Decision
	local raw = Value.raw(reqv)
	table.insert(inviters, if raw ~= nil then raw.inviterUserId else nil)
	return group.admit(adm, reqv, at, auth)
end

function Scene.rig(founders: number?)
	local faults = Spec.faultStore()
	local requiredFounders = founders or 2
	local records, _v, counters =
		Social.rig(nil, { requiredFounders = requiredFounders, fee = 7, store = faults.store })
	local host, seq = SocialHost.fellowships(records), Spec.serial("event-")
	local balances: { [number]: number } = { [1] = 50, [2] = 50, [4] = 50, [5] = 3 }
	local held: { [string]: boolean }, committed: { [string]: boolean }, refunded: { [string]: boolean } = {}, {}, {}
	local blocked: { [number]: { number } }, unread: { [number]: boolean }, ineligible: { [number]: boolean } =
		{}, {}, {}
	local realms: { [number]: string } = { "realm_a", "realm_a", "realm_b", "realm_a", "realm_a", [7] = "realm_a" }
	local names: { [number]: string } = { "One", "Two", "Three", "Four", "Five", "Six" }
	local ledger: { string }, notified: { string } = {}, {}
	local fee: Formations.FeePort = {
		hold = function(u: number, k: string): Transfer.Result
			table.insert(ledger, `hold {u} {k}`)
			if (balances[u] or 0) < 7 then
				return { ok = false, outcome = "rejected", reason = "coin_insufficient" }
			end
			balances[u], held[k] = balances[u] - 7, true
			return { ok = true, outcome = "committed" }
		end,
		commit = function(u: number, k: string): Transfer.Result
			table.insert(ledger, `commit {u} {k}`)
			if not held[k] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			committed[k] = true
			return { ok = true, outcome = "committed" }
		end,
		refund = function(u: number, k: string): Transfer.Result
			table.insert(ledger, `refund {u} {k}`)
			if refunded[k] then
				return { ok = true, outcome = "replayed" }
			end
			if not held[k] or committed[k] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			balances[u], refunded[k] = balances[u] + 7, true
			return { ok = true, outcome = "committed" }
		end,
	}
	local relationsFor: ((number, { number }, number) -> Groups.Relations?)? = function(u, _others, at)
		return if unread[u] then nil else Social.relations(u, at, blocked[u], not ineligible[u])
	end
	local deps = {
		fellowshipRecords = records,
		guildHomeCatalog = Spec.always(catalog),
		guildFee = fee,
		realmFor = function(u: number): string?
			return realms[u]
		end,
		clock = function(): number
			return counters.clock
		end,
		relationsFor = relationsFor,
	}
	local api = Formations.configure({
		slotFor = homes.slotFor,
		admit = admit,
		requiredFounders = requiredFounders,
		fee = 7,
		proposerFallback = "Founder",
	})
	local function serviceFor(h: SocialHost.Host): Formations.Service
		return api.create(
			deps,
			h,
			function(u: number): string?
				return names[u]
			end,
			seq,
			function(id: string)
				table.insert(notified, id)
			end
		)
	end
	local users = { blocked = blocked, unread = unread, ineligible = ineligible, realms = realms, names = names }
	return {
		service = serviceFor(host),
		records = records,
		host = host,
		faults = faults.hooks,
		unreadable = faults.unreadable,
		counters = counters,
		balances = balances,
		ledger = ledger,
		notified = notified,
		users = users,
		deps = deps,
		serviceFor = serviceFor,
	}
end

function Scene.settled(response: Formations.FormationResponse): Formation.State
	assert(response.ok and response.state ~= nil)
	return response.state
end

export type World = typeof(Scene.rig())

function Scene.no(r: string)
	return { ok = false, state = nil, replayed = false, reason = r }
end

function Scene.incoming(id: string, g: string, p: string)
	return { active = false, incoming = { formationId = id, nameId = g, proposerName = p }, feeCopper = 7 }
end

function Scene.forming(id: string, g: string, pId: number, pName: string)
	return {
		active = true,
		phase = "forming",
		formationId = id,
		nameId = g,
		invitedCount = 0,
		needed = 0,
		founders = { { userId = pId, displayName = pName }, { userId = 2, displayName = "Two" } },
		expiresAtSec = 700,
		feeCopper = 7,
		feeState = "held",
		isProposer = false,
		canComplete = false,
		incoming = false,
	}
end

function Scene.charter(s: World, id: string?)
	local r = s.records.readFormation(id or "event-1")
	assert(r.ok)
	return r.state
end

function Scene.pointer(s: World, u: number)
	return s.records.readProposerFormation(u).formationId
end

function Scene.membership(s: World, u: number)
	return s.records.readMembership(u).membership
end

function Scene.failKey(s: World, k: string, at: number?, unreadableKey: string?)
	s.faults.before = function(key: string, n: number): string?
		if key == k and (at == nil or n == at) then
			if unreadableKey ~= nil then
				s.unreadable[unreadableKey] = true
			end
			return "store_unavailable"
		end
		return nil
	end
end

return Scene
