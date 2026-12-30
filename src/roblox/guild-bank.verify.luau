--!strict

local Banks = require("../core/social/guildbank")
local Bdd = require("@verify/src/bdd")
local Host = require("./guild-bank")
local Scene = require("./internal/specs/bank-guild")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Profile = Scene.Profile
type Rig = {
	profiles: { [number]: Profile },
	state: Banks.State,
	saves: number,
	skip: boolean,
	unreadable: boolean,
	uncertain: boolean,
	retry: ((Profile) -> Profile)?,
}

local bankRules, ledger, configured = Scene.configure(5, 3)

local function rig()
	local profiles: { [number]: Profile } = {
		[1] = { inventory = { ore = 8 }, ledger = ledger.emptyLedger() },
		[2] = { inventory = {}, ledger = ledger.emptyLedger() },
	}
	local s: Rig = {
		profiles = profiles,
		state = assert(bankRules.emptyState("guild")),
		saves = 0,
		skip = false,
		unreadable = false,
		uncertain = false,
	}
	local service = assert(configured.mount({
		bank = {
			read = function(_id: string): Host.BankResult
				return { ok = true, state = if s.unreadable then nil else s.state, replayed = false, ambiguous = false }
			end,
			apply = function(_id: string, command: unknown): Host.BankResult
				local result = bankRules.apply(s.state, command, 100)
				s.state = result.state or s.state
				if s.uncertain then
					s.uncertain = false
					return { ok = false, replayed = false, ambiguous = true, reason = "reply_lost" }
				end
				return {
					ok = result.ok,
					state = result.state,
					replayed = result.replayed,
					ambiguous = false,
					receipts = result.receipts,
					reason = result.reason,
					fence = result.fence,
				}
			end,
		},
		materials = { { id = "ore", label = "Ore" } },
		profileFor = function(id: number): Host.ProfileAccess<Profile>?
			return {
				read = function(): Profile?
					return profiles[id]
				end,
				update = function(apply: (Profile) -> Profile)
					if s.skip then
						return
					end
					local change = s.retry
					if change ~= nil then
						s.retry = nil
						apply(profiles[id])
						profiles[id] = change(profiles[id])
					end
					profiles[id] = apply(profiles[id])
				end,
				save = function(): boolean
					s.saves += 1
					return true
				end,
			}
		end,
		membershipFor = function(id: number, _fresh: boolean): (Host.Membership?, string?)
			return { fellowshipId = "guild", role = if id == 1 then "steward" else "member", memberIds = { 1, 2 } }, nil
		end,
		clock = Spec.always(100),
		newOpId = Spec.serial("operation-"),
	}))
	return service, s
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("guild bank host", function()
		it("settles deposits and claims withdrawals without duplicate receipt credits", function()
			local service, scene = rig()
			local deposited = service.deposit(1, "ore", 6)
			assert(deposited.ok, deposited.reason)
			local withdrawn = service.withdraw(2, "ore", 3)
			assert(withdrawn.ok, withdrawn.reason)
			Spec.is(scene.state.stock.ore, 3, scene.profiles[2].inventory.ore, 3)
			local refreshed = service.refresh(2)
			assert(refreshed.ok, refreshed.reason)
			expect(scene.profiles[2].inventory.ore):toBe(3)
			expect(service.withdraw(2, "ore", 3).reason):toBe("withdrawal_limit")
		end)
		it("reconciles an uncertain deposit with a durable operation fence", function()
			local service, scene = rig()
			scene.uncertain = true
			Spec.is(service.deposit(1, "ore", 3).pending, true, scene.profiles[1].inventory.ore, 5)
			expect(service.refresh(1).ok):toBe(true)
			expect(scene.profiles[1].ledger.pending):toEqual({})
			expect(scene.state.stock.ore):toBe(3)
		end)
		it("uses final transform acceptance and refuses a missing callback", function()
			local service, scene = rig()
			scene.profiles[1].inventory = { ore = 1 }
			scene.retry = function(profile: Profile): Profile
				return { inventory = { ore = 5 }, ledger = profile.ledger }
			end
			Spec.is(service.deposit(1, "ore", 3).ok, true, scene.state.stock.ore, 3)
			local idle, missing = rig()
			missing.skip = true
			Spec.is(idle.deposit(1, "ore", 3).ok, false, missing.saves, 0)
			expect(missing.state.stock.ore):toBeNil()
		end)
		it("keeps receipt acknowledgments while a bank read has no state", function()
			local service, scene = rig()
			scene.profiles[2] =
				{ inventory = {}, ledger = { schemaVersion = 1, pending = {}, unacked = { receipt = "guild" } } }
			scene.unreadable = true
			Spec.is(service.join(2).pending, true, scene.profiles[2].ledger.unacked.receipt, "guild")
			expect(scene.saves):toBe(0)
		end)
	end)
end
