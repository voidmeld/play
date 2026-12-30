--!strict

local Host = require("../../character-admission")
local LeaseStores = require("../../../core/identity/character-lease-store")
local Routing = require("../../../core/identity/routing")
local Spec = require("../../../../tools/fixtures/spec")
local Value = require("../../../kernel/value")

export type Profile = { account: number, subject: string, generation: number, identity: string }
local fixtureUniverse = 101
local fixtureSource = 202
local fixtureDestination = 303
local function routed(characterId: string, fence: number): Host.Route
	return { userId = 41, characterId = characterId, destinationId = "hub:entry", routeId = "route", fence = fence }
end

local function rig()
	local trace: { string } = {}
	local pending: { () -> () } = {}
	local subject: Host.Subject = { UserId = 41, Name = "Subject", Character = false }
	local profile: Profile = { account = 41, subject = "subject", generation = 7, identity = "private" }
	local control = {
		now = 0,
		bodyFailure = false,
		removalFailure = false,
		renewFailure = false,
		releases = 0,
		renewals = 0,
		failures = 0,
		version = 0,
		connectionFailure = false,
	}
	local function mark(name: string): boolean
		table.insert(trace, name)
		return true
	end
	local function marks(name: string): (...unknown) -> boolean
		return function(...: unknown): boolean
			return mark(name)
		end
	end
	local function accepts(name: string): (...unknown) -> (boolean, string?)
		return function(...: unknown): (boolean, string?)
			return mark(name), nil
		end
	end
	local function configure(renewSeconds: number, retrySeconds: number, leaseSeconds: number): Host.Config<Profile>
		return {
			profileFacts = function(model: Profile): Host.ProfileFacts
				return { userId = model.account, characterId = model.subject, version = model.generation }
			end,
			projectProfile = function()
				mark("project")
			end,
			sameIdentity = function(a: unknown, b: unknown): boolean
				local left = Value.raw(a)
				local right = Value.raw(b)
				return left ~= nil and right ~= nil and left.identity == right.identity
			end,
			leaseFailure = function()
				control.failures += 1
			end,
			idLimit = 32,
			timingRecordLimit = 500,
			timingOperationLimit = 8,
			timingReasonLimit = 32,
			reclaimReason = "held",
			actorRetryReasons = { busy = true },
			cleanupSeconds = 2,
			retrySeconds = retrySeconds,
			renewSeconds = renewSeconds,
			leaseSeconds = leaseSeconds,
		}
	end
	local policy: Routing.Policy = table.freeze({
		binding = table.freeze({
			channel = "alpha",
			universeId = fixtureUniverse,
			sourcePlaceId = fixtureSource,
			places = {},
		}),
		budget = { targetSeconds = 5, maxAttemptsPerSession = 2 },
		handoff = { freshnessSeconds = 10 },
		refusals = {},
		destinations = {},
		placeByDestinationId = {},
	})
	local route: Routing.Route = {
		requestId = "request",
		destinationId = "hub:entry",
		zoneId = "sector",
		realm = "Side A",
		characterId = "subject",
		realmId = "side_a",
		universeId = fixtureUniverse,
		sourcePlaceId = fixtureSource,
		destinationPlaceId = fixtureDestination,
		sessionId = "session",
		acquisitionId = "attempt1",
		issuedAtUnix = 0,
		deadlineAtUnix = 5,
		carrierExpiresAtUnix = 10,
		attempt = 1,
	}
	local deps: Host.Dependencies<Host.Subject, Profile> = {
		zoneKey = "sector",
		placeId = fixtureDestination,
		sessionId = "session",
		routing = {
			projectPolicy = Spec.always(policy),
			accept = Spec.always({ outcome = "accepted", route = route }),
		},
		routingContent = {},
		catalog = {},
		clear = marks("clear"),
		preflight = marks("preflight"),
		refuse = marks("refuse"),
		clock = function(): number
			return control.now
		end,
		acquisitionId = function(_id: number, serial: number): string
			return "attempt" .. serial
		end,
		scheduleLeaseRenewal = function(_seconds: number, callback: () -> ())
			table.insert(pending, callback)
		end,
		character = {
			admit = function(raw: unknown): Host.CharacterOutcome<Profile>
				local fields = assert(Value.raw(raw))
				assert(type(fields.sessionId) == "string" and type(fields.acquisitionId) == "string")
				mark("lease")
				return {
					ok = true,
					profile = profile,
					lease = { revision = 1 },
					context = Spec.context(subject.UserId, "subject", fields.acquisitionId, 1, fields.sessionId),
				}
			end,
			release = function(_id, _character, _session, _acquisition, _revision)
				control.releases += 1
				return { ok = mark("release") }
			end,
			renew = function(character, session, acquisition, revision): LeaseStores.Outcome
				control.renewals += 1
				if control.renewFailure then
					return { ok = false, value = nil, reason = "offline" }
				end
				return {
					ok = true,
					value = {
						schemaVersion = 7,
						revision = revision + 1,
						characterId = character,
						zoneId = "sector",
						sessionId = session,
						acquisitionId = acquisition,
						expiresAt = control.now + 20,
						retirement = false,
						arrival = false,
					},
				}
			end,
		},
		fence = function(_raw)
			return { ok = mark("fence") }
		end,
		profile = {
			load = function(_context): Profile?
				mark("load")
				return profile
			end,
			unload = marks("unload"),
			level = Spec.always(7),
		},
		session = {
			bind = accepts("bind"),
			release = marks("unbind"),
		},
		actor = {
			admitPlayer = accepts("actor"),
			removePlayer = function(_subject)
				mark("removeActor")
				return not control.removalFailure
			end,
		},
		body = {
			admitPlayer = function(_subject, _destination)
				mark("body")
				return not control.bodyFailure, "body_failed"
			end,
			removePlayer = marks("removeBody"),
		},
		movement = {
			admitPlayer = accepts("movement"),
			removePlayer = marks("removeMovement"),
		},
		players = {
			present = Spec.always(true),
			getJoinData = Spec.always({}),
			getPlayers = Spec.always({ subject }),
			connectRemoving = function(_callback)
				return function()
					mark("disconnectRemoving")
				end
			end,
			connectAdded = function(_callback)
				if control.connectionFailure then
					error("connection refused")
				end
				return function()
					mark("disconnectAdded")
				end
			end,
		},
		route = { arrive = Spec.always(routed("subject", 1)) },
		roster = {
			owns = function(_id, _character)
				return true, {}
			end,
			markDeparted = function(_id, _character, _destination, _account)
				return true, {}
			end,
			markLevel = Spec.always(true),
			markPlayed = Spec.always(true),
		},
		receipt = function(_subject, receipt)
			control.version = receipt.profileVersion
			return mark("receipt"), nil
		end,
	}
	local function startWith(renewSeconds: number, retrySeconds: number, leaseSeconds: number)
		return Host.start(configure(renewSeconds, retrySeconds, leaseSeconds), deps)
	end
	return {
		start = function()
			return startWith(5, 1, 20)
		end,
		startWith = startWith,
		subject = subject,
		control = control,
		trace = trace,
		pending = pending,
		deps = deps,
	}
end

export type Rig = typeof(rig())

local function started(r: Rig): Host.Runtime<Host.Subject>
	local runtime = r.start()
	assert(runtime.phase == "character_admission_started")
	return runtime
end

local function refusals(r: Rig): { string }
	local reasons: { string } = {}
	r.deps.refuse = function(_subject, reason: string): boolean
		table.insert(reasons, reason)
		return true
	end
	return reasons
end

local function count(trace: { string }, name: string): number
	local total = 0
	for _, step in trace do
		if step == name then
			total += 1
		end
	end
	return total
end

return table.freeze({ routed = routed, rig = rig, started = started, refusals = refusals, count = count })
