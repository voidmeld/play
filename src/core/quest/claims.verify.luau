--!strict
local Bdd = require("@verify/src/bdd")
local Claims = require("./claims")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local Core = Claims.claims({
	recordTtlSec = 4 * 60 * 60,
	claimLeaseSec = 90,
	carrierContract = "example.reserved.v1",
	memberCount = 5,
	maxText = 256,
	retryDelaysSec = { 1, 2, 4 },
})
type Record = Claims.Record
type StateMember = { id: string, connected: boolean, departed: boolean, disconnectedAtSec: number? }
type Seed = {
	runId: string,
	packageId: string,
	placeId: number,
	accessCode: string,
	privateServerId: string,
	partyId: string,
	leaderUserId: number,
	request: { requestId: string },
	rows: { { userId: number, characterId: string? } },
	members: { { userId: number, characterId: string } },
	runState: { runId: string, revision: number, status: string, checkpointId: string?, members: { StateMember } }?,
}

local NOW = 1000
local destination = 1
local JOB = "job-a"

local function input(): Seed
	return {
		runId = "run:1",
		packageId = "delve",
		placeId = destination,
		accessCode = "access-1",
		privateServerId = "server-1",
		partyId = "party.1",
		leaderUserId = 11,
		request = { requestId = "admit:run:1" },
		rows = { { userId = 11 }, { userId = 12 } },
		members = { { userId = 11, characterId = "c11" }, { userId = 12, characterId = "c12" } },
		runState = { runId = "run:1", revision = 1, status = "active", members = {} },
	}
end

local function fresh(): Record
	local record = Core.newRecord(input(), NOW)
	return assert(record)
end

local function claimed(): Record
	return assert(Core.claimTransform("server-1", JOB, NOW)(fresh()))
end

local function write(runState: unknown, record: unknown, at: number?): Record?
	return Core.writeThroughTransform("run:1", runState, JOB, at or NOW)(record)
end

local function state(revision: number, status: string?, departed: string?)
	return {
		runId = "run:1",
		revision = revision,
		status = status or "active",
		members = {
			{ id = "c11", connected = true, departed = false },
			{ id = "c12", connected = departed ~= "c12", departed = departed == "c12" },
		},
	}
end

local function interrupted(): Record
	local members: { { userId: number, characterId: string } } = {}
	local rows: { { userId: number, characterId: string? } } = {}
	local stateMembers: { StateMember } = {}
	for id = 11, 15 do
		members[#members + 1] = { userId = id, characterId = "c" .. id }
		rows[#rows + 1] = { userId = id, characterId = "c" .. id }
		stateMembers[#stateMembers + 1] = {
			id = "c" .. id,
			connected = id ~= 15,
			departed = false,
			disconnectedAtSec = if id == 15 then NOW - 301 else nil,
		}
	end
	local seed = input()
	seed.members = members
	seed.rows = rows
	seed.runState = {
		runId = "run:1",
		revision = 1,
		status = "active",
		checkpointId = "unlocked.rest",
		members = stateMembers,
	}
	return assert(Core.claimTransform("server-1", JOB, NOW)(assert((Core.newRecord(seed, NOW - 400)))))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("reserved run records", function()
		it("keeps optional stored fields optional and refuses values outside their declared types", function()
			local record = fresh()
			expect(Core.validRecord(record)):toBe(true)
			local wrong: { [string]: unknown } =
				{ runState = 17, replacementInvitation = false, claimedByJobId = 17, claimedAtSec = false }
			for field, value in wrong do
				local malformed = assert(Value.raw(record))
				malformed[field] = value
				expect(Core.validRecord(malformed)):toBe(false)
			end
		end)
		it("creates one record per run carrying its first run state and refuses to overwrite it", function()
			local record = fresh()
			expect(record.status):toBe("reserved")
			expect(record.stateRevision):toBe(1)
			expect(assert(record.runState).revision):toBe(1)
			expect(record.expiresAtSec):toBe(NOW + Core.RECORD_TTL_SEC)
			local create = Core.createTransform(record)
			expect(create(nil)):toBe(record)
			expect(create(record)):toBeNil()
		end)
		it("refuses a record without a first run state or with a leader outside the party", function()
			local stateless = input()
			stateless.runState = nil
			expect((Core.newRecord(stateless, NOW))):toBeNil()
			local bad = input()
			bad.leaderUserId = 99
			local record, reason = Core.newRecord(bad, NOW)
			expect(record):toBeNil()
			expect(reason):toBe("record_invalid")
		end)
		it("lets one server claim the record and refuses a second while the lease holds", function()
			local record = claimed()
			expect(record.claimedByJobId):toBe(JOB)
			expect(Core.claimTransform("server-1", "job-b", NOW + 10)(record)):toBeNil()
			expect(assert(Core.claimTransform("server-1", JOB, NOW + 10)(record)).claimedAtSec):toBe(NOW + 10)
			local stale = assert(Core.claimTransform("server-1", "job-b", NOW + Core.CLAIM_LEASE_SEC + 1)(record))
			expect(stale.claimedByJobId):toBe("job-b")
			expect(Core.claimTransform("server-9", JOB, NOW)(record)):toBeNil()
		end)
		it("renews only its own live claim", function()
			local record = claimed()
			expect(assert(Core.renewTransform("run:1", JOB, NOW + 30)(record)).claimedAtSec):toBe(NOW + 30)
			expect(Core.renewTransform("run:1", "job-b", NOW + 30)(record)):toBeNil()
			expect(Core.renewTransform("run:1", JOB, NOW + Core.CLAIM_LEASE_SEC + 1)(record)):toBeNil()
		end)
		it("writes run state through only forward, only from the claiming server, and closes at completion", function()
			local record = claimed()
			local first = assert(write(state(3), record))
			expect(first.stateRevision):toBe(3)
			expect(first.status):toBe("active")
			expect(write(state(3), first)):toBeNil()
			expect(write(state(2), first)):toBeNil()
			expect(Core.writeThroughTransform("run:1", state(4), "job-b", NOW)(first)):toBeNil()
			expect(Core.writeThroughTransform("run:9", state(4), JOB, NOW)(first)):toBeNil()
			expect(write(state(4), fresh())):toBeNil()
			local closed = assert(write(state(5, "completed"), first))
			expect(closed.status):toBe("closed")
			expect(write(state(6), closed)):toBeNil()
			expect(write(state(1), nil)):toBeNil()
		end)
		it("closes a run that ended without completing so nobody rejoins it", function()
			local record = claimed()
			local closed = assert(Core.closeTransform("run:1")(record))
			expect(closed.status):toBe("closed")
			expect(Core.closeTransform("run:1")(closed)):toBeNil()
			local target, reason = Core.rejoinTarget(closed, 11, NOW)
			expect(target):toBeNil()
			expect(reason):toBe("run_closed")
		end)
		it("routes a rejoining member to the run's reserved server", function()
			local record = assert(write(state(2), claimed()))
			local target = assert(Core.rejoinTarget(record, 12, NOW + 60))
			expect(target.accessCode):toBe("access-1")
			expect(target.privateServerId):toBe("server-1")
		end)
		local refusals: { { name: string, reason: string, userId: number, at: number, departed: string?, status: string? } } =
			{
				{ name = "a missing record", reason = "run_missing", userId = 11, at = NOW },
				{ name = "a stranger", reason = "not_member", userId = 13, at = NOW },
				{ name = "an expired run", reason = "run_expired", userId = 11, at = NOW + Core.RECORD_TTL_SEC + 1 },
				{ name = "a departed member", reason = "member_departed", userId = 12, at = NOW, departed = "c12" },
				{ name = "a completed run", reason = "run_closed", userId = 11, at = NOW, status = "completed" },
			}
		for _, case in refusals do
			it("refuses rejoin for " .. case.name, function()
				local record: Record? = nil
				if case.reason ~= "run_missing" then
					record = write(state(2, case.status, case.departed), claimed())
				end
				local target, reason = Core.rejoinTarget(record, case.userId, case.at)
				expect(target):toBeNil()
				expect(reason):toBe(case.reason)
			end)
		end
		it("tells a reserved server from a public or owned private one", function()
			expect(Core.isReservedServer("server-1", 0)):toBe(true)
			expect(Core.isReservedServer("", 0)):toBe(false)
			expect(Core.isReservedServer("server-1", 42)):toBe(false)
		end)
		it("carries one fenced carrier per member and hands each member only their own", function()
			local data = Core.teleportData({ [11] = { userId = 11 }, [12] = { userId = 12 } })
			expect(assert(Value.raw(Core.carrierFor(data, 12))).userId):toBe(12)
			expect(Core.carrierFor(data, 13)):toBeNil()
			expect(Core.carrierFor({ contract = "other", carriers = data.carriers }, 12)):toBeNil()
		end)
		it("returns the configured bounded teleport retry delays", function()
			expect(Core.retryDelaysSec()):toEqual({ 1, 2, 4 })
		end)
	end)
	describe("replacement lease roster", function()
		it("reads only the replacement identities the party consumer needs", function()
			expect(Core.readReplacementIdentity({ userId = 16, priorId = "c15", leaderUserId = 11 })):toEqual({
				userId = 16,
				priorId = "c15",
				leaderUserId = 11,
			})
			expect(Core.readReplacementIdentity({ userId = 16, priorId = "c15", leaderUserId = false })):toBeNil()
			expect(Core.readReplacementIdentity({ userId = 16, priorId = "c15" })):toBeNil()
		end)
		it("refuses a malformed replacement state without throwing or changing the held lease", function()
			local record = interrupted()
			local apply = Core.replaceRosterTransform(record.runId, {
				expectedRevision = record.stateRevision,
				state = false,
				acceptance = {},
			}, record.members, JOB, NOW)
			local ok, result = pcall(apply, record)
			expect(ok):toBe(true)
			expect(result):toBeNil()
			expect(record.claimedByJobId):toBe(JOB)
			expect(record.stateRevision):toBe(1)
		end)
		it("holds a seat at the expiry boundary and only accepts an invitation from the held lease", function()
			local record = interrupted()
			local invite = { userId = 16, priorId = "c15", expectedRevision = 1, recoveryWindowSec = 300 }
			expect(Core.inviteReplacementTransform(invite, "another-job", NOW)(record)):toBeNil()
			expect(Core.inviteReplacementTransform(invite, JOB, NOW - 1)(record)):toBeNil()
			local invited = assert(Core.inviteReplacementTransform(invite, JOB, NOW)(record))
			expect(Core.rejoinTarget(invited, 16, NOW)).never:toBeNil()
			expect(Core.rejoinTarget(record, 16, NOW)):toBeNil()
		end)
		it("commits one full roster and refuses stale lease, duplicate identities and departed re-entry", function()
			local record = interrupted()
			local invite = { userId = 16, priorId = "c15", expectedRevision = 1, recoveryWindowSec = 300 }
			record = assert(Core.inviteReplacementTransform(invite, JOB, NOW)(record))
			local rows: { { userId: number, characterId: string } } = {}
			local members: { StateMember } = {}
			local requests: { { id: string } } = {}
			for id = 11, 14 do
				rows[#rows + 1] = { userId = id, characterId = "c" .. id }
				members[#members + 1] = { id = "c" .. id, connected = true, departed = false }
				requests[#requests + 1] = { id = "c" .. id }
			end
			rows[5] = { userId = 16, characterId = "c16" }
			members[5] = { id = "c16", connected = true, departed = false }
			requests[5] = { id = "c16" }
			local plan = {
				expectedRevision = 1,
				state = { runId = record.runId, revision = 2, status = "active", members = members },
				acceptance = {
					runId = record.runId,
					packageId = record.packageId,
					requestId = "replacement",
					leaderId = "c11",
					members = requests,
				},
			}
			expect(Core.replaceRosterTransform(record.runId, plan, rows, "another-job", NOW)(record)):toBeNil()
			local replaced = assert(Core.replaceRosterTransform(record.runId, plan, rows, JOB, NOW)(record))
			expect(#replaced.members):toBe(5)
			expect(replaced.replacementInvitation):toBeNil()
			expect(Core.rejoinTarget(replaced, 15, NOW)):toBeNil()
			expect(Core.rejoinTarget(replaced, 16, NOW)).never:toBeNil()
			expect(Core.replaceRosterTransform(record.runId, plan, rows, JOB, NOW)(replaced)):toBeNil()
			rows[5] = { userId = 16, characterId = "c11" }
			expect(Core.replaceRosterTransform(record.runId, plan, rows, JOB, NOW)(record)):toBeNil()
		end)
	end)
end
