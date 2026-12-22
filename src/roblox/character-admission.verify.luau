--!strict
local Bdd = require("@verify/src/bdd")
local Host = require("./character-admission")
local LeaseStores = require("../core/identity/character-lease-store")
local Roblox = require("@verify/src/roblox")
local Routing = require("../core/identity/routing")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = { account: number, subject: string, generation: number, identity: string }
local fixtureUniverse = 101
local fixtureSource = 202
local fixtureDestination = 303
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
	local function configure(renewSeconds: number, retrySeconds: number, leaseSeconds: number): Host.Config<Profile>
		return {
			profileFacts = function(model: Profile): Host.ProfileFacts
				return { userId = model.account, characterId = model.subject, version = model.generation }
			end,
			projectProfile = function(_subject: Host.Subject, _model: Profile, _name: string?)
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
			projectPolicy = function(_raw: unknown): Routing.Policy?
				return policy
			end,
			accept = function(_policy: unknown, _arrival: unknown): Routing.Decision
				return { outcome = "accepted", route = route }
			end,
		},
		routingContent = {},
		catalog = {},
		clear = function(_subject)
			return mark("clear")
		end,
		preflight = function(_subject)
			return mark("preflight")
		end,
		refuse = function(_subject, _reason)
			return mark("refuse")
		end,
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
					context = table.freeze({
						userId = subject.UserId,
						characterId = "subject",
						key = "record:subject",
						sessionId = fields.sessionId,
						acquisitionId = fields.acquisitionId,
						leaseRevision = 1,
					}),
				}
			end,
			release = function(_id, _character, _session, _acquisition, _revision)
				control.releases += 1
				return { ok = mark("release") }
			end,
			renew = function(
				character: string,
				session: string,
				acquisition: string,
				revision: number
			): LeaseStores.Outcome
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
			unload = function(_context): boolean
				return mark("unload")
			end,
			level = function(_context): number?
				return 7
			end,
		},
		session = {
			bind = function(_subject, _context)
				return mark("bind"), nil
			end,
			release = function(_subject, _context)
				return mark("unbind")
			end,
		},
		actor = {
			admitPlayer = function(_subject, _model)
				return mark("actor"), nil
			end,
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
			removePlayer = function(_subject)
				return mark("removeBody")
			end,
		},
		movement = {
			admitPlayer = function(_subject)
				return mark("movement"), nil
			end,
			removePlayer = function(_subject)
				return mark("removeMovement")
			end,
		},
		players = {
			present = function(_subject)
				return true
			end,
			getJoinData = function(_subject): unknown
				return {}
			end,
			getPlayers = function()
				return { subject }
			end,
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
		route = {
			arrive = function(_carrier, _expectation): Host.Route?
				return {
					userId = 41,
					characterId = "subject",
					destinationId = "hub:entry",
					routeId = "route",
					fence = 1,
				}
			end,
		},
		roster = {
			owns = function(_id, _character)
				return true, {}
			end,
			markDeparted = function(_id, _character, _destination, _account)
				return true, {}
			end,
			markLevel = function(_id, _character, _level)
				return true
			end,
			markPlayed = function(_id, _character, _time)
				return true
			end,
		},
		receipt = function(_subject, receipt)
			control.version = receipt.profileVersion
			return mark("receipt"), nil
		end,
	}
	local function start(): Host.Runtime<Host.Subject> | Host.Refused
		return Host.start(configure(5, 1, 20), deps)
	end
	local function startWith(renewSeconds: number, retrySeconds: number, leaseSeconds: number)
		return Host.start(configure(renewSeconds, retrySeconds, leaseSeconds), deps)
	end
	return {
		start = start,
		startWith = startWith,
		subject = subject,
		control = control,
		trace = trace,
		pending = pending,
		deps = deps,
	}
end

local function refusals(r: typeof(rig())): { string }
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

local function routed(characterId: string, fence: number): Host.Route
	return { userId = 41, characterId = characterId, destinationId = "hub:entry", routeId = "route", fence = fence }
end

local STAGES = {
	"callback_entered",
	"preflight_passed",
	"join_data_returned",
	"route_accepted",
	"roster_departed",
	"character_admitted",
	"fenced",
	"profile_loaded",
	"session_bound",
	"actor_admitted",
	"body_admitted",
	"movement_admitted",
	"receipt_written",
}

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("staged character admission", function()
		it("retries retained disposal custody without reopening admission or repeating successful cleanup", function()
			local r = rig()
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			r.control.removalFailure = true
			expect(runtime.dispose()):toBe(false)
			expect(runtime.isAdmitted(r.subject)):toBe(false)
			expect(r.control.releases):toBe(0)
			r.control.removalFailure = false
			expect(runtime.dispose()):toBe(true)
			expect(r.control.releases):toBe(1)
			local calls = #r.trace
			expect(runtime.dispose()):toBe(true)
			expect(#r.trace):toBe(calls)
		end)
		it("retries failed native unsubscribe handles without repeating successful ones", function()
			local r = rig()
			local removing, added = 0, 0
			r.deps.players.connectRemoving = function(_callback)
				return function()
					removing += 1
					if removing == 1 then
						error("unsubscribe_unavailable", 0)
					end
				end
			end
			r.deps.players.connectAdded = function(_callback)
				return function()
					added += 1
				end
			end
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.dispose()):toBe(false)
			expect(r.control.releases):toBe(1)
			expect(runtime.dispose()):toBe(true)
			expect(runtime.dispose()):toBe(true)
			expect(removing):toBe(2)
			expect(added):toBe(1)
			expect(r.control.releases):toBe(1)
		end)
		it("does not overlap disposal while native cleanup is suspended", function()
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local r = rig()
			local held: thread? = nil
			local removed = 0
			local remove = r.deps.actor.removePlayer
			r.deps.actor.removePlayer = function(subject)
				removed += 1
				environment.scheduler.block(function(pending)
					held = pending
				end)
				return remove(subject)
			end
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			local completed: boolean? = nil
			environment.scheduler.spawn(function()
				completed = runtime.dispose()
			end)
			expect(held == nil):toBe(false)
			expect(runtime.dispose()):toBe(false)
			expect(removed):toBe(1)
			environment.scheduler.resume(assert(held))
			environment.step(0)
			expect(completed):toBe(true)
			expect(runtime.dispose()):toBe(true)
			expect(removed):toBe(1)
			expect(r.control.releases):toBe(1)
			expect(environment.scheduler.failures):toEqual({})
		end)
		it("admits an opaque profile in order and unwinds its owners in reverse", function()
			local r = rig()
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.isAdmitted(r.subject)):toBe(true)
			expect(r.control.version):toBe(7)
			local joined = table.concat(r.trace, ",")
			expect(string.find(joined, "load,bind,project,actor,body,movement,receipt", 1, true) ~= nil):toBe(true)
			expect(runtime.cleanup(r.subject)):toBe(true)
			local trace = table.concat(r.trace, ",")
			expect(string.find(trace, "removeMovement,removeBody,removeActor,unbind,unload,release", 1, true) ~= nil):toBe(
				true
			)
			expect(runtime.isAdmitted(r.subject)):toBe(false)
		end)
		it("unwinds completed owners after a later admission stage refuses", function()
			local r = rig()
			r.control.bodyFailure = true
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.isAdmitted(r.subject)):toBe(false)
			expect(r.control.releases):toBe(1)
			expect(string.find(table.concat(r.trace, ","), "removeActor,unbind,unload,release", 1, true) ~= nil):toBe(
				true
			)
		end)
		it("retains session and lease authority until actor removal succeeds", function()
			local r = rig()
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			r.control.removalFailure = true
			expect(runtime.cleanup(r.subject)):toBe(false)
			expect(r.control.releases):toBe(0)
			expect((string.find(table.concat(r.trace, ","), "unbind", 1, true))):toBe(nil)
			r.control.removalFailure = false
			expect(runtime.cleanup(r.subject)):toBe(true)
			expect(r.control.releases):toBe(1)
		end)
		it("prevents an old renewal callback from advancing a replacement admission", function()
			local r = rig()
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			local old = assert(r.pending[1])
			local snapshot = runtime.prepareReturn(r.subject)
			assert(snapshot ~= nil)
			expect(runtime.recover(r.subject, snapshot)):toBe(true)
			old()
			expect(r.control.renewals):toBe(0)
			assert(r.pending[2])()
			expect(r.control.renewals):toBe(1)
			expect(assert(runtime.previewDeparture(r.subject)).fence):toBe(2)
			expect(runtime.dispose()):toBe(true)
			assert(r.pending[3])()
			expect(r.control.renewals):toBe(1)
		end)
		it("fences and unwinds an expired lease after renewal failure", function()
			local r = rig()
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			r.control.renewFailure = true
			r.control.now = 20
			assert(r.pending[1])()
			expect(r.control.failures):toBe(1)
			expect(runtime.isAdmitted(r.subject)):toBe(false)
			expect(r.control.releases):toBe(1)
		end)
		it("releases installed listeners when later connection setup fails", function()
			local r = rig()
			r.control.connectionFailure = true
			expect(r.start().phase):toBe("character_admission_refused")
			expect(table.concat(r.trace, ",")):toBe("disconnectRemoving")
			expect(r.control.releases):toBe(0)
		end)
	end)
	describe("character admission setup", function()
		it("refuses an unusable zone key before touching any host operation", function()
			for _, zoneKey in { "", "Sector", "sector zone" } do
				local r = rig()
				r.deps.zoneKey = zoneKey
				expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "zone_key_invalid" })
				expect(r.trace):toEqual({})
			end
		end)
		it("starts at place zero only with an explicit local scenario capability", function()
			local capabilities: { boolean? } = { false, nil }
			for index = 1, 2 do
				local r = rig()
				r.deps.placeId = 0
				r.deps.localScenarioCapability = capabilities[index]
				expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "place_identity_invalid" })
			end
			for _, placeId in { -1, 0.5 } do
				local r = rig()
				r.deps.placeId = placeId
				r.deps.localScenarioCapability = true
				expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "place_identity_invalid" })
			end
			local r = rig()
			r.deps.placeId = 0
			r.deps.localScenarioCapability = true
			r.deps.players.getPlayers = function(): { Host.Subject }
				return {}
			end
			expect(r.start().phase):toBe("character_admission_started")
		end)
		it("attempts every connection disposer when player enumeration fails", function()
			local r = rig()
			local disposed: { string } = {}
			r.deps.players.connectRemoving = function(_callback): () -> ()
				return function(): ()
					table.insert(disposed, "removing")
					error("removing cleanup failed")
				end
			end
			r.deps.players.connectAdded = function(_callback)
				return function()
					table.insert(disposed, "added")
				end
			end
			r.deps.players.getPlayers = function(): { Host.Subject }
				error("enumeration failed")
			end
			expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "connection_cleanup_failed" })
			expect(disposed):toEqual({ "removing", "added" })
		end)
		it("clears admitted subjects and reports failure while a connection disposer raises", function()
			local r = rig()
			local trace: { string } = {}
			r.deps.players.connectRemoving = function(_callback): () -> ()
				return function(): ()
					table.insert(trace, "removing")
					error("removing cleanup failed")
				end
			end
			r.deps.players.connectAdded = function(_callback)
				return function()
					table.insert(trace, "added")
				end
			end
			r.deps.clear = function(_subject): boolean
				table.insert(trace, "subject")
				return true
			end
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.dispose()):toBe(false)
			expect(trace):toEqual({ "subject", "removing", "added", "subject" })
			expect(runtime.dispose()):toBe(false)
		end)
		it("keeps admission when every timing hook raises", function()
			for _, failing in { "clock", "publish" } do
				local r = rig()
				r.deps.timing = {
					clock = function(): number
						if failing == "clock" then
							error("timing clock failed")
						end
						return 0
					end,
					observe = function(_sink): () -> ()
						error("timing observe failed")
					end,
					publish = function(_subject, _record): ()
						error("timing publish failed")
					end,
				}
				local runtime = r.start()
				assert(runtime.phase == "character_admission_started")
				expect(runtime.isAdmitted(r.subject)):toBe(true)
				expect(r.trace[#r.trace]):toBe("receipt")
			end
		end)
	end)

	describe("character admission stages", function()
		it("reports every stage in order without changing admission", function()
			local r = rig()
			local stages: { string } = {}
			r.deps.stage = function(_subject, stage: string)
				table.insert(stages, stage)
			end
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			expect(stages):toEqual(STAGES)
			expect(runtime.isAdmitted(r.subject)):toBe(true)
		end)
		it("keeps admission and refusal when stage observation raises", function()
			local admitted = rig()
			admitted.deps.stage = function(_subject, _stage): ()
				error("observer failed")
			end
			local runtime = admitted.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.isAdmitted(admitted.subject)):toBe(true)
			local refused = rig()
			local stages: { string } = {}
			refused.deps.preflight = function(_subject): boolean
				return false
			end
			refused.deps.stage = function(_subject, stage: string)
				table.insert(stages, stage)
			end
			expect(refused.start().phase):toBe("character_admission_started")
			expect(stages):toEqual({ "callback_entered", "refused" })
		end)
		it("refuses a subject the identity mapping cannot place and admits a transparent one", function()
			local transparent = rig()
			transparent.deps.identity = function(subject: Host.Subject): unknown
				return subject.UserId
			end
			local runtime = transparent.start()
			assert(runtime.phase == "character_admission_started")
			expect(runtime.isAdmitted(transparent.subject)):toBe(true)
			for _, mapped in { 0, -1, -1.5, 9007199254740992 } do
				local r = rig()
				local reasons = refusals(r)
				r.deps.identity = function(_subject): unknown
					return mapped
				end
				expect(r.start().phase):toBe("character_admission_started")
				expect(reasons):toEqual({ "identity_invalid" })
				expect(count(r.trace, "lease")):toBe(0)
			end
			local raising = rig()
			local reasons = refusals(raising)
			raising.deps.identity = function(_subject): unknown
				error("identity failed")
			end
			expect(raising.start().phase):toBe("character_admission_started")
			expect(reasons):toEqual({ "identity_invalid" })
		end)
		it("refuses a missing route or a fence no lease could have written before any lease", function()
			local missing = rig()
			local reasons = refusals(missing)
			missing.deps.route.arrive = function(_carrier, _expectation): Host.Route?
				return nil
			end
			expect(missing.start().phase):toBe("character_admission_started")
			expect(reasons):toEqual({ "route_shape_invalid" })
			expect(count(missing.trace, "lease")):toBe(0)
			for _, fence in { 0, -1, 1.5 } do
				local r = rig()
				local refused = refusals(r)
				r.deps.route.arrive = function(_carrier, _expectation): Host.Route?
					return routed("subject", fence)
				end
				expect(r.start().phase):toBe("character_admission_started")
				expect(refused):toEqual({ "route_shape_invalid" })
				expect(count(r.trace, "lease")):toBe(0)
			end
		end)
		it("refuses a routed character the subject no longer owns before any lease", function()
			local unowned = rig()
			local reasons = refusals(unowned)
			unowned.deps.roster.owns = function(_id, _character): (boolean, unknown)
				return false, nil
			end
			expect(unowned.start().phase):toBe("character_admission_started")
			local raising = rig()
			local raised = refusals(raising)
			raising.deps.roster.owns = function(_id, _character): (boolean, unknown)
				error("roster unavailable")
			end
			expect(raising.start().phase):toBe("character_admission_started")
			local foreign = rig()
			local foreignReasons = refusals(foreign)
			foreign.deps.route.arrive = function(_carrier, _expectation): Host.Route?
				return routed("other", 1)
			end
			foreign.deps.roster.owns = function(_id, character: string): (boolean, unknown)
				return character == "subject", {}
			end
			expect(foreign.start().phase):toBe("character_admission_started")
			for _, case in { { unowned, reasons }, { raising, raised }, { foreign, foreignReasons } } do
				expect(case[2]):toEqual({ "roster_ownership_refused" })
			end
			for _, r in { unowned, raising, foreign } do
				expect(count(r.trace, "lease")):toBe(0)
			end
		end)
		it("releases the lease it took when the departure fence refuses or raises", function()
			for _, raises in { false, true } do
				local r = rig()
				local reasons = refusals(r)
				r.deps.fence = function(_raw): { read ok: boolean }
					if raises then
						error("lease store unavailable")
					end
					return { ok = false }
				end
				local runtime = r.start()
				assert(runtime.phase == "character_admission_started")
				expect(reasons):toEqual({ "fence_refused" })
				expect(r.control.releases):toBe(1)
				expect(count(r.trace, "load")):toBe(0)
				expect(runtime.isAdmitted(r.subject)):toBe(false)
			end
		end)
		it("names the failing owner and its host reason when an owner refuses or raises", function()
			for _, seam in { "actor", "body", "movement" } do
				for _, raises in { false, true } do
					local r = rig()
					local reasons = refusals(r)
					local function fail(): (boolean, string?)
						if raises then
							error(seam .. " unavailable", 0)
						end
						return false, "host:detail"
					end
					if seam == "actor" then
						r.deps.actor.admitPlayer = function(_subject, _model)
							return fail()
						end
					elseif seam == "body" then
						r.deps.body.admitPlayer = function(_subject, _destination)
							return fail()
						end
					else
						r.deps.movement.admitPlayer = function(_subject)
							return fail()
						end
					end
					expect(r.start().phase):toBe("character_admission_started")
					local detail = if raises then seam .. " unavailable" else "host:detail"
					expect(reasons):toEqual({ seam .. "_admit_failed:" .. detail })
					expect(r.control.releases):toBe(1)
				end
			end
		end)
		it("keeps every admitted owner when the receipt refuses or raises", function()
			for _, raises in { false, true } do
				local r = rig()
				local reasons = refusals(r)
				r.deps.receipt = function(_subject, _receipt): (boolean, string?)
					if raises then
						error("receipt unavailable", 0)
					end
					return false, "attribute_write_refused"
				end
				local runtime = r.start()
				assert(runtime.phase == "character_admission_started")
				expect(runtime.isAdmitted(r.subject)):toBe(true)
				expect(reasons):toEqual({})
				expect(r.control.releases):toBe(0)
				expect(r.trace[#r.trace]):toBe("movement")
			end
		end)
		it("restores a prepared return on the same session without routing again", function()
			local r = rig()
			local routes = 0
			r.deps.route.arrive = function(_carrier, _expectation): Host.Route?
				routes += 1
				return routed("subject", 3)
			end
			local fences: { unknown } = {}
			r.deps.fence = function(raw): { read ok: boolean }
				table.insert(fences, assert(Value.raw(raw)).fence)
				return { ok = true }
			end
			local runtime = r.start()
			assert(runtime.phase == "character_admission_started")
			local prepared = runtime.prepareReturn(r.subject)
			local snapshot = assert(prepared)
			expect(snapshot.userId):toBe(41)
			expect(snapshot.characterId):toBe("subject")
			expect(snapshot.fence):toBe(1)
			expect(runtime.recover(r.subject, snapshot)):toBe(true)
			expect(routes):toBe(1)
			expect(fences):toEqual({ 3, 1 })
			expect(count(r.trace, "lease")):toBe(2)
			expect(count(r.trace, "release")):toBe(1)
			expect(count(r.trace, "unbind")):toBe(1)
			expect(runtime.isAdmitted(r.subject)):toBe(true)
		end)
		it("admits a subject once when its join signal fires while the first admission yields", function()
			local r = rig()
			local added: ((Host.Subject) -> ())? = nil
			r.deps.players.connectAdded = function(callback)
				added = callback
				return function() end
			end
			local admits = 0
			local resume: (() -> ())? = nil
			local admit = r.deps.character.admit
			r.deps.character.admit = function(raw: unknown): Host.CharacterOutcome<Profile>
				admits += 1
				if admits == 1 then
					local thread = coroutine.running()
					resume = function()
						assert(coroutine.resume(thread))
					end
					coroutine.yield()
				end
				return admit(raw)
			end
			local started: (Host.Runtime<Host.Subject> | Host.Refused)? = nil
			local runner = coroutine.create(function()
				started = r.start()
			end)
			assert(coroutine.resume(runner))
			local join = assert(added)
			join(r.subject)
			expect(admits):toBe(1)
			assert(resume)()
			local runtime = assert(started)
			assert(runtime.phase == "character_admission_started")
			expect(admits):toBe(1)
			join(r.subject)
			expect(admits):toBe(1)
			expect(runtime.isAdmitted(r.subject)):toBe(true)
		end)
		it("refuses a renewal cadence that leaves no room for one retry inside the lease", function()
			local cadence = "invalid admission renewal cadence"
			for _, seconds in { { 18, 2, 20 }, { 19, 2, 20 }, { 20, 1, 20 }, { 1, 2, 20 } } do
				expect(function()
					rig().startWith(seconds[1], seconds[2], seconds[3])
				end):toThrow(cadence)
			end
			expect(rig().startWith(17, 2, 20).phase):toBe("character_admission_started")
		end)
	end)
end
