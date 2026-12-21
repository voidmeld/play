--!strict

local Consumables = require("@play/src/core/progression/consumables")
local Host = require("@play/src/roblox/consumables")

local core = Consumables.create({
	maxBuffStat = 40,
	maxBuffSeconds = 3600,
	movementToleranceSquared = 0.25,
	drinksMana = function(): boolean
		return true
	end,
	consumedCue = "consumed",
	channelCue = "resting",
	finishedCue = "finished",
	interruptedCue = function(reason: string): string
		return reason
	end,
})
assert(core.register("food", { resource = "hp", verb = "eat", durationSec = 20, fractionPerSec = 0.025 }))
local actor: Consumables.Actor & { characterId: string? } = {
	id = "actor-a",
	characterId = "character-1",
	hp = 20,
	maxHp = 100,
	mana = 10,
	maxMana = 100,
	pos = { x = 0, z = 0 },
}
local snapshot: Host.Snapshot = { actor = actor, mobs = {}, now = 0 }
local receipts: { [string]: boolean } = {}
local bag = { food = 2 }
local moving = false
local serial = 0
local cancelled = 0
local function commit(
	_player: string,
	_context: string,
	_body: string,
	receipt: string,
	itemId: string
): Host.CommitResult
	if bag[itemId] == nil or bag[itemId] < 1 then
		return { ok = false, outcome = "rejected", reason = "item_missing" }
	end
	if not receipts[receipt] then
		receipts[receipt] = true
		bag[itemId] -= 1
	end
	return { ok = true, outcome = "committed" }
end
local function begin(_player: string, itemId: string, useSerial: number): boolean
	actor.sustenance = core.begin(actor.sustenance, actor, {}, itemId, useSerial, snapshot.now)
	return actor.sustenance ~= nil
end
local dependencies: Host.Dependencies<string, string, string> = {
	core = core,
	present = function(player: string): boolean
		return player == "player-1"
	end,
	contextFor = function(_player: string): string?
		return "session-1"
	end,
	characterFor = function(_player: string): string?
		return "body-1"
	end,
	snapshotFor = function(_player: string): Host.Snapshot?
		return snapshot
	end,
	characterIdFor = function(_context: string): string
		return "character-1"
	end,
	alive = function(_player: string): boolean
		return actor.hp > 0
	end,
	stationary = function(_player: string): boolean
		return not moving
	end,
	profilePresent = function(_context: string): boolean
		return true
	end,
	recorded = function(_context: string, receipt: string): boolean
		return receipts[receipt] == true
	end,
	commit = commit,
	receipt = function(): string
		serial += 1
		return "receipt-" .. serial
	end,
	begin = begin,
	cancel = function(_player: string)
		cancelled += 1
	end,
	unavailableCue = "unavailable",
	idleCue = "idle",
	movementToleranceSquared = 0.25,
}

local consumables = Host.create(dependencies)
local started, outcome = consumables.use("player-1", "food", 1)
assert(started and outcome == "rest_started" and bag.food == 1)
local replayed, stale = consumables.use("player-1", "food", 1)
assert(not replayed and stale == "stale_use" and bag.food == 1)
local status = consumables.status("player-1")
assert(status.cue == "resting" and status.hpRemaining == 20)
moving = true
consumables.enforce("player-1")
assert(cancelled == 1)

local walking, refusal = consumables.use("player-1", "food", 2)
assert(not walking and refusal == "stand_still_alive_to_rest")
local malformed, why = consumables.use("player-1", "water", 3)
assert(not malformed and why == "malformed_use")
assert(consumables.status("player-2").cue == "unavailable")
assert(Host.decodeUseRequest(core.item, "food", 4).kind == "use")
assert(Host.decodeUseRequest(core.item, "food", 0.5).kind == "refused")
consumables.forget("player-1")
