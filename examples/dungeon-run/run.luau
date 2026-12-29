--!strict

local Cast = require("../../src/core/cast/queue")
local Choice = require("../../src/core/dialogue/choice")
local Conversation = require("../../src/core/dialogue/conversation")
local Diminishing = require("../../src/core/control/diminishing")
local Hits = require("../../src/core/combat/hits")
local Instance = require("./instance")
local PartyRun = require("../../src/roblox/party-run")
local Revive = require("../../src/core/death/revive")
local Rules = require("./rules")
local Run = require("../../src/core/quest/run")
local Threat = require("../../src/core/threat/table")
local Timed = require("../../src/core/effects/timed")

type Fighter = Rules.Fighter
type Point = Rules.Point
type Mob = { hp: number, maxHp: number }
type Settlement = { xp: number, tick: number, paid: boolean }
local membership, stats, hits, threatRules = Rules.membership, Rules.stats, Rules.hits, Rules.threatRules
local control, release, revive, debt = Rules.control, Rules.release, Rules.revive, Rules.debt
local rewards, loot, decisions, casts = Rules.rewards, Rules.loot, Rules.decisions, Rules.casts
local point, talk, greeting = Rules.point, Rules.talk, Rules.greeting
local USERS: { [string]: number } = { ["player-1"] = 1, ["player-2"] = 2, ["player-3"] = 3 }
local ENEMY_LEVEL = 10

local party = assert(membership.open({ partyId = "party-1", realmId = "north", founderId = "player-1", at = 0 })).state

local function join(accountId: string, at: number)
	party = assert(membership.invite(party, {
		accountId = accountId,
		invitedBy = "player-1",
		targetRealmId = "north",
		targetGrouped = false,
		at = at,
	})).state
	party = assert(membership.accept(party, { accountId = accountId, accepterGrouped = false, at = at + 1 })).state
end

local settlements: { [string]: Settlement } = {}
local storeOnline = false
local host: Instance.Host = {
	now = 10,
	party = function(): PartyRun.PartyProjection
		local members: { PartyRun.PartyMember } = {}
		for _, member in party.members do
			members[#members + 1] = {
				userId = USERS[member.accountId],
				displayName = member.accountId,
				present = member.absentSince == nil,
			}
		end
		return { party = { partyId = party.partyId, leaderUserId = USERS[party.leaderId], members = members } }
	end,
	records = {
		{ characterId = "character-1", level = 10 },
		{ characterId = "character-2", level = 9 },
		{ characterId = "character-3", level = 8 },
	},
	published = {},
	recovered = {},
	settle = function(runId: string, phaseId: string): string?
		if phaseId ~= "warden" then
			return nil
		elseif not storeOnline then
			return "settlement_pending"
		end
		settlements[runId] = settlements[runId] or { xp = 300, tick = 77, paid = false }
		return nil
	end,
	owing = function(runId: string): boolean
		local settlement = settlements[runId]
		return settlement ~= nil and not settlement.paid
	end,
}
local ledger = Instance.ledger()
local journey = Instance.journey(ledger, host)

join("player-2", 1)
assert(#party.members == 2 and party.leaderId == "player-1")
assert(journey.readiness(1).reason == "group_too_small")
join("player-3", 3)
assert(#party.members == 3 and #party.invites == 0)
assert(journey.readiness(1).reason == nil)

local keeper = point(0, 0)
local positions: { [number]: Point } = { point(30, 0), point(2, 0), point(3, 0) }
local sessions = Rules.sessions(positions)
assert(sessions.open(2, greeting, keeper) ~= nil)
local eager = sessions.select(2, 1)
assert(eager.ok and eager.choice.offer ~= nil and eager.choice.offer.kind == "enter")
local refused = journey.start(2)
assert(not refused.ok and refused.reason == "leader_required")
assert(host.published[2].kind == "refused" and host.published[2].reason == "leader_required")
assert(#journey.openRunIds() == 0)
sessions.close(2)

assert(sessions.open(1, greeting, keeper) ~= nil)
local distant = sessions.select(1, 1)
assert(not distant.ok and distant.reason == "out_of_range" and sessions.current(1) == nil)
positions[1] = point(1, 0)
local opened = assert(sessions.open(1, greeting, keeper))
assert(talk.request("keeper", 3).kind == "refused")
local request = talk.request("keeper", 1)
assert(request.kind == "choice")
local sent: { number } = {}
local sender = Choice.once(function(_conversation: Conversation.Conversation, index: number)
	sent[#sent + 1] = index
end)
assert(sender.send(opened, request.index) and not sender.send(opened, request.index) and #sent == 1)
assert(sessions.matches(1, request.npcId))
local selection = sessions.select(1, sent[1])
assert(selection.ok and selection.choice.offer ~= nil and selection.choice.index == 1)

local started = journey.start(1)
assert(started.ok)
local runId = started.runId
sessions.close(1)
assert(string.sub(runId, 1, 6) == "vault:" and started.state.leaderId == "character-1")
assert(#journey.memberUserIds(runId) == 3 and host.published[3].feedbackId == "journey_started")
local again = journey.start(1)
assert(not again.ok and again.reason == "run_already_active")

local guard = Rules.fighter("player-1", host.records[1], { chest = "plate", hand = "mace" }, "weapon", true)
local caster = Rules.fighter("player-2", host.records[2], { hand = "staff" }, "spell", false)
local archer = Rules.fighter("player-3", host.records[3], { chest = "jerkin", hand = "bow" }, "weapon", false)
local fighters = { guard, caster, archer }
assert(guard.sheet.maxHealth == 220 and guard.sheet.mitigation == 0.5 and guard.sheet.total.might == 30)
assert(caster.sheet.maxHealth == 189 and stats.value("attack", caster.sheet.effective) == 45)
assert(archer.sheet.maxHealth == 183 and archer.sheet.gear.armor == 25 and archer.sheet.level == 8)
assert(stats.fromDefinitions({ chest = "mace" }, Rules.resolve).might == 0)

local encounters = Instance.encounters
local mobs: { [string]: Mob }, threat: { [string]: Threat.State } = {}, {}
local tracker = Run.newTracker(runId, 1, 1)
local strikes = 0

local function spawn(spawns: { Instance.Spawn })
	for _, row in spawns do
		mobs[row.instanceId] = { hp = row.maxHp, maxHp = row.maxHp }
		threat[row.instanceId] = Threat.empty()
	end
end

local function enter(attempt: number, index: number)
	local entered, spawns = encounters.enterRoom(Instance.rooms, runId, attempt, index)
	tracker = entered
	spawn(spawns)
end

local function advance(): boolean
	return encounters.advance(
		Instance.rooms,
		tracker,
		function(instanceId: string): Run.WaveReading?
			return mobs[instanceId]
		end,
		function(_runId: string)
			local points: { { x: number, z: number } } = {}
			for _, userId in journey.activeUserIds(runId) do
				points[#points + 1] = { x = fighters[userId].position.x, z = fighters[userId].position.z }
			end
			return points
		end,
		spawn,
		function(updated: Run.Tracker)
			tracker = updated
		end
	)
end

local function strike(attacker: Fighter, instanceId: string): Hits.StrikeResult
	strikes += 1
	local key = `run-3:{instanceId}:{strikes}:{attacker.characterId}`
	local level = attacker.sheet.level
	local cap = hits.skillCap(level)
	local input: Hits.Strike = {
		damage = stats.value("attack", attacker.sheet.effective),
		kind = attacker.kind,
		miss = hits.missChance(level, ENEMY_LEVEL, hits.skill(nil, level, true), cap),
		keys = { miss = key, crit = key },
	}
	local result = hits.strike(input)
	local replay = hits.strike(input)
	assert(replay.outcome == result.outcome and replay.damage == result.damage)
	local mob = mobs[instanceId]
	mob.hp = math.max(0, mob.hp - result.damage)
	if result.damage > 0 then
		threat[instanceId] = threatRules.add(threat[instanceId], attacker.accountId, result.damage, attacker.melee)
	end
	return result
end

local function fell(instanceId: string, attackers: { Fighter }, floor: number): number
	local swings = 0
	while mobs[instanceId].hp > floor do
		swings += 1
		assert(swings <= 60)
		strike(attackers[(swings - 1) % #attackers + 1], instanceId)
	end
	return swings
end

local function complete(phaseId: string): Run.RunState
	local result = journey.observeWorldOutcome(runId, phaseId, `{runId}:{tracker.attempt}:{phaseId}`)
	assert(result.ok)
	return result.state
end

local function moveTo(room: number, members: { Fighter })
	for index, member in members do
		local position = Instance.rooms[room].position
		member.position = point(position.x + index, position.z)
	end
end

enter(1, 1)
moveTo(1, fighters)
assert(tracker.waveIndex == 1 and mobs[tracker.spawned["sentry-a"]].hp == 60)
local early = journey.observeWorldOutcome(runId, "landing", "early")
assert(not early.ok and early.reason == "phase_conflict")
fell(tracker.spawned["sentry-a"], fighters, 0)
assert(not advance() and tracker.waveIndex == 1 and tracker.defeated["sentry-a"])
fell(tracker.spawned["sentry-b"], fighters, 0)
assert(not advance() and tracker.waveIndex == 2 and mobs[tracker.spawned["sentry-c"]].hp == 80)
fell(tracker.spawned["sentry-c"], fighters, 0)
assert(advance())
assert(complete("antechamber").phaseIndex == 2 and host.published[2].feedbackId == "phase_completed")

enter(1, 2)
assert(not advance())
moveTo(2, fighters)
assert(advance())
local rested = complete("landing")
assert(rested.phaseIndex == 3 and rested.checkpointId == "landing")

enter(1, 3)
moveTo(3, fighters)
local warden = tracker.spawned.warden
assert(mobs[warden].hp == 600)
host.now = 100

local opener = strike(guard, warden)
assert(opener.outcome == "hit" and opener.damage == 35)
assert(threat[warden].targetActorId == "player-1")

local queue: Cast.State<string> = { nextToken = 1 }
local windows = Cast.windows(host.now, 1.5, 0, 0)
local bolt = strike(caster, warden)
assert(bolt.damage == 45 and not Cast.ready(windows, host.now))
host.now += 0.5
local tooEarly
queue, tooEarly = casts.enqueue(queue, "bolt", 0, "on_gcd", (Cast.remaining(windows, host.now)), host.now)
assert(tooEarly == nil and queue.queued == nil)
host.now += 0.75
local queued
queue, queued = casts.enqueue(queue, "bolt", 0, "on_gcd", (Cast.remaining(windows, host.now)), host.now)
assert(queued ~= nil and queued.dueAt == 101.5 and queued.requeues == 1)
local retried
queue, retried = casts.enqueue(queue, "bolt", queued.requeues, "on_gcd", 0.25, host.now)
assert(retried == nil and queue.queued == queued)
local taken
queue, taken = Cast.take(queue, queued.token, host.now)
assert(taken == nil)
host.now = queued.dueAt
queue, taken = Cast.take(queue, queued.token, host.now)
assert(taken ~= nil and taken.payload == "bolt" and queue.queued == nil and Cast.ready(windows, host.now))
local second = strike(caster, warden)
assert(second.damage == 45)
assert(threat[warden].threat["player-2"] == 90 and threat[warden].targetActorId == "player-2")

local BURN_EVERY_SEC = 2
local burn: Timed.Application = { durationSec = 6, stackLimit = 3, tickInSec = BURN_EVERY_SEC }
local scorch = Timed.application(Timed.application(nil, burn), burn)
assert(scorch.stacks == 2 and scorch.remainingSec == 6)
local scorched = mobs[warden].hp
local burns
scorch, burns = Timed.advanceTicks(scorch, 2, BURN_EVERY_SEC, 1e-6)
assert(burns == 1 and scorch.tickInSec == 2 and scorch.remainingSec == 4)
mobs[warden].hp -= 10 * burns * (scorch.stacks or 1)
scorch = Timed.refresh(scorch, 3, "extend")
assert(scorch.remainingSec == 7 and scorch.totalSec == 9 and not Timed.expired(scorch, 1e-6))
scorch, burns = Timed.advanceTicks(scorch, 7, BURN_EVERY_SEC, 1e-6)
assert(burns == 3 and scorch.tickInSec == 1 and Timed.expired(scorch, 1e-6))
mobs[warden].hp -= 10 * burns * (scorch.stacks or 1)
assert(scorched - mobs[warden].hp == 80)
scorch, burns = Timed.advanceTicks(scorch, 5, BURN_EVERY_SEC, 1e-6)
assert(burns == 0)
host.now += 9

local blow = hits.defend({ damage = 120, keys = { avoid = warden .. ":1", block = warden .. ":1" } })
caster.hp -= stats.mitigate(blow.damage, caster.sheet.total.armor)
assert(blow.outcome == nil and caster.hp == 69)
threat[warden] = threatRules.taunt(threat[warden], guard.accountId)
assert(threat[warden].targetActorId == "player-1" and threat[warden].threat["player-1"] == 91)
local guarded = hits.defend({ damage = 120, block = 1, keys = { avoid = warden .. ":2", block = warden .. ":2" } })
guard.hp -= stats.mitigate(guarded.damage, guard.sheet.total.armor)
assert(guarded.outcome == "block" and guarded.damage == 60 and guard.hp == 190)

local resistance = Diminishing.empty()
local stun = control.apply(resistance, "stun", 8, host.now)
assert(stun.step == "full" and stun.grantedSec == 5 and next(resistance) == nil)
local stunned = Timed.application(nil, { durationSec = stun.grantedSec })
host.now += 5
assert(Timed.expired(Timed.advance(stunned, 5), 1e-6))
stun = control.apply(stun.dr, "stun", 4, host.now)
assert(stun.step == "reduced" and stun.grantedSec == 2)
host.now += 2
stun = control.apply(stun.dr, "stun", 4, host.now)
assert(stun.immune and stun.grantedSec == 0)
assert(control.apply(stun.dr, "stun", 4, host.now + 18).step == "full")

local function xpForLevel(level: number): number
	return level * 1000
end
local function allies(): { Revive.Ally }
	local rows: { Revive.Ally } = {}
	for _, member in fighters do
		rows[#rows + 1] = { partyId = party.partyId, alive = member.hp > 0, position = member.position }
	end
	return rows
end
local function slam(raw: number)
	for _, member in fighters do
		member.hp = math.max(0, member.hp - stats.mitigate(raw, member.sheet.total.armor))
	end
end

slam(80)
assert(guard.hp == 150 and caster.hp == 0 and archer.hp == 119)
local pendingAt = release.nextPendingAt(true, false, nil, host.now)
assert(pendingAt == host.now)
threat[warden] = Threat.remove(threat[warden], caster.accountId)
assert(threat[warden].targetActorId == "player-1" and threat[warden].threat["player-2"] == nil)
local owed = debt.amount(caster.sheet.level, caster.xp, xpForLevel)
caster.xp = debt.floor(caster.sheet.level, caster.xp, -owed, xpForLevel)
assert(owed == 100 and caster.xp == 9300)
local echo = caster.position
local window = revive.open(1, host.now)
assert(revive.allyNearby(party.partyId, echo, allies()))
local function claim(reviver: Fighter, target: Fighter, now: number): Revive.Refusal?
	return revive.refusal({
		reviverIsTarget = reviver == target,
		reviverAlive = reviver.hp > 0,
		reviverPartyId = party.partyId,
		targetPartyId = party.partyId,
		reviverPosition = reviver.position,
		echo = target.position,
		targetDefeated = target.hp <= 0,
		windowOpen = revive.isOpen(window, 1, now),
	})
end
assert(claim(caster, caster, host.now) == "self")
archer.position = point(echo.x + 20, echo.z)
assert(claim(archer, caster, host.now) == "out_of_reach")
assert(claim(guard, caster, host.now + 30) == "no_window")
archer.position = point(echo.x + 3, echo.z)
host.now += 4
assert(claim(archer, caster, host.now) == nil and revive.remainingSec(window.untilAt, host.now) == 26)
local raised = release.choose("revive", { anchor = keeper, corpse = echo })
assert(raised.revive and raised.debt == "restore" and raised.target.x == echo.x and raised.target.z == echo.z)
caster.hp = revive.health(caster.sheet.maxHealth)
caster.xp = debt.floor(caster.sheet.level, caster.xp, owed, xpForLevel)
pendingAt = release.nextPendingAt(false, true, pendingAt, host.now)
assert(caster.hp == 75 and caster.xp == 9400 and pendingAt == nil)
assert(claim(archer, caster, host.now) == "not_defeated")

slam(1000)
local deadAt = host.now
assert(guard.hp == 0 and caster.hp == 0 and archer.hp == 0)
assert(not revive.allyNearby(party.partyId, echo, allies()) and claim(guard, caster, host.now) == "reviver_down")
local delay = release.delaySec(5)
assert(delay == 5 and not release.canRecover(0, true, deadAt, host.now, delay))
host.now += delay
assert(release.canRecover(0, true, deadAt, host.now, delay))
local landing = point(Instance.rooms[2].position.x, Instance.rooms[2].position.z)
local released = release.choose("release", { anchor = keeper, corpse = echo, release = landing })
assert(not released.revive and released.debt == "keep" and released.target.z == landing.z)
local wiped = journey.wipe(2)
assert(wiped.ok)
local afterWipe = assert(ledger.runState(runId))
assert(afterWipe.attempt == 2 and afterWipe.phaseIndex == 3 and afterWipe.checkpointId == "landing")
assert(host.recovered[#host.recovered].feedback == "party_wiped" and #host.recovered[#host.recovered].characters == 3)
assert(host.recovered[#host.recovered].anchor == "courtyard" and host.published[1].feedbackId == "party_wiped")
for _, member in fighters do
	member.hp = member.sheet.maxHealth
end

enter(afterWipe.attempt, 3)
moveTo(3, fighters)
assert(tracker.spawned.warden ~= warden and tracker.attempt == 2)
warden = tracker.spawned.warden
assert(mobs[warden].hp == 600 and threat[warden].targetActorId == "")

assert(journey.disconnect(3).ok)
assert(#journey.activeUserIds(runId) == 2 and assert(journey.runForUser(3)).rejoinable[3])
host.now += 30
journey.expireLapsed(runId)
assert(journey.reconnect(3).ok)
assert(#journey.activeUserIds(runId) == 3 and host.recovered[#host.recovered].feedback == "member_rejoined")

strike(guard, warden)
assert(threat[warden].targetActorId == "player-1")
assert(journey.depart(1).ok)
local succeeded = assert(ledger.runState(runId))
assert(succeeded.leaderId == "character-2" and journey.runForUser(1) == nil)
assert(host.published[2].feedbackId == "leader_departed" and host.published[2].leaderUserId == 2)
assert(host.published[1].feedbackId == "member_departed")
assert(host.recovered[#host.recovered].anchor == "courtyard" and #host.recovered[#host.recovered].characters == 1)
guard.position = point(400, 0)
threat[warden] = Threat.remove(threat[warden], guard.accountId)
assert(threat[warden].targetActorId == "")
assert(#party.members == 3 and party.leaderId == "player-1" and journey.verifyParty(2))

local remaining = { caster, archer }
fell(warden, remaining, 300)
assert(threat[warden].targetActorId ~= "" and threat[warden].threat["player-1"] == nil)
assert(not advance() and tracker.addsSpawned and mobs[tracker.spawned["warden-add"]].hp == 40)
assert(not advance())
fell(warden, remaining, 0)
assert(advance() and tracker.defeated.warden)

local held = journey.observeWorldOutcome(runId, "warden", `{runId}:2:warden`)
assert(not held.ok and held.reason == "settlement_pending")
assert(assert(ledger.runState(runId)).status == "active" and host.published[2].feedbackId == "settlement_pending")
storeOnline = true
assert(complete("warden").status == "completed")
local finished = journey.runs()[1]
assert(finished.closed and finished.extension.settlements == 1 and journey.runForUser(2) == nil)
assert(host.published[3].feedbackId == "journey_completed" and host.published[1].feedbackId == "member_departed")
local replayed = journey.observeWorldOutcome(runId, "warden", `{runId}:2:warden`)
assert(not replayed.ok and replayed.reason == "run_not_active" and finished.extension.settlements == 1)
assert(journey.retireSettled() == 0 and ledger.runState(runId) ~= nil)

local granted: { [string]: number } = {}
local receipts: { [string]: string } = {}
local shared = 0

local function pay(id: string): boolean
	local settlement = settlements[id]
	if settlement == nil or settlement.paid then
		return false
	end
	local presence: { [string]: Point } = {}
	for _, member in fighters do
		presence[member.accountId] = member.position
	end
	local origin = caster.position
	local event = { eventId = "clear", at = host.now, origin = origin, amount = settlement.xp, groupBonus = 0.1 }
	for _, share in assert(rewards.shareXp(party, event, presence)) do
		granted[share.accountId] = (granted[share.accountId] or 0) + share.amount
		shared += share.amount
	end
	local leader = assert(ledger.runState(id)).leaderId
	local drops = loot.dropsFor(Rules.TABLES, "warden", leader, settlement.tick)
	for pick, drop in drops do
		local receipt = loot.receiptFor(drop, "warden", leader, settlement.tick, nil, pick)
		local roll = assert(decisions.open(receipt, drop.itemId, {
			{ userId = "player-2", needLegal = pick == 1 },
			{ userId = "player-3", needLegal = false },
		}, host.now, 0))
		local illegal, reason = decisions.declare(roll, "player-3", "need", host.now)
		assert(illegal == nil and reason == "need_not_legal")
		assert(not decisions.due(roll, host.now))
		roll = assert(decisions.declare(roll, "player-3", "greed", host.now))
		roll = assert(decisions.declare(roll, "player-2", if pick == 1 then "need" else "pass", host.now))
		assert(decisions.due(roll, host.now))
		local settled = assert(decisions.settle(roll, host.now))
		local twice, settledReason = decisions.settle(settled, host.now)
		assert(twice == nil and settledReason == "settled")
		receipts[receipt] = assert(assert(settled.result).winner)
	end
	settlement.paid = true
	return true
end

assert(pay(runId))
assert(granted["player-1"] == nil and granted["player-2"] == 165 and granted["player-3"] == 165)
local leaderId = assert(ledger.runState(runId)).leaderId
local drops = loot.dropsFor(Rules.TABLES, "warden", leaderId, 77)
assert(#drops == 2 and drops[1].itemId ~= drops[2].itemId)
local firstReceipt = loot.receiptFor(drops[1], "warden", leaderId, 77, nil, 1)
local secondReceipt = loot.receiptFor(drops[2], "warden", leaderId, 77, nil, 2)
assert(firstReceipt ~= secondReceipt and string.sub(firstReceipt, 1, 18) == "loot:vault.warden:")
assert(receipts[firstReceipt] == "player-2" and receipts[secondReceipt] == "player-3")

assert(not pay(runId) and granted["player-2"] == 165 and shared == 330)
assert(journey.retireSettled() == 1 and ledger.runState(runId) == nil and ledger.acceptance(runId) == nil)
assert(#journey.runs() == 0 and journey.retireSettled() == 0)
local retired = ledger.retire(runId, host.now)
assert(retired.ok and retired.replayed)
local late = journey.observeWorldOutcome(runId, "warden", `{runId}:2:warden`)
assert(not late.ok and late.reason == "run_not_active")
assert(not pay(runId))

print(`Dungeon run: {#drops} drops and {shared} XP settled once after {strikes} keyed strikes and one wipe`)
