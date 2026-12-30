--!strict
local Bdd = require("@verify/src/bdd")
local Host = require("./character-admission")
local Roblox = require("@verify/src/roblox")
local Scene = require("./internal/specs/admission-scene")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = Scene.Profile
local routed, rig, started, refusals, count = Scene.routed, Scene.rig, Scene.started, Scene.refusals, Scene.count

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

local function ran(r: Scene.Rig, steps: string): boolean
	return string.find(table.concat(r.trace, ","), steps, 1, true) ~= nil
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("staged character admission", function()
		it("retries retained disposal custody without reopening admission or repeating successful cleanup", function()
			local r = rig()
			local runtime = started(r)
			r.control.removalFailure = true
			expect(runtime.dispose()):toBe(false)
			Spec.is(runtime.isAdmitted(r.subject), false, r.control.releases, 0)
			r.control.removalFailure = false
			Spec.is(runtime.dispose(), true, r.control.releases, 1)
			local calls = #r.trace
			Spec.is(runtime.dispose(), true, #r.trace, calls)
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
			local runtime = started(r)
			Spec.is(runtime.dispose(), false, r.control.releases, 1, runtime.dispose(), true)
			expect(runtime.dispose()):toBe(true)
			Spec.is(removing, 2, added, 1, r.control.releases, 1)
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
			local runtime = started(r)
			local completed: boolean? = nil
			environment.scheduler.spawn(function()
				completed = runtime.dispose()
			end)
			Spec.is(held == nil, false, runtime.dispose(), false, removed, 1)
			environment.scheduler.resume(assert(held))
			environment.step(0)
			Spec.is(completed, true, runtime.dispose(), true)
			Spec.is(removed, 1, r.control.releases, 1)
			expect(environment.scheduler.failures):toEqual({})
		end)
		it("admits an opaque profile in order and unwinds its owners in reverse", function()
			local r = rig()
			local runtime = started(r)
			Spec.is(runtime.isAdmitted(r.subject), true, r.control.version, 7)
			expect(ran(r, "load,bind,project,actor,body,movement,receipt")):toBe(true)
			expect(runtime.cleanup(r.subject)):toBe(true)
			expect(ran(r, "removeMovement,removeBody,removeActor,unbind,unload,release")):toBe(true)
			expect(runtime.isAdmitted(r.subject)):toBe(false)
		end)
		it("unwinds completed owners after a later admission stage refuses", function()
			local r = rig()
			r.control.bodyFailure = true
			local runtime = started(r)
			Spec.is(runtime.isAdmitted(r.subject), false, r.control.releases, 1)
			expect(ran(r, "removeActor,unbind,unload,release")):toBe(true)
		end)
		it("retains session and lease authority until actor removal succeeds", function()
			local r = rig()
			local runtime = started(r)
			r.control.removalFailure = true
			Spec.is(runtime.cleanup(r.subject), false, r.control.releases, 0)
			expect(ran(r, "unbind")):toBe(false)
			r.control.removalFailure = false
			Spec.is(runtime.cleanup(r.subject), true, r.control.releases, 1)
		end)
		it("prevents an old renewal callback from advancing a replacement admission", function()
			local r = rig()
			local runtime = started(r)
			local old = assert(r.pending[1])
			local snapshot = runtime.prepareReturn(r.subject)
			assert(snapshot ~= nil)
			expect(runtime.recover(r.subject, snapshot)):toBe(true)
			old()
			expect(r.control.renewals):toBe(0)
			assert(r.pending[2])()
			Spec.is(r.control.renewals, 1, assert(runtime.previewDeparture(r.subject)).fence, 2)
			expect(runtime.dispose()):toBe(true)
			assert(r.pending[3])()
			expect(r.control.renewals):toBe(1)
		end)
		it("fences and unwinds an expired lease after renewal failure", function()
			local r = rig()
			local runtime = started(r)
			r.control.renewFailure = true
			r.control.now = 20
			assert(r.pending[1])()
			Spec.is(r.control.failures, 1, runtime.isAdmitted(r.subject), false, r.control.releases, 1)
		end)
		it("releases installed listeners when later connection setup fails", function()
			local r = rig()
			r.control.connectionFailure = true
			expect(r.start().phase):toBe("character_admission_refused")
			Spec.is(table.concat(r.trace, ","), "disconnectRemoving", r.control.releases, 0)
		end)
	end)
	describe("character admission setup", function()
		local function failRemovingCleanup(r: Scene.Rig, disposed: { string })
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
		end
		it("refuses an unusable zone key before touching any host operation", function()
			for _, zoneKey in { "", "Sector", "sector zone" } do
				local r = rig()
				r.deps.zoneKey = zoneKey
				expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "zone_key_invalid" })
				expect(r.trace):toEqual({})
			end
		end)
		it("starts at place zero only with an explicit local scenario capability", function()
			local cases: { { placeId: number, capability: boolean? } } = {
				{ placeId = 0, capability = false },
				{ placeId = 0, capability = nil },
				{ placeId = -1, capability = true },
				{ placeId = 0.5, capability = true },
			}
			for _, case in cases do
				local r = rig()
				r.deps.placeId = case.placeId
				r.deps.localScenarioCapability = case.capability
				expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "place_identity_invalid" })
			end
			local r = rig()
			r.deps.placeId = 0
			r.deps.localScenarioCapability = true
			r.deps.players.getPlayers = Spec.always({})
			expect(r.start().phase):toBe("character_admission_started")
		end)
		it("attempts every connection disposer when player enumeration fails", function()
			local r = rig()
			local disposed: { string } = {}
			failRemovingCleanup(r, disposed)
			r.deps.players.getPlayers = function(): { Host.Subject }
				error("enumeration failed")
			end
			expect(r.start()):toEqual({ phase = "character_admission_refused", reason = "connection_cleanup_failed" })
			expect(disposed):toEqual({ "removing", "added" })
		end)
		it("clears admitted subjects and reports failure while a connection disposer raises", function()
			local r = rig()
			local trace: { string } = {}
			failRemovingCleanup(r, trace)
			r.deps.clear = function(_subject): boolean
				table.insert(trace, "subject")
				return true
			end
			local runtime = started(r)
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
				local runtime = started(r)
				Spec.is(runtime.isAdmitted(r.subject), true, r.trace[#r.trace], "receipt")
			end
		end)
	end)

	describe("character admission stages", function()
		local function observed(r: Scene.Rig): { string }
			local stages: { string } = {}
			r.deps.stage = function(_subject, stage: string)
				table.insert(stages, stage)
			end
			return stages
		end
		local function refusedBeforeLease(reason: string, configure: (Scene.Rig) -> ())
			local r = rig()
			local reasons = refusals(r)
			configure(r)
			expect(r.start().phase):toBe("character_admission_started")
			expect(reasons):toEqual({ reason })
			expect(count(r.trace, "lease")):toBe(0)
		end
		it("reports every stage in order without changing admission", function()
			local r = rig()
			local stages = observed(r)
			local runtime = started(r)
			expect(stages):toEqual(STAGES)
			expect(runtime.isAdmitted(r.subject)):toBe(true)
		end)
		it("keeps admission and refusal when stage observation raises", function()
			local admitted = rig()
			admitted.deps.stage = function(_subject, _stage): ()
				error("observer failed")
			end
			local runtime = started(admitted)
			expect(runtime.isAdmitted(admitted.subject)):toBe(true)
			local refused = rig()
			local stages = observed(refused)
			refused.deps.preflight = Spec.always(false)
			expect(refused.start().phase):toBe("character_admission_started")
			expect(stages):toEqual({ "callback_entered", "refused" })
		end)
		it("refuses a subject the identity mapping cannot place and admits a transparent one", function()
			local transparent = rig()
			transparent.deps.identity = function(subject: Host.Subject): unknown
				return subject.UserId
			end
			local runtime = started(transparent)
			expect(runtime.isAdmitted(transparent.subject)):toBe(true)
			for _, mapped in { 0, -1, -1.5, 9007199254740992 } do
				refusedBeforeLease("identity_invalid", function(r)
					r.deps.identity = Spec.always(mapped)
				end)
			end
			refusedBeforeLease("identity_invalid", function(r)
				r.deps.identity = function(_subject): unknown
					error("identity failed")
				end
			end)
		end)
		it("refuses a missing route or a fence no lease could have written before any lease", function()
			local routes: { Host.Route? } = { routed("subject", 0), routed("subject", -1), routed("subject", 1.5), nil }
			for index = 1, 4 do
				refusedBeforeLease("route_shape_invalid", function(r)
					r.deps.route.arrive = Spec.always(routes[index])
				end)
			end
		end)
		it("refuses a routed character the subject no longer owns before any lease", function()
			refusedBeforeLease("roster_ownership_refused", function(r)
				r.deps.roster.owns = function(_id, _character): (boolean, unknown)
					return false, nil
				end
			end)
			refusedBeforeLease("roster_ownership_refused", function(r)
				r.deps.roster.owns = function(_id, _character): (boolean, unknown)
					error("roster unavailable")
				end
			end)
			refusedBeforeLease("roster_ownership_refused", function(r)
				r.deps.route.arrive = Spec.always(routed("other", 1))
				r.deps.roster.owns = function(_id, character: string): (boolean, unknown)
					return character == "subject", {}
				end
			end)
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
				local runtime = started(r)
				expect(reasons):toEqual({ "fence_refused" })
				Spec.is(r.control.releases, 1, count(r.trace, "load"), 0, runtime.isAdmitted(r.subject), false)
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
						r.deps.actor.admitPlayer = fail
					elseif seam == "body" then
						r.deps.body.admitPlayer = fail
					else
						r.deps.movement.admitPlayer = fail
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
				local runtime = started(r)
				expect(runtime.isAdmitted(r.subject)):toBe(true)
				expect(reasons):toEqual({})
				Spec.is(r.control.releases, 0, r.trace[#r.trace], "movement")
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
			local runtime = started(r)
			local prepared = runtime.prepareReturn(r.subject)
			local snapshot = assert(prepared)
			Spec.is(snapshot.userId, 41, snapshot.characterId, "subject", snapshot.fence, 1)
			Spec.is(runtime.recover(r.subject, snapshot), true, routes, 1)
			expect(fences):toEqual({ 3, 1 })
			Spec.is(count(r.trace, "lease"), 2, count(r.trace, "release"), 1, count(r.trace, "unbind"), 1)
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
			Spec.is(admits, 1, runtime.isAdmitted(r.subject), true)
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
