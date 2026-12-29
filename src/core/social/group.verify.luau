--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./group")
local Shape = require("./shape")
local Social = require("../../../tools/fixtures/social")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Call = { groupId: string, operation: string, actorUserId: number, subjectUserId: number, nowSec: number }
type Check = { a: unknown, r: unknown, why: string, at: number? }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	local settings: Module.Config = table.clone(Social.group)
	settings.recoveryTtlSec, settings.maxTickets, settings.maxRoster = 900, 12, 64
	settings.maxRevision, settings.maxFingerprint = 1000000000, 1024
	local Core, GROUP, NOW, INVITER, MEMBER, CANDIDATE = Module.group(settings), "group.woodland.1", 1000, 201, 202, 301
	local is = Spec.is
	local equal = Spec.equal
	local function relations(u: number, at: number, p: { [string]: unknown }?): Shape.Raw
		local b = Social.relations(u, at)
		return if p == nil then assert(Shape.raw(b)) else Spec.rawPatch(b, p)
	end
	local function admission(m: unknown, s: unknown)
		return { members = m, subject = s }
	end
	local function std(at: number?, mp: { [string]: unknown }?, sp: { [string]: unknown }?, sub: number?)
		local t = at or NOW
		return admission({ relations(INVITER, t), relations(MEMBER, t, mp) }, relations(sub or CANDIDATE, t, sp))
	end
	local function request(p: { [string]: unknown }?): Shape.Raw
		local b: Shape.Raw = { groupId = GROUP, inviterUserId = INVITER, candidateUserId = CANDIDATE }
		return if p == nil then b else Spec.rawPatch(b, p)
	end
	local function auth(ok: boolean): (Module.Authority, { Call })
		local calls: { Call } = {}
		local s: Module.Authority = {
			validate = function(g, op, a, sub, at)
				table.insert(calls, { groupId = g, operation = op, actorUserId = a, subjectUserId = sub, nowSec = at })
				return ok
			end,
		}
		return s, calls
	end
	local function okAuth(): Module.Authority
		return (auth(true))
	end
	local function copyState(v: Module.State): Module.State
		local out = table.clone(v)
		out.tickets, out.receipts = {}, table.clone(v.receipts)
		for _, t in v.tickets do
			table.insert(out.tickets, table.clone(t))
		end
		return out
	end
	local function refused(a: unknown, r: unknown, why: string, at: number?)
		local s, calls = auth(true)
		is(Spec.reason(Core.admit(a, r, at or NOW, s)), why, #calls, 0)
	end
	local function refusalRow(a: unknown, r: unknown, why: string, at: number?): Check
		return { a = a, r = r, why = why, at = at }
	end
	local function refusalCase(name: string, ...: Check)
		return { name = name, checks = { ... } }
	end
	local function empty(): Module.State
		return assert(Core.emptyState(GROUP))
	end
	local function depart(s: Module.State, u: number, at: number, rows: unknown?, id: string?): Module.Result
		local event = { kind = "depart", eventId = id or ("depart." .. u), expectedRevision = s.revision, userId = u }
		return Core.transition(
			s,
			event,
			at,
			admission(rows or { relations(INVITER, at), relations(MEMBER, at) }, relations(u, at)),
			okAuth()
		)
	end
	local function recover(
		s: Module.State,
		at: number,
		id: string,
		a: unknown?,
		authority: Module.Authority?
	): Module.Result
		local event = { kind = "recover", eventId = id, expectedRevision = s.revision, userId = CANDIDATE }
		return Core.transition(s, event, at, a or std(at), authority or okAuth())
	end

	describe("GroupCore", function()
		local matrix = {
			refusalCase(
				"refuses a candidate a non-inviting member has blocked before the authority is consulted",
				refusalRow(std(NOW, { blockedUserIds = { CANDIDATE } }), request(), "blocked")
			),
			refusalCase(
				"refuses a candidate who has blocked a non-inviting member before the authority is consulted",
				refusalRow(std(NOW, nil, { blockedUserIds = { MEMBER } }), request(), "blocked")
			),
			refusalCase(
				"refuses a moderation-denied candidate in either direction",
				refusalRow(std(NOW, nil, { moderationEligible = false }), request(), "moderation_denied"),
				refusalRow(std(NOW, { moderationDeniedUserIds = { CANDIDATE } }), request(), "moderation_denied"),
				refusalRow(std(NOW, nil, { moderationDeniedUserIds = { MEMBER } }), request(), "moderation_denied")
			),
			refusalCase(
				"refuses an opted-out candidate in either direction",
				refusalRow(std(NOW, { optedOutUserIds = { CANDIDATE } }), request(), "privacy_denied"),
				refusalRow(std(NOW, nil, { optedOutUserIds = { MEMBER } }), request(), "privacy_denied")
			),
			refusalCase(
				"refuses a platform read stamped after the decision clock",
				refusalRow(std(NOW + 1), request(), "relations_unread")
			),
			refusalCase(
				"refuses an admission carrying no member reads at all",
				refusalRow(admission({}, relations(CANDIDATE, NOW)), request(), "relations_missing"),
				refusalRow(admission({ relations(INVITER, NOW) }, nil), request(), "relations_missing")
			),
			refusalCase(
				"refuses a subject read that is not the candidate's own",
				refusalRow(std(NOW, nil, nil, 999), request(), "relations_conflict"),
				refusalRow(
					admission({ relations(INVITER, NOW), relations(INVITER, NOW) }, relations(CANDIDATE, NOW)),
					request(),
					"relations_conflict"
				)
			),
			refusalCase(
				"refuses an unknown inviter, a self invite, and an existing member",
				refusalRow(std(), request({ inviterUserId = 999 }), "inviter_unknown"),
				refusalRow(std(), request({ inviterUserId = CANDIDATE }), "self_target"),
				refusalRow(std(NOW, nil, nil, MEMBER), request({ candidateUserId = MEMBER }), "already_member")
			),
			refusalCase(
				"refuses malformed clocks, requests, and relation shapes before the authority is consulted",
				refusalRow(std(), request(), "invalid_clock", -1),
				refusalRow(std(), request({ extra = 1 }), "invalid_request"),
				refusalRow(std(), request({ candidateUserId = 0 }), "invalid_request"),
				refusalRow(
					admission({ relations(INVITER, NOW, { blockedUserIds = { 5, 4 } }) }, relations(CANDIDATE, NOW)),
					request(),
					"invalid_relations"
				),
				refusalRow(
					admission({ relations(INVITER, NOW, { extra = true }) }, relations(CANDIDATE, NOW)),
					request(),
					"invalid_relations"
				)
			),
		}
		for _, c in matrix do
			it(c.name, function()
				for _, ch in c.checks do
					refused(ch.a, ch.r, ch.why, ch.at)
				end
			end)
		end
		it("refuses a platform read older than the freshness window and admits at the exact boundary", function()
			refused(std(NOW - Core.RELATIONS_MAX_AGE_SEC - 1), request(), "relations_stale")
			local s, calls = auth(true)
			is(Core.admit(std(NOW - Core.RELATIONS_MAX_AGE_SEC), request(), NOW, s).ok, true, #calls, 1)
		end)
		it("admits only through the server-observed authority named last", function()
			local s, calls = auth(true)
			local dec = Core.admit(std(), request(), NOW, s)
			is(dec.ok, true, dec.reason, nil, Spec.deepFrozen(dec), true)
			equal(calls, {
				{
					groupId = GROUP,
					operation = "admit",
					actorUserId = INVITER,
					subjectUserId = CANDIDATE,
					nowSec = NOW,
				},
			})
			is(Spec.reason(Core.admit(std(), request(), NOW, (auth(false)))), "admission_denied")
			is(
				Core.admit(std(), request(), NOW, { validate = Spec.always(true), extra = 1 }).reason,
				"admission_denied"
			)
			is(Core.admit(std(), request(), NOW, nil).reason, "admission_denied")
		end)
		it("hides blocked, moderation-denied, and opted-out rows from a projected roster", function()
			local p = { blockedUserIds = { 301 }, moderationDeniedUserIds = { 302 }, optedOutUserIds = { 303 } }
			local visible = assert(Core.visibleRoster(relations(INVITER, NOW, p), { INVITER, 301, 302, 303, 304 }, NOW))
			equal(visible, { INVITER, 304 })
			is(Spec.deepFrozen(visible), true)
		end)
		it("shows a viewer who is not moderation-eligible an empty roster", function()
			equal(
				(
					Core.visibleRoster(
						relations(INVITER, NOW, { moderationEligible = false }),
						{ INVITER, MEMBER, CANDIDATE },
						NOW
					)
				),
				{}
			)
		end)
		it("refuses to project a roster from a stale, unread, or malformed read", function()
			local big: { number } = {}
			for i = 1, Core.MAX_ROSTER + 1 do
				big[i] = 400 + i
			end
			is((Core.visibleRoster(relations(INVITER, NOW - Core.RELATIONS_MAX_AGE_SEC - 1), { MEMBER }, NOW)), nil)
			is((Core.visibleRoster(relations(INVITER, NOW + 1), { MEMBER }, NOW)), nil)
			is((Core.visibleRoster(relations(INVITER, NOW), { MEMBER, MEMBER }, NOW)), nil)
			is((Core.visibleRoster(relations(INVITER, NOW), { 0 }, NOW)), nil)
			is((Core.visibleRoster(relations(INVITER, NOW), { MEMBER }, -1)), nil)
			is((Core.visibleRoster(relations(INVITER, NOW), big, NOW)), nil)
		end)
		it("mints a recovery ticket expiring at the exact recovery window", function()
			local state = Spec.ok(depart(empty(), CANDIDATE, NOW))
			equal(
				state.tickets,
				{ { userId = CANDIDATE, departedAtSec = NOW, expiresAtSec = NOW + Core.RECOVERY_TTL_SEC } }
			)
			is(state.revision, 1, state.lastClockSec, NOW, state.relationsReadAtSec, NOW, Spec.deepFrozen(state), true)
		end)
		it("refreshes an existing recovery ticket without duplicating it or changing the prior state", function()
			local prior = Spec.ok(depart(Spec.ok(depart(empty(), CANDIDATE, NOW)), CANDIDATE + 1, NOW + 1))
			local state = Spec.ok(depart(prior, CANDIDATE, NOW + 2, nil, "depart.refresh"))
			is(#state.tickets, 2, state.tickets[1].userId, CANDIDATE + 1, prior.tickets[1].userId, CANDIDATE)
			is(prior.tickets[1].departedAtSec, NOW)
			equal(
				state.tickets[2],
				{ userId = CANDIDATE, departedAtSec = NOW + 2, expiresAtSec = NOW + 2 + Core.RECOVERY_TTL_SEC }
			)
		end)
		it("refuses recovery for a member blocked while away before the authority is consulted", function()
			local state, authority, calls = Spec.ok(depart(empty(), CANDIDATE, NOW)), auth(true)
			local result =
				recover(state, NOW + 100, "recover.1", std(NOW + 100, { blockedUserIds = { CANDIDATE } }), authority)
			is(Spec.reason(result), "blocked", #calls, 0, assert(result.state).tickets[1].userId, CANDIDATE)
		end)
		it("recovers a departed member through the authority and consumes the ticket exactly once", function()
			local state, authority, calls = Spec.ok(depart(empty(), CANDIDATE, NOW)), auth(true)
			local result = recover(state, NOW + 100, "recover.1", nil, authority)
			local record = Spec.ok(result)
			is(result.recoveredUserId, CANDIDATE, #calls, 1, calls[1].operation, "recover", #record.tickets, 0)
			is(Spec.reason(recover(record, NOW + 200, "recover.2")), "ticket_unknown")
		end)
		it("expires a recovery ticket at the exact recovery boundary", function()
			local state = Spec.ok(depart(empty(), CANDIDATE, NOW))
			equal(Spec.ok(recover(state, NOW + Core.RECOVERY_TTL_SEC - 1, "recover.last")).tickets, {})
			local authority, calls = auth(true)
			is(
				Spec.reason(recover(state, NOW + Core.RECOVERY_TTL_SEC, "recover.expired", nil, authority)),
				"ticket_unknown"
			)
			is(#calls, 0)
		end)
		it("refuses recovery for a user who is already a current member", function()
			local state, at, authority, calls = Spec.ok(depart(empty(), CANDIDATE, NOW)), NOW + 10, auth(true)
			local result = recover(
				state,
				at,
				"recover.member",
				admission({ relations(INVITER, at), relations(CANDIDATE, at) }, relations(CANDIDATE, at)),
				authority
			)
			is(Spec.reason(result), "already_member", #calls, 0)
		end)
		it("drops tickets of users blocked or denied since departure on reconciliation", function()
			local state, at = Spec.ok(depart(Spec.ok(depart(empty(), CANDIDATE, NOW)), 302, NOW + 1)), NOW + 10
			local event = { kind = "reconcile", eventId = "reconcile.1", expectedRevision = state.revision }
			local rows = { relations(INVITER, at), relations(MEMBER, at, { blockedUserIds = { CANDIDATE } }) }
			local record = Spec.ok(Core.transition(state, event, at, admission(rows, nil), okAuth()))
			is(#state.tickets, 2, #record.tickets, 1, record.tickets[1].userId, 302)
		end)
		it("never leaves a persisting ticket for a departing member the group has denied", function()
			local state = Spec.ok(
				depart(
					empty(),
					CANDIDATE,
					NOW,
					{ relations(INVITER, NOW), relations(MEMBER, NOW, { blockedUserIds = { CANDIDATE } }) }
				)
			)
			is(#state.tickets, 0, state.revision, 1)
		end)
		it("evicts the earliest-expiring ticket rather than refusing a departure when full", function()
			local state = empty()
			for i = 0, Core.MAX_TICKETS do
				state = Spec.ok(depart(state, 301 + i, NOW + i))
			end
			is(#state.tickets, Core.MAX_TICKETS, state.tickets[1].userId, 302)
			is(state.tickets[Core.MAX_TICKETS].userId, 301 + Core.MAX_TICKETS)
			for _, t in state.tickets do
				is(t.userId == 301, false)
			end
		end)
		it("refuses a platform read older than the one the ledger has already observed", function()
			local state, authority, calls = Spec.ok(depart(empty(), CANDIDATE, NOW)), auth(true)
			local event = { kind = "reconcile", eventId = "reconcile.regressed", expectedRevision = state.revision }
			local result = Core.transition(
				state,
				event,
				NOW + 5,
				admission({ relations(INVITER, NOW - 5), relations(MEMBER, NOW + 5) }, nil),
				authority
			)
			is(Spec.reason(result), "relations_regressed", #calls, 0)
		end)
		it("replays exact receipts without recovering anyone and rejects conflicts and stale revisions", function()
			local source, event =
				empty(), { kind = "depart", eventId = "depart.301", expectedRevision = 0, userId = CANDIDATE }
			local first = Spec.ok(Core.transition(source, event, NOW, std(), okAuth()))
			local replay = Core.transition(first, event, NOW, std(), okAuth())
			local rs = Spec.ok(replay)
			is(replay.replayed, true, replay.recoveredUserId, nil, rs.revision, 1, #rs.tickets, 1, #source.tickets, 0)
			local cEv, sEv = Spec.rawPatch(event, { userId = 302 }), Spec.rawPatch(event, { eventId = "depart.stale" })
			is(Spec.reason(Core.transition(first, cEv, NOW, std(NOW, nil, nil, 302), okAuth())), "receipt_conflict")
			is(Spec.reason(Core.transition(first, sEv, NOW, std(), okAuth())), "revision_conflict")
		end)
		it("refuses malformed state, events, and backward clocks before the authority is consulted", function()
			local state, authority, calls = Spec.ok(depart(empty(), CANDIDATE, NOW)), auth(true)
			local r0 = { kind = "reconcile", eventId = "e", expectedRevision = 0 }
			local rs = { kind = "reconcile", eventId = "e", expectedRevision = state.revision }
			local br = { kind = "browse", eventId = "e", expectedRevision = state.revision }
			local dep = { kind = "depart", eventId = "e", expectedRevision = state.revision, userId = CANDIDATE }
			is(Spec.reason(Core.transition({ schemaVersion = 2 }, r0, NOW, std(), authority)), "invalid_state")
			is(Spec.reason(Core.transition(state, br, NOW, std(), authority)), "invalid_event")
			is(Spec.reason(Core.transition(state, rs, NOW - 1, std(NOW - 1), authority)), "invalid_clock")
			is(
				Spec.reason(
					Core.transition(
						state,
						dep,
						NOW,
						admission({ relations(INVITER, NOW) }, relations(302, NOW)),
						authority
					)
				),
				"relations_conflict"
			)
			is(#calls, 0)
		end)
		it("rejects malformed tickets and returns deeply fresh frozen projections", function()
			local state = Spec.ok(depart(empty(), CANDIDATE, NOW))
			local m1, m2, m3 = copyState(state), copyState(state), copyState(state)
			m1.tickets[1].expiresAtSec += 1
			m2.tickets[2] = table.clone(m2.tickets[1])
			m3.tickets[1].departedAtSec = state.lastClockSec + 1
			m3.tickets[1].expiresAtSec = state.lastClockSec + 1 + Core.RECOVERY_TTL_SEC
			for _, bad in { m1, m2, m3 } do
				is((Core.projectState(bad)), nil)
			end
			local a, b = assert(Core.projectState(state)), assert(Core.projectState(state))
			is(a == b, false, a.tickets == b.tickets, false, a.tickets[1] == b.tickets[1], false)
			is(Spec.deepFrozen(a), true)
			equal((Core.projectRelations(relations(INVITER, NOW), NOW)), relations(INVITER, NOW))
			is((Core.projectRelations(relations(INVITER, NOW - 100), NOW)), nil)
		end)
	end)
	it("refuses nonnumeric roster entries without throwing", function()
		is(Core.visibleRoster(relations(INVITER, NOW), { "invalid" }, NOW), nil)
	end)
	it("uses configured recovery, projection, roster and relation freshness bounds", function()
		local source = Spec.ok(depart(empty(), CANDIDATE, NOW))
		local function config(k: string, v: number): Module.Config
			local c = table.clone(settings)
			if k == "maxTickets" then
				c.maxTickets = v
			elseif k == "maxRevision" then
				c.maxRevision = v
			elseif k == "maxTime" then
				c.maxTime = v
			elseif k == "maxId" then
				c.maxId = v
			elseif k == "maxFingerprint" then
				c.maxFingerprint = v
			elseif k == "recoveryTtlSec" then
				c.recoveryTtlSec = v
			elseif k == "maxRoster" then
				c.maxRoster = v
			else
				c.relationsMaxAgeSec = v
			end
			return c
		end
		local limits: { [string]: number } =
			{ maxTickets = 0, maxRevision = 0, maxTime = NOW - 1, maxId = 1, maxFingerprint = 1, recoveryTtlSec = 1 }
		for k, v in limits do
			is(Module.group(config(k, v)).projectState(source), nil)
		end
		is(Module.group(config("maxRoster", 1)).admit(std(), request(), NOW, okAuth()).reason, "invalid_relations")
		is(
			Module.group(config("relationsMaxAgeSec", 0)).admit(std(NOW - 1), request(), NOW, okAuth()).reason,
			"relations_stale"
		)
	end)
	it("judges an invited user by their own relations alone, in the order of a full admission", function()
		local function own(el: boolean?, b: { number }?, d: { number }?, o: { number }?): Module.Relations
			local r = Social.relations(2, 10, b, el)
			r.moderationDeniedUserIds, r.optedOutUserIds = d or {}, o or {}
			return r
		end
		local allowed = Module.subjectAllows(own(), 2, { 1, 4 })
		equal(allowed, { ok = true })
		is(table.isfrozen(allowed), true)
		equal(Module.subjectAllows(own(true, { 7 }, { 8 }, { 9 }), 2, { 1, 4 }), { ok = true })
		local cases: { { r: Module.Relations, t: number, m: { number }, why: string } } = {
			{ r = own(), t = 3, m = { 1 }, why = "relations_conflict" },
			{ r = own(false), t = 2, m = {}, why = "moderation_denied" },
			{ r = own(false, { 4 }, nil, { 1 }), t = 2, m = { 1, 4 }, why = "blocked" },
			{ r = own(true, nil, { 4 }, { 1 }), t = 2, m = { 1, 4 }, why = "moderation_denied" },
			{ r = own(true, nil, nil, { 1 }), t = 2, m = { 1, 4 }, why = "privacy_denied" },
		}
		for _, c in cases do
			equal(Module.subjectAllows(c.r, c.t, c.m), { ok = false, reason = c.why })
		end
	end)
end
