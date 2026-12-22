--!strict

local Events = require("@play/src/core/events")

local catalog: Events.ScheduleCatalog = {
	schemaVersion = 1,
	events = {
		{
			id = "harvest",
			title = "Harvest",
			realm = "realm-a",
			priority = 1,
			schedule = { startUnix = 100, endUnix = 200 },
			rewards = { xpMultiplier = 2, tokens = 3 },
			contentScale = { questIds = { "quest-a", "quest-b" } },
		},
		{
			id = "muster",
			title = "Muster",
			realm = "realm-a",
			priority = 2,
			schedule = { startUnix = 150, endUnix = 300 },
			rewards = { xpMultiplier = 2 },
			contentScale = { questIds = { "quest-b", "quest-c" } },
			flags = { banner = "muster" },
		},
	},
}

local schedule = Events.schedule.schedule({
	catalog = catalog,
	schemaVersion = 1,
	maxRewardMultiplier = 3,
	multiplierKeys = { "xpMultiplier" },
	bonusKeys = { "tokens" },
	contentKeys = { "questIds" },
	killSwitch = "events",
	enabledFlag = "enabled",
})
assert((schedule.validateCatalog(nil)))
local active = schedule.resolve(nil, { nowUnix = 160 })
assert(#active.events == 2 and active.events[1].id == "muster")
assert(active.effect.rewards.xpMultiplier == 3 and active.effect.rewards.tokens == 3)
assert(table.concat(active.effect.contentScale.questIds, ",") == "quest-b,quest-c,quest-a")

assert(active.effect.flags.banner == "muster")
local early = schedule.resolve(nil, { nowUnix = 120 })
assert(#early.events == 1 and early.effect.rewards.xpMultiplier == 2 and next(early.effect.flags) == nil)
assert(#schedule.resolve(nil, { nowUnix = 300 }).events == 0)
local stopped = schedule.resolve(nil, { nowUnix = 160, liveConfig = { flags = {}, killSwitches = { events = true } } })
assert(#stopped.events == 0 and stopped.effect.rewards.xpMultiplier == 1)
table.insert(active.effect.contentScale.questIds, "changed")
assert(#catalog.events[1].contentScale.questIds == 2)
local authored = Events.catalog.catalog({ schemaVersion = 1, contentKeys = { "questIds" } })
local valid, problems =
	authored.validateCatalog({ schemaVersion = 2, events = { catalog.events[1], catalog.events[1] } })
assert(not valid and #problems == 2 and problems[2] == "duplicate event id: harvest")
assert(select(2, authored.projectEvent({ id = "empty" })) == "event empty title is required")

local watch = Events.watch.watch({
	realms = { ["realm-a"] = true },
	workPointCount = 1,
	minProtectionPlacements = 1,
	protectionTarget = 1,
	ticketPrefix = "watch",
	ordinaryTiers = { ordinary = true },
})
local site: Events.WatchEvent = {
	workPoints = { { id = "work-a", actionText = "Work", position = { x = 0, y = 0, z = 0 } } },
	protectionPlacementIds = { "placement-a" },
	id = "watch-a",
	realmId = "realm-a",
	zoneKey = "hall",
	surfacePoiId = "site-a",
	surfaceName = "Site",
	questId = "quest-a",
	mobId = "mob-a",
	arrivalText = "Arrival",
	activeText = "Active",
	successText = "Success",
	failureText = "Failure",
	rewardId = "reward-a",
	durationSec = 20,
	recoverySec = 5,
	maxParticipants = 2,
}
local idle = watch.emptyState()
local joined = watch.join(idle, site, "actor-a", "realm-a", 1)
assert(joined.ok and joined.state.phase == "active" and idle.cycle == 0)
assert(watch.join(idle, site, "actor-b", "realm-b", 1).reason == "participant_refused")
local worked = watch.work(joined.state, site, "actor-a", "realm-a", "work-a", 2)
local guarded = watch.protect(worked.state, site, "defeat-1", { "actor-a" }, 3)
assert(guarded.state.phase == "succeeded")
local claimed = watch.claim(guarded.state, site, "actor-a", "realm-a", 4)
assert(claimed.ok and claimed.rewardId == "reward-a" and claimed.rewardTicket == "watch:watch-a:1:actor-a")
local replayed = watch.claim(claimed.state, site, "actor-a", "realm-a", 5)
assert(replayed.replayed and replayed.rewardTicket == claimed.rewardTicket)
