--!strict

local Contact = require("../../src/core/combat/contact")
local Profiles = require("./profiles")
local State = require("./state")
local Threat = require("../../src/core/threat/table")
local Value = require("../../src/kernel/value")

export type ContactEvidence = { distance: number, clear: boolean, bodyEpoch: number, alive: boolean }
type Ports = {
	clock: () -> number,
	elapsed: (() -> number)?,
	contact: ((number) -> ContactEvidence?)?,
	newId: () -> string,
	report: (string) -> (),
}
type Seats = {
	read active: { read [number]: unknown },
	current: (number) -> State.Profile?,
	change: (number, (State.World, State.Profile) -> (boolean, string?)) -> (boolean, string?),
	schedule: (number, () -> ()) -> (),
}

local threatRules = Threat.rules({ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 })
local contact = Contact.configure({
	copyPayload = function(raw: unknown): (number?, string?)
		return Value.whole(raw, 1, 30), nil
	end,
	epsilon = 1e-6,
	idLimit = 128,
})

local function new(ports: Ports, seats: Seats)
	local function spawned()
		return { health = 30, threat = Threat.empty(), defeatId = ports.newId() }
	end
	local enemy = spawned()
	local attacks: { [number]: boolean } = {}
	local attackSerial = 0
	local function hit(userId: number, damage: number): (boolean, string?)
		if seats.current(userId) == nil or enemy.health <= 0 or Value.whole(damage, 1, 30) == nil then
			return false, "hit_invalid"
		end
		local candidates: { [string]: Threat.Candidate } = {}
		for id in seats.active do
			candidates[tostring(id)] = { alive = seats.current(id) ~= nil, eligible = true, insideLeash = true }
		end
		local pruned = Threat.prune(enemy.threat, candidates)
		local nextThreat = threatRules.add(pruned, tostring(userId), damage, true)
		local health = math.max(0, enemy.health - damage)
		if health == 0 then
			local winner = assert(tonumber(nextThreat.targetActorId))
			local ok, reason = seats.change(winner, function(_candidate, profile)
				return Profiles.defeat(profile, enemy.defeatId)
			end)
			if not ok then
				return false, reason
			end
		end
		enemy.health, enemy.threat = health, nextThreat
		return true, nil
	end
	local function observe(userId: number): ContactEvidence?
		local callback = ports.contact
		if callback == nil then
			return nil
		end
		local read, evidence = pcall(callback, userId)
		if not read then
			ports.report("contact_unavailable")
			return nil
		end
		return evidence
	end
	local function attack(userId: number, publish: () -> (), refuse: (string?) -> ()): (boolean, string?)
		local profile = seats.current(userId)
		if profile == nil or profile.equipment.hand == nil or enemy.health <= 0 then
			return false, "attack_unavailable"
		end
		if attacks[userId] then
			return false, "recovering"
		end
		local observed = observe(userId)
		if observed == nil then
			return false, "contact_unavailable"
		end
		local refreshed = seats.current(userId)
		if
			refreshed == nil
			or refreshed.acquisitionId ~= profile.acquisitionId
			or refreshed.characterId ~= profile.characterId
			or refreshed.equipment.hand == nil
			or not observed.alive
			or enemy.health <= 0
		then
			return false, "attack_unavailable"
		end
		attackSerial += 1
		local sequence = attackSerial
		local elapsed = ports.elapsed or ports.clock
		local started = elapsed()
		local identity: Contact.Identity = {
			id = tostring(userId),
			characterId = refreshed.characterId,
			contentId = refreshed.acquisitionId,
			epoch = observed.bodyEpoch,
		}
		local target: Contact.Identity = { id = "enemy", contentId = enemy.defeatId }
		local admitted = contact.admit({
			source = identity,
			target = target,
			equipmentToken = refreshed.equipment.hand,
			sequence = sequence,
			startedTick = 0,
			anticipationSec = 0.25,
			contactSec = 0,
			recoverySec = 0.3,
			rangeStuds = 4,
			payload = 10,
		})
		if not admitted.ok then
			return false, admitted.reason
		end
		attacks[userId] = true
		seats.schedule(0.25, function()
			local evidence = observe(userId)
			local latest = seats.current(userId)
			local source = {
				identity = if latest ~= nil
					then {
						id = tostring(userId),
						characterId = latest.characterId,
						contentId = latest.acquisitionId,
						epoch = if evidence ~= nil then evidence.bodyEpoch else nil,
					}
					else identity,
				alive = latest ~= nil and evidence ~= nil and evidence.alive,
				blocked = false,
				equipmentToken = if latest ~= nil then latest.equipment.hand else nil,
			}
			local advanced = contact.advance(admitted.value, { tick = 1, dt = elapsed() - started, source = source })
			local resolved = contact.resolve(advanced.next, {
				source = source,
				target = { identity = { id = "enemy", contentId = enemy.defeatId }, alive = enemy.health > 0 },
				distanceStuds = if evidence ~= nil then evidence.distance else nil,
				spatial = if evidence ~= nil
					then { clear = evidence.clear, distanceStuds = evidence.distance }
					else nil,
				spatialExempt = false,
				allowed = evidence ~= nil,
			})
			if resolved.status == "contact" then
				local ok, reason = hit(userId, admitted.value.plan.payload)
				if not ok then
					refuse(reason)
					attacks[userId] = nil
					return
				end
				if enemy.health == 0 then
					seats.schedule(3, function()
						enemy = spawned()
						publish()
					end)
				end
			end
			publish()
			seats.schedule(0.3, function()
				attacks[userId] = nil
			end)
		end)
		return true, nil
	end
	return table.freeze({
		hit = hit,
		attack = attack,
		enemy = function(): (number, string)
			return enemy.health, enemy.threat.targetActorId
		end,
		forget = function(userId: number)
			enemy.threat = Threat.remove(enemy.threat, tostring(userId))
		end,
	})
end

return table.freeze({ new = new })
