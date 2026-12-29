--!strict

local Fellowship = require("../../src/core/social/fellowship")
local Formation = require("../../src/core/social/formation")
local Groups = require("../../src/core/social/group")
local Ports = require("./ports")
local Records = require("../../src/roblox/social-records")
local Warband = require("../../src/core/social/warband")

local Social = {}

export type Counters = { writes: number, clock: number }
export type Options = { requiredFounders: number?, fee: number?, store: Records.Store? }

local REALMS = { realm_a = true, realm_b = true, realm_c = true }
local NAME_IDS = { group_a = true, group_b = true, group_c = true }

local fellowshipSettings: Fellowship.Config = {
	inviteTtlSec = 300,
	maxMembers = 300,
	maxOfficers = 12,
	maxAudit = 8,
	stewardAbsenceSec = 30 * 24 * 60 * 60,
	maxInvites = 16,
	maxReceipts = 64,
	maxTime = 1000000000000,
	maxNameLength = 64,
	realms = REALMS,
	nameIds = NAME_IDS,
	pursuits = {
		exploration = true,
		questing = true,
		dungeons = true,
		crafting_trade = true,
		realm_war = true,
		fellowship_roleplay = true,
	},
	paces = { easygoing = true, steady = true, dedicated = true },
	welcomes = { new_players = true, all_levels = true, experienced = true },
	maxId = 128,
	maxRevision = 1000000000,
	maxFingerprint = 512,
	maxPursuits = 3,
	requiredFounders = 5,
}
local formationSettings: Formation.Config = {
	requiredFounders = 5,
	fee = 1000,
	formationTtlSec = 600,
	maxReceipts = 32,
	maxTime = 1000000000000,
	maxNameLength = 64,
	realms = REALMS,
	nameIds = NAME_IDS,
	fellowshipPrefix = "fellowship:",
	maxFormationId = 100,
	maxId = 128,
	maxRevision = 1000000000,
	maxFingerprint = 512,
}
local warbandSettings: Warband.Config = {
	maxParties = 20,
	inviteSeconds = 60,
	transferSeconds = 30,
	successionSeconds = 60,
	orders = { Attack = true, Defend = true, Regroup = true, NeedAid = true },
	realms = REALMS,
	maxId = 128,
	maxInteger = 9007199254740991,
	maxAssistants = 2,
}
local warbandCore = Warband.warband(warbandSettings)
local homeSlots = { slots = { { id = "home", hubId = "hall", realmId = "realm_a", label = "Hall" } } }

Social.fellowship, Social.formation, Social.warband = fellowshipSettings, formationSettings, warbandSettings
Social.group = {
	recoveryTtlSec = 100,
	relationsMaxAgeSec = 15,
	maxTickets = 4,
	maxRoster = 8,
	maxRevision = 10000,
	maxTime = 1000000000000,
	maxId = 128,
	maxFingerprint = 512,
}
local homeRealms: { [string]: boolean } = { realm_a = true }
Social.homes = { maxIdLength = 128, maxLabelLength = 32, maxSlots = 3, realms = homeRealms }

function Social.relations(userId: number, at: number, blocked: { number }?, eligible: boolean?): Groups.Relations
	return {
		readAtSec = at,
		memberUserId = userId,
		moderationEligible = eligible ~= false,
		blockedUserIds = blocked or {},
		moderationDeniedUserIds = {},
		optedOutUserIds = {},
	}
end

function Social.rig(
	readback: ((unknown) -> unknown)?,
	options: Options?
): (Records.Service, { [string]: unknown }, Counters)
	local guildPolicy = table.clone(fellowshipSettings)
	local formationPolicy = table.clone(formationSettings)
	if options ~= nil then
		guildPolicy.requiredFounders = options.requiredFounders or guildPolicy.requiredFounders
		formationPolicy.requiredFounders = guildPolicy.requiredFounders
		formationPolicy.fee = options.fee or formationPolicy.fee
	end
	local values: { [string]: unknown } = {}
	local counters = { writes = 0, clock = 100 }
	local service = assert(Records.create({
		store = if options and options.store
			then options.store
			else {
				read = function(key: string): Records.Outcome
					return { ok = true, value = values[key], reason = nil }
				end,
				update = function(key: string, transform: (unknown) -> unknown): Records.Outcome
					local nextValue = transform(values[key])
					if nextValue == nil then
						return { ok = false, value = nil, reason = "callback_cancelled" }
					end
					counters.writes += 1
					values[key] = nextValue
					local value = if readback ~= nil then readback(nextValue) else nextValue
					return { ok = true, value = value, reason = nil }
				end,
			},
		keyFor = function(fellowshipId: string): string
			return "fellowship/" .. fellowshipId
		end,
		memberKeyFor = function(userId: number): string
			return "member/" .. tostring(userId)
		end,
		clock = function(): number
			return counters.clock
		end,
		fellowship = Fellowship.fellowship(guildPolicy),
		formation = Formation.formation(formationPolicy),
		warband = { project = warbandCore.read, found = warbandCore.found, transition = warbandCore.transition },
	}))
	return service, values, counters
end

function Social.scene()
	local records, _values, counters = Social.rig(nil, { requiredFounders = 2, fee = 7 })
	local notified: { string } = {}
	return {
		records = records,
		counters = counters,
		notified = notified,
		eventId = Ports.serial("event-"),
		homeCatalog = Ports.always(homeSlots),
		clock = function(): number
			return counters.clock
		end,
		nameFor = function(userId: number): string?
			return "player-" .. userId
		end,
		realmFor = function(userId: number): string?
			return if userId == 3 then "realm_b" else "realm_a"
		end,
		relationsFor = function(userId: number, _others: { number }, at: number): Groups.Relations?
			return Social.relations(userId, at)
		end,
		notify = function(fellowshipId: string)
			table.insert(notified, fellowshipId)
		end,
	}
end

return table.freeze(Social)
