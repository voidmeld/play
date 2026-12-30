--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./allies")
local Shape = require("./shape")
local Spec = require("../../../tools/fixtures/spec")
local Tuned = require("./internal/specs/tuned")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local settings = {
		retentionSec = 30 * 24 * 60 * 60,
		maxAllies = 12,
		maxRevision = 1000000000,
		maxTime = 1000000000000,
		qualificationKinds = {
			shared_objective_contribution = true,
			expedition_clear_contribution = true,
			watch_contribution = true,
		},
		maxId = 128,
		maxFingerprint = 1024,
	}
	local Core = Module.allies(settings)
	describe("allies", function()
		local function policy(): Module.Policy
			return {
				revision = 1,
				ownerOptedOut = false,
				ownerModerationEligible = true,
				blockedUserIds = {},
				optedOutUserIds = {},
				moderationDeniedUserIds = {},
			}
		end

		local authority: Module.Authority = { validate = Spec.always(true) }

		local function qualify(
			state: Module.State,
			allyUserId: number,
			rules: Module.Policy,
			judge: Module.Authority,
			core: typeof(Core)?,
			kind: string?,
			at: number?
		): Module.Result
			return (core or Core).transition(state, {
				kind = "qualify",
				eventId = (kind or "qualify") .. ":" .. allyUserId,
				expectedRevision = state.revision,
				allyUserId = allyUserId,
				qualificationKind = kind or "shared_objective_contribution",
				qualificationReceiptId = "receipt:" .. allyUserId,
			}, at or 100, rules, judge)
		end

		it("combines every denial category without mutating the stored allies", function()
			local state = assert(Core.emptyState(1))
			local rules = policy()
			for userId = 2, 4 do
				state = assert(qualify(state, userId, rules, authority).state)
			end
			rules.blockedUserIds = { 2, 6 }
			rules.optedOutUserIds = { 3, 6 }
			rules.moderationDeniedUserIds = { 4, 6 }
			Spec.is(#assert(Core.projectPrivate(state, rules, 1, 100)), 0, #state.entries, 3)
			expect(qualify(state, 6, rules, authority).reason):toBe("privacy_denied")
		end)

		it("requires each policy list to contain sorted unique positive user identities", function()
			local state = assert(Core.emptyState(1))
			local invalidLists: { unknown } = {
				{ 2, 2 },
				{ 3, 2 },
				{ [1] = 2, [3] = 3 },
				{ 0 },
				{ 1.5 },
				{ math.huge },
				{ "2" },
				false,
			}
			for _, field in { "blockedUserIds", "optedOutUserIds", "moderationDeniedUserIds" } do
				for _, invalid in invalidLists do
					local raw = assert(Shape.raw(policy()))
					raw[field] = invalid
					local result = Core.transition(state, {
						kind = "reconcile",
						eventId = "reconcile",
						expectedRevision = 0,
					}, 100, raw, nil)
					Spec.is(result.reason, "invalid_policy", Core.projectPrivate(state, raw, 1, 100), nil)
				end
			end
		end)

		it("snapshots policy eligibility before consulting qualification authority", function()
			local rules = policy()
			local result = qualify(assert(Core.emptyState(1)), 2, rules, {
				validate = function(): boolean
					rules.revision = 99
					rules.ownerOptedOut = true
					rules.ownerModerationEligible = false
					table.insert(rules.blockedUserIds, 2)
					return true
				end,
			})
			expect(result.ok):toBe(true)
			local state = assert(result.state)
			Spec.is(state.policyRevision, 1, #state.entries, 1, state.entries[1].allyUserId, 2)
		end)

		it("refreshes an existing ally without duplicating it or changing the prior state", function()
			local rules = policy()
			local first = assert(qualify(assert(Core.emptyState(1)), 2, rules, authority).state)
			local prior = assert(qualify(first, 3, rules, authority).state)
			local result = qualify(prior, 3, rules, authority, nil, "expedition_clear_contribution", 101)
			expect(result.ok):toBe(true)
			local state = assert(result.state)
			expect(#state.entries):toBe(2)
			expect(state.entries[1]):toEqual({
				allyUserId = 3,
				qualificationKind = "expedition_clear_contribution",
				qualificationReceiptId = "receipt:3",
				lastQualifiedAtSec = 101,
				expiresAtSec = 101 + Core.RETENTION_SEC,
			})
			Spec.is(state.entries[2].allyUserId, 2, prior.entries[2].allyUserId, 3)
			expect(prior.entries[2].lastQualifiedAtSec):toBe(100)
		end)
		it("uses configured qualification kinds, retention, capacity and projection bounds", function()
			local cfg: Module.Config = table.clone(settings)
			cfg.qualificationKinds, cfg.retentionSec, cfg.maxAllies = { helped = true }, 2, 1
			local core = Module.allies(cfg)
			local state = assert(qualify(assert(core.emptyState(1)), 2, policy(), authority, core, "helped", 1).state)
			expect(state.entries[1].expiresAtSec):toBe(3)
			state = assert(qualify(state, 3, policy(), authority, core, "helped", 2).state)
			Spec.is(#state.entries, 1, state.entries[1].allyUserId, 3)
			for _, key in { "maxAllies", "maxRevision", "maxTime", "maxId", "maxFingerprint" } do
				local bounded = Tuned(cfg, { [key] = if key == "maxAllies" then 0 else 1 })
				expect(Module.allies(bounded).projectState(state)):toBeNil()
			end
		end)

		it(
			"copies the configured qualification kinds, so a later edit of the supplied table changes nothing",
			function()
				local config: Module.Config = table.clone(settings)
				config.qualificationKinds = { watch_contribution = true }
				local copied = Module.allies(config)
				expect(table.isfrozen(config.qualificationKinds)):toBe(false)
				config.qualificationKinds.expedition_clear_contribution = true
				config.qualificationKinds.watch_contribution = nil
				expect(table.isfrozen(copied.QUALIFICATION_KINDS)):toBe(true)
				expect(copied.QUALIFICATION_KINDS):toEqual({ watch_contribution = true })
				local function qualified(kind: string): Module.Result
					return qualify(assert(copied.emptyState(1)), 2, policy(), authority, copied, kind)
				end
				expect(qualified("watch_contribution").ok):toBe(true)
				expect(qualified("expedition_clear_contribution").reason):toBe("invalid_event")
			end
		)
	end)
end
