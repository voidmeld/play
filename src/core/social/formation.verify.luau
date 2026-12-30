--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./formation")
local Shape = require("./shape")
local Social = require("../../../tools/fixtures/social")
local Spec = require("../../../tools/fixtures/spec")
local Tuned = require("./internal/specs/tuned")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local identities = {
		realms = Shape.freezeDeep({ north = true, south = true, east = true }),
		nameIds = Shape.freezeDeep({ sentry = true, beacon = true, wardens = true }),
		maxFingerprint = 1024,
	}
	local settings = Tuned(Social.formation, identities)
	local Core = Module.formation(settings)

	local function started(): Module.State
		local result = Core.start({
			formationId = "f1",
			nameId = "sentry",
			realmId = "north",
			homeSlotId = "woodland.guild_banner.village_courtyard",
			initiatorId = 1,
			initiatorName = "Alden",
		}, 100)
		return assert(result.state)
	end

	local counter = 0

	local function step(state: Module.State, event: Module.EventDraft, at: number): Module.Result
		counter += 1
		event.eventId = event.eventId or ("e" .. counter)
		event.expectedRevision = event.expectedRevision or state.revision
		return Core.transition(state, event, at)
	end

	local function invited(state: Module.State, ids: { number }): Module.State
		for _, id in ids do
			state = assert(
				step(state, { kind = "invite", actorUserId = 1, targetUserId = id, targetRealmId = "north" }, 110).state
			)
		end
		return state
	end

	local function consented(state: Module.State, ids: { number }): Module.State
		for _, id in ids do
			state = assert(
				step(state, { kind = "consent", actorUserId = id, actorRealmId = "north", actorName = "M" .. id }, 120).state
			)
		end
		return state
	end

	local function ready(): Module.State
		local state = consented(invited(started(), { 2, 3, 4, 5 }), { 2, 3, 4, 5 })
		return assert(step(state, { kind = "fee_held", actorUserId = 1 }, 130).state)
	end

	describe("FellowshipFormationCore consent flow", function()
		it("needs five distinct consenting founders and a held fee before completion", function()
			local state = started()
			Spec.is(Core.REQUIRED_FOUNDERS, 5, Core.FEE_COPPER, 1000)
			expect(step(state, { kind = "complete", actorUserId = 1 }, 110).reason):toBe("founders_missing")
			state = consented(invited(state, { 2, 3, 4, 5 }), { 2, 3, 4, 5 })
			expect(#state.founders):toBe(5)
			expect(step(state, { kind = "complete", actorUserId = 1 }, 130).reason):toBe("fee_unpaid")
			expect(
				step(state, { kind = "invite", actorUserId = 1, targetUserId = 6, targetRealmId = "north" }, 130).reason
			):toBe("formation_full")
			state = assert(step(state, { kind = "fee_held", actorUserId = 1 }, 130).state)
			expect(step(state, { kind = "fee_held", actorUserId = 1 }, 131).reason):toBe("fee_already_held")
			expect(step(state, { kind = "complete", actorUserId = 2 }, 140).reason):toBe("forged_membership")
			local done = assert(step(state, { kind = "complete", actorUserId = 1 }, 140).state)
			Spec.is(done.phase, "completed", done.feeState, "consumed")
			expect(step(done, { kind = "fee_refunded" }, 150).reason):toBe("nothing_to_refund")
		end)

		it("counts each founder once and refuses a duplicate or uninvited consent", function()
			local state = invited(started(), { 2, 3 })
			state = consented(state, { 2 })
			local again =
				step(state, { kind = "consent", actorUserId = 2, actorRealmId = "north", actorName = "M2" }, 125)
			expect(again.reason):toBe("already_consented")
			expect(
				step(state, { kind = "consent", actorUserId = 9, actorRealmId = "north", actorName = "M9" }, 125).reason
			):toBe("invite_unknown")
			expect(
				step(state, { kind = "invite", actorUserId = 2, targetUserId = 7, targetRealmId = "north" }, 125).reason
			):toBe("forged_membership")
			expect(
				step(state, { kind = "invite", actorUserId = 1, targetUserId = 2, targetRealmId = "north" }, 125).reason
			):toBe("already_listed")
			local replayEvent = {
				kind = "consent",
				eventId = "same",
				actorUserId = 3,
				actorRealmId = "north",
				actorName = "M3",
				expectedRevision = state.revision,
			}
			local first = Core.transition(state, replayEvent, 126)
			expect(first.ok):toBe(true)
			local replay = Core.transition(first.state, replayEvent, 127)
			Spec.is(replay.replayed, true, #assert(replay.state).founders, 3)
		end)

		it("cancels when a founder leaves or declines and refunds the held fee once", function()
			for _, kind in { "withdraw", "decline" } do
				local state = ready()
				local actor = if kind == "withdraw" then 3 else 1
				if kind == "decline" then
					state = invited(started(), { 2 })
					state = assert(step(state, { kind = "fee_held", actorUserId = 1 }, 120).state)
					actor = 2
				end
				local cancelled = assert(step(state, { kind = kind, actorUserId = actor }, 150).state)
				expect(cancelled.phase):toBe("cancelled")
				expect(step(cancelled, { kind = "complete", actorUserId = 1 }, 160).reason):toBe("formation_closed")
				local refunded = assert(step(cancelled, { kind = "fee_refunded" }, 170).state)
				expect(refunded.feeState):toBe("refunded")
				expect(step(refunded, { kind = "fee_refunded" }, 180).reason):toBe("nothing_to_refund")
			end
		end)

		it("expires after ten minutes and refunds instead of completing", function()
			local state = ready()
			local late = Core.FORMATION_TTL_SEC + 101
			local swept = assert(step(state, { kind = "sweep" }, late).state)
			expect(swept.phase):toBe("cancelled")
			expect(assert(step(state, { kind = "complete", actorUserId = 1 }, late).state).phase):toBe("cancelled")
			expect(assert(step(swept, { kind = "fee_refunded" }, late + 1).state).feeState):toBe("refunded")
		end)

		it("lets only one of two concurrent completions win", function()
			local state = ready()
			local function complete(source: Module.State, eventId: string, revision: number, at: number): Module.Result
				local event = { kind = "complete", eventId = eventId, expectedRevision = revision, actorUserId = 1 }
				return Core.transition(source, event, at)
			end
			local first, second = complete(state, "c1", state.revision, 200), complete(state, "c2", state.revision, 200)
			Spec.is(first.ok, true, second.ok, true)
			local completed = assert(first.state)
			expect(complete(completed, "c2", state.revision, 201).reason):toBe("revision_conflict")
			local retry = complete(completed, "c3", completed.revision, 201)
			expect(retry.reason):toBe("formation_closed")
		end)

		it("founds the guild with all five founders and rejects malformed or tampered state", function()
			local done = assert(step(ready(), { kind = "complete", actorUserId = 1 }, 200).state)
			local FellowshipModule = require("./fellowship")
			local Fellowship = FellowshipModule.fellowship(Tuned(Social.fellowship, identities))
			local founded = Fellowship.createFromFormation({
				fellowshipId = done.fellowshipId,
				nameId = done.nameId,
				realmId = done.realmId,
				homeSlotId = done.homeSlotId,
				founders = done.founders,
			}, 210)
			Spec.is(founded.ok, true, #assert(founded.state).members, 5)
			expect(assert(founded.state).stewardUserId):toBe(1)
			local tampered: Module.State = table.clone(done)
			tampered.founders = { done.founders[1] }
			expect((Core.projectState(tampered))):toBeNil()
			local future: Module.State = table.clone(done)
			future.schemaVersion = 2
			expect((Core.projectState(future))):toBeNil()
		end)
	end)

	it("uses configured founder, fee, lifetime, identity and receipt bounds", function()
		local source = ready()
		local bounds: { [string]: number } = {
			requiredFounders = 2,
			fee = 1,
			maxReceipts = 1,
			maxTime = 0,
			maxNameLength = 1,
			maxId = 1,
			maxRevision = 0,
			maxFingerprint = 1,
		}
		for key, limit in bounds do
			expect(Module.formation(Tuned(settings, { [key] = limit })).projectState(source)):toBeNil()
		end
		local cfg: Module.Config = table.clone(settings)
		cfg.formationTtlSec, cfg.fellowshipPrefix = 2, "team:"
		local request: Module.StartRequest = {
			formationId = "ab",
			nameId = "sentry",
			realmId = "north",
			homeSlotId = "h",
			initiatorId = 1,
			initiatorName = "Founder",
		}
		local begun = Module.formation(cfg).start(request, 0)
		Spec.is(assert(begun.state).expiresAtSec, 2, assert(begun.state).fellowshipId, "team:ab")
		cfg.maxFormationId = 1
		expect(Module.formation(cfg).start(request, 0).reason):toBe("invalid_request")
		cfg = table.clone(settings)
		cfg.realms, cfg.nameIds = { elsewhere = true }, { other = true }
		expect(Module.formation(cfg).start(request, 0).reason):toBe("invalid_request")
	end)
end
