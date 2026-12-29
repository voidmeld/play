--!strict

local Cast = require("../../src/core/cast/queue")
local Conversation = require("../../src/core/dialogue/conversation")
local Debt = require("../../src/core/death/debt")
local Decision = require("../../src/core/loot/decision")
local Diminishing = require("../../src/core/control/diminishing")
local Hits = require("../../src/core/combat/hits")
local Instance = require("./instance")
local Loot = require("../../src/core/loot/roll")
local Membership = require("../../src/core/social/membership")
local Release = require("../../src/core/death/release")
local Revive = require("../../src/core/death/revive")
local Roster = require("../../src/core/social/roster")
local Session = require("../../src/core/dialogue/session")
local Sheet = require("../../src/core/stats/sheet")
local Threat = require("../../src/core/threat/table")

type Offer = { kind: "enter" }
export type Point = { x: number, y: number, z: number }
export type Fighter = {
	accountId: string,
	characterId: string,
	sheet: Sheet.Sheet,
	hp: number,
	xp: number,
	kind: string,
	melee: boolean,
	position: Point,
}

local membership = Membership.membership({
	maxMembers = 3,
	minimumPartyMembers = 2,
	disconnectGraceSec = 60,
	leaderSuccessionSec = 30,
	leaderTransferTtlSec = 10,
	inviteTtlSec = 20,
	maxText = 64,
	maxAt = 100000,
	realms = { north = true },
	defaultLootMode = "need_greed",
})
local SLOTS: { [string]: string } = { chest = "armor", hand = "weapon" }
local ITEMS: { [string]: unknown } = {
	plate = { slot = "armor", stats = { armor = 100, vigor = 20 } },
	jerkin = { slot = "armor", stats = { armor = 25, vigor = 5 } },
	mace = { slot = "weapon", stats = { might = 10 } },
	staff = { slot = "weapon", stats = { might = 22 } },
	bow = { slot = "weapon", stats = { might = 14 } },
}
local stats = Sheet.rules({
	keys = { "armor", "might", "vigor" },
	slotAccepts = function(slot: string, category: string): boolean
		return SLOTS[slot] == category
	end,
	tier = { levels = 10, soft = { might = 60 }, overSoft = 0.5 },
	health = { base = 100, perLevel = 10, stat = "vigor" },
	armor = { stat = "armor", constant = 100 },
	values = { attack = { base = 5, terms = { { stat = "might" } } } },
	base = function(level: number): Sheet.Values
		return { might = level * 2, vigor = level }
	end,
})
local function resolve(itemId: string): unknown
	return ITEMS[itemId]
end

local hits = Hits.rules({
	miss = { base = 0.05, perLevelAbove = 0.01, perSkillBelowCap = 0.001, max = 0.5 },
	skill = { perLevel = 5, upFloor = 0.1, favoredGap = 0 },
	crit = { chance = 0.2, multipliers = { weapon = 1.5, spell = 2 } },
	blockFraction = 0.5,
	flatMiss = 0,
	roll = Hits.exactRoll,
})
local threatRules = Threat.rules({ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 })

local control = Diminishing.rules({
	resetSec = 18,
	multipliers = { 1, 0.5, 0 },
	categories = {
		stun = { family = "stuns", durationCapSec = 5, immunityPrice = 0, immunityMinSec = 0, immunityMaxSec = 0 },
	},
})
local release = Release.release({ holdSec = 3 })
local revive = Revive.revive({ windowSec = 30, nearbyRange = 40, reach = 5, healthFraction = 0.4 })
local debt = Debt.debt({ startLevel = 5, slice = 0.1 })
local rewards = Roster.sharing({
	projectParty = membership.projectState,
	radius = 30,
	maxCoordinate = 1000,
	maxText = 64,
	maxAt = 100000,
	maxAmount = 10000,
	maxUnits = 100,
	contributionKind = function(_kind: string): string?
		return nil
	end,
	eventIdFor = function(eventId: string, accountId: string): string
		return eventId .. "/" .. accountId
	end,
})
local loot = Loot.roll({ receiptPrefix = "loot:" })
local decisions = Decision.decision({ windowSeconds = 30 })
local TABLES = {
	{
		id = "vault.warden",
		mobIds = { "warden" },
		picks = 2,
		rolls = {
			{ itemId = "warden_key", weight = 1, minCount = 1, maxCount = 1 },
			{ itemId = "iron_scrap", weight = 3, minCount = 2, maxCount = 5 },
			{ itemId = "vault_sigil", weight = 1, minCount = 1, maxCount = 1 },
		},
	},
}
local casts = Cast.rules({ windowSec = 0.5, maxRequeues = 1, minRetrySec = 0.05 })

local function point(x: number, z: number): Point
	return { x = x, y = 0, z = z }
end
local talk = Conversation.rules({ maxChoiceIndex = 2 })
local function sessions(positions: { [number]: Point })
	local config: Session.Config<number, Point, Offer> = {
		admit = talk.admit,
		reach = function(actor: number, speaker: Point): boolean
			return Conversation.within(positions[actor], speaker, 8)
		end,
		prepare = function(_actor: number, conversation: Conversation.Conversation)
			local offers: { [number]: Offer } = { { kind = "enter" } }
			return conversation, offers
		end,
	}
	return Session.new(config)
end
local greeting = {
	title = "Vault keeper",
	body = "The vault opens for a full party.",
	npcId = "keeper",
	choices = { "Request entry", "Leave" },
}
local function fighter(
	accountId: string,
	record: Instance.Record,
	equipment: { [string]: string },
	kind: string,
	melee: boolean
): Fighter
	local sheet = stats.forSubject({ level = record.level, equipment = equipment }, resolve)
	return {
		accountId = accountId,
		characterId = record.characterId,
		sheet = sheet,
		hp = sheet.maxHealth,
		xp = record.level * 1000 + 400,
		kind = kind,
		melee = melee,
		position = point(0, 0),
	}
end

return table.freeze({
	membership = membership,
	casts = casts,
	point = point,
	fighter = fighter,
	talk = talk,
	sessions = sessions,
	greeting = greeting,
	stats = stats,
	resolve = resolve,
	hits = hits,
	threatRules = threatRules,
	control = control,
	release = release,
	revive = revive,
	debt = debt,
	rewards = rewards,
	loot = loot,
	decisions = decisions,
	TABLES = TABLES,
})
