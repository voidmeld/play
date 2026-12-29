--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./fellowship")
local Shape = require("./shape")
local Social = require("../../../tools/fixtures/social")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	local settings, SLOT = Social.fellowship, "woodland.guild_banner.village_courtyard"
	local Core = Module.fellowship(settings)
	local is = Spec.is
	local equal = Spec.equal
	local function request(p: { [string]: unknown }?)
		local b: Shape.Raw = { fellowshipId = "fellowship:group_a", nameId = "group_a", realmId = "realm_a" }
		b.homeSlotId, b.stewardUserId, b.stewardName = SLOT, 11, "Alden"
		return if p == nil then b else Spec.rawPatch(b, p)
	end
	local function created(): Module.State
		return Spec.ok(Core.create(request(), 100))
	end
	local function invite(s: Module.State, t: number, at: number, a: number?, r: string?, id: string?, rev: number?)
		local e: Shape.Raw = { kind = "invite", eventId = id or ("invite:" .. t), expectedRevision = rev or s.revision }
		e.actorUserId, e.targetUserId, e.targetRealmId = a or 11, t, r or "realm_a"
		return Core.transition(s, e, at)
	end
	local function accept(s: Module.State, a: number, at: number, name: string?)
		local e: Shape.Raw = { kind = "accept", eventId = "accept:" .. a, expectedRevision = s.revision }
		e.actorUserId, e.actorRealmId, e.actorName = a, "realm_a", name or ("Member" .. a)
		return Core.transition(s, e, at)
	end
	local function event(
		s: Module.State,
		k: string,
		a: number,
		t: number?,
		at: number,
		rev: number?,
		core: typeof(Core)?
	)
		local e: Shape.Raw =
			{ kind = k, eventId = `{k}:{a}:{t}:{s.revision}:{at}`, expectedRevision = rev or s.revision }
		e.actorUserId, e.targetUserId = a, t
		return (core or Core).transition(s, e, at)
	end
	local function roster(): Module.State
		local s, at = created(), 200
		for _, u in { 12, 13, 14 } do
			s, at = Spec.ok(accept(Spec.ok(invite(s, u, at)), u, at + 1)), at + 2
		end
		return s
	end
	local function creed(a: number, s: Module.State, p: { string } | string, pace: string, w: string)
		local e: Shape.Raw = { kind = "creed", eventId = `creed:{a}:{s.revision}`, expectedRevision = s.revision }
		e.actorUserId, e.pursuits, e.pace, e.welcome = a, p, pace, w
		return Core.transition(s, e, 400)
	end

	describe("FellowshipCore fixed identity and invitation lifecycle", function()
		it("rejects an invalid scalar before reading nested records", function()
			local guard = setmetatable({}, {
				__iter = function(): never
					error("nested records must not be read after an invalid scalar")
				end,
			})
			is(Core.projectState(Spec.rawPatch(created(), { schemaVersion = false, members = guard })), nil)
		end)
		it("creates only a fixed-vocabulary same-realm identity", function()
			is(created().nameId, "group_a")
			is(Core.create(request({ fellowshipId = "f", nameId = "Player wrote this" }), 1).reason, "invalid_request")
		end)
		it("invites, accepts, declines, and expires without admitting a stale claim", function()
			local joined = Spec.ok(accept(Spec.ok(invite(created(), 22, 101)), 22, 102))
			local declined = Spec.ok(event(Spec.ok(invite(joined, 33, 103)), "decline", 33, nil, 104))
			is(#joined.members, 2, #declined.invites, 0)
			is(Spec.reason(accept(Spec.ok(invite(declined, 44, 105)), 44, 105 + Core.INVITE_TTL_SEC)), "invite_unknown")
		end)
		it("fails closed on cross-realm and forged steward claims", function()
			local s = created()
			is(invite(s, 22, 101, 11, "realm_b", "cross", 0).reason, "realm_mismatch")
			is(invite(s, 22, 101, 99, "realm_a", "forged", 0).reason, "forged_membership")
		end)
	end)
	describe("FellowshipCore home memory and remembered names", function()
		it("founds the charter at its home banner slot and remembers the founding second", function()
			local s = created()
			is(s.homeSlotId, SLOT, s.foundedAtSec, 100, s.members[1].name, "Alden")
		end)
		it("refuses a charter without a home slot or a founder name", function()
			for _, f in { "homeSlotId", "stewardName" } do
				is(Core.create(request({ fellowshipId = "f", [f] = "" }), 1).reason, "invalid_request")
			end
		end)
		it("records the accepting member's own name and keeps home and founding through projection", function()
			local p = assert(Core.projectState(Spec.ok(accept(Spec.ok(invite(created(), 22, 101)), 22, 102))))
			is(p.members[2].name, "Member22", p.homeSlotId, SLOT, p.foundedAtSec, 100)
		end)
		it("refuses an accept that carries no member name", function()
			is(Spec.reason(accept(Spec.ok(invite(created(), 22, 101)), 22, 102, "")), "invalid_event")
		end)
	end)
	describe("FellowshipCore durable membership recovery", function()
		it("keeps membership through projection and recovers stewardship when the steward leaves", function()
			local p = assert(Core.projectState(Spec.ok(accept(Spec.ok(invite(created(), 22, 101)), 22, 102))))
			is(p.members[2].userId, 22, Spec.ok(event(p, "leave", 11, nil, 103)).stewardUserId, 22)
		end)
		it("replays an exact event idempotently and rejects a conflicting forgery", function()
			local first = Spec.ok(invite(created(), 22, 101))
			local replay = invite(first, 22, 102, 11, "realm_a", "invite:22", 0)
			is(replay.ok, true, replay.replayed, true)
			is(invite(first, 23, 102, 11, "realm_a", "invite:22", 0).reason, "receipt_conflict")
		end)
		it("contains no gameplay, reward, quest, loot, or rally priority field", function()
			local raw = assert(Shape.raw(created()))
			for _, f in { "stats", "power", "loot", "questCredit", "rallyPriority", "bank", "perks" } do
				is(raw[f], nil)
			end
		end)
	end)
	describe("FellowshipCore ranks and stewardship", function()
		it("lets the steward appoint officers who may invite and remove ordinary members only", function()
			local s = roster()
			is(event(s, "promote", 12, 13, 300).reason, "forged_membership")
			s = Spec.ok(event(Spec.ok(event(s, "promote", 11, 12, 300)), "promote", 11, 13, 300))
			is(event(s, "promote", 11, 12, 300).reason, "already_officer")
			is(invite(s, 30, 310, 12, "realm_a", "officer-invite").ok, true)
			is(event(s, "remove", 12, 13, 310).reason, "target_invalid")
			is(event(s, "remove", 12, 11, 310).reason, "target_invalid")
			is(event(s, "transfer", 12, 14, 310).reason, "forged_membership")
			is(#Spec.ok(event(s, "remove", 12, 14, 310)).members, 3)
			local d = Spec.ok(event(s, "demote", 11, 13, 320))
			is(event(d, "demote", 11, 13, 330).reason, "not_officer")
			is(event(d, "remove", 13, 14, 330).reason, "forged_membership")
		end)
		it("hands stewardship to an officer first when the steward leaves and drops the leaver's rank", function()
			local s = Spec.ok(event(roster(), "promote", 11, 13, 300))
			local left = Spec.ok(event(s, "leave", 11, nil, 400))
			local offLeft = Spec.ok(event(Spec.ok(event(s, "promote", 11, 12, 310)), "leave", 12, nil, 320))
			is(left.stewardUserId, 13, #left.officers, 0, #offLeft.officers, 1, offLeft.officers[1], 13)
		end)
		it("lets an officer claim stewardship only after thirty days of absence and records the audit", function()
			local s, day = Spec.ok(event(roster(), "promote", 11, 12, 300)), 24 * 60 * 60
			is(event(s, "claim", 12, nil, 300 + 29 * day).reason, "steward_present")
			is(event(s, "claim", 13, nil, 300 + 31 * day).reason, "forged_membership")
			local pres = Spec.ok(event(s, "seen", 11, nil, 300 + 20 * day))
			is(event(pres, "claim", 12, nil, 300 + 40 * day).reason, "steward_present")
			local cl = Spec.ok(event(pres, "claim", 12, nil, 300 + 51 * day))
			is(cl.stewardUserId, 12, #cl.officers, 0)
			is(event(pres, "claim", 12, nil, 300 + 52 * day, pres.revision - 1).reason, "revision_conflict")
			equal(cl.audit[1], { kind = "claim", userId = 12, fromUserId = 11, atSec = 300 + 51 * day })
		end)
		it("holds three hundred members", function()
			is(Core.MAX_MEMBERS, 300)
			local s = created()
			for u = 100, 398 do
				s = Spec.ok(accept(Spec.ok(invite(s, u, 1000, 11, "realm_a", "i" .. u)), u, 1000))
			end
			is(#s.members, 300)
		end)
	end)
	describe("FellowshipCore creed", function()
		it("stores fixed ids set by the steward or an officer and nothing else", function()
			local s = created()
			for _, u in { 12, 13 } do
				s = Spec.ok(accept(Spec.ok(invite(s, u, 200 + u)), u, 201 + u))
			end
			is((next(assert(Shape.raw(s.creed)))), nil)
			s = Spec.ok(event(s, "promote", 11, 12, 300))
			is(creed(13, s, { "dungeons" }, "steady", "all_levels").reason, "forged_membership")
			local set = Spec.ok(creed(12, s, { "realm_war", "dungeons" }, "dedicated", "experienced"))
			equal(set.creed, { pursuits = { "dungeons", "realm_war" }, pace = "dedicated", welcome = "experienced" })
			local again = Spec.ok(creed(11, set, { "crafting_trade" }, "easygoing", "new_players"))
			is(again.creed.pace, "easygoing", Core.projectState(again) ~= nil, true)
		end)
		it("refuses unknown, duplicate, empty, oversized and free-text creeds without a write", function()
			local s = created()
			local function bad(p: { string } | string, pace: string, w: string)
				is(creed(11, s, p, pace, w).reason, "creed_invalid")
			end
			bad({ "dungeons" }, "steady", "Anyone is welcome")
			bad({ "dungeons" }, "fast", "all_levels")
			bad({ "Dungeons" }, "steady", "all_levels")
			bad({ "dungeons", "dungeons" }, "steady", "all_levels")
			bad({}, "steady", "all_levels")
			bad({ "dungeons", "exploration", "realm_war", "crafting_trade" }, "steady", "all_levels")
			bad("dungeons", "steady", "all_levels")
			local c1 = { pursuits = { "free text" }, pace = "steady", welcome = "all_levels" }
			local c2 = { pursuits = { "dungeons" }, pace = "steady", welcome = "all_levels", motd = "hi" }
			is((Core.projectState(Spec.rawPatch(s, { creed = c1 }))), nil)
			is((Core.projectState(Spec.rawPatch(s, { creed = c2 }))), nil)
		end)
		it("refuses both prior fellowship shapes without upgrading them", function()
			for _, v in { 2, 3 } do
				local p: { [string]: unknown } = { schemaVersion = v, creed = Spec.NIL }
				if v == 2 then
					p.officers, p.stewardSeenAtSec, p.audit = Spec.NIL, Spec.NIL, Spec.NIL
				end
				is((Core.projectState(table.freeze(Spec.rawPatch(created(), p)))), nil)
			end
		end)
		it("refuses missing and non-table creeds without throwing", function()
			local bad: { unknown } = { false, 7, "creed", function() end, Spec.NIL }
			for _, c in bad do
				is((Core.projectState(Spec.rawPatch(created(), { creed = c }))), nil)
			end
		end)
	end)
	it("uses configured membership, invitation, identity, receipt and creed limits", function()
		local source = Spec.ok(invite(created(), 22, 101))
		local function config(k: string, v: number): Module.Config
			local c = table.clone(settings)
			if k == "maxMembers" then
				c.maxMembers = v
			elseif k == "maxInvites" then
				c.maxInvites = v
			elseif k == "maxReceipts" then
				c.maxReceipts = v
			elseif k == "maxTime" then
				c.maxTime = v
			elseif k == "maxNameLength" then
				c.maxNameLength = v
			elseif k == "maxId" then
				c.maxId = v
			elseif k == "maxRevision" then
				c.maxRevision = v
			else
				c.maxFingerprint = v
			end
			return c
		end
		local limits: { [string]: number } = {
			maxMembers = 0,
			maxInvites = 0,
			maxReceipts = 0,
			maxTime = 0,
			maxNameLength = 1,
			maxId = 1,
			maxRevision = 0,
			maxFingerprint = 1,
		}
		for k, v in limits do
			is(Module.fellowship(config(k, v)).projectState(source), nil)
		end
		local c = table.clone(settings)
		c.inviteTtlSec = 2
		local short: Shape.Raw = { kind = "invite", eventId = "short", expectedRevision = 0 }
		short.actorUserId, short.targetUserId, short.targetRealmId = 11, 22, "realm_a"
		is(Spec.ok(Module.fellowship(c).transition(created(), short, 101)).invites[1].expiresAtSec, 103)
		c.maxPursuits = 1
		is(Module.fellowship(c).validCreed({ "dungeons", "realm_war" }, "steady", "all_levels"), nil)
		c.pursuits, c.paces, c.welcomes = { travel = true }, { relaxed = true }, { everyone = true }
		is(Module.fellowship(c).validCreed({ "travel" }, "relaxed", "everyone") ~= nil, true)
		c = table.clone(settings)
		c.requiredFounders = 2
		local form = {
			fellowshipId = "ab",
			nameId = "group_a",
			realmId = "realm_a",
			homeSlotId = "h",
			founders = { { userId = 1, name = "One" }, { userId = 2, name = "Two" } },
		}
		is(Module.fellowship(c).createFromFormation(form, 0).ok, true)
	end)
	it("uses configured officer, succession and audit bounds", function()
		local s, c = Spec.ok(event(roster(), "promote", 11, 12, 300)), table.clone(settings)
		c.maxOfficers, c.stewardAbsenceSec, c.maxAudit = 1, 1, 1
		local core = Module.fellowship(c)
		is(event(s, "promote", 11, 13, 300, nil, core).reason, "officers_full")
		s = Spec.ok(event(s, "claim", 12, nil, 301, nil, core))
		local nextS =
			Spec.ok(event(Spec.ok(event(s, "promote", 12, 13, 302, nil, core)), "claim", 13, nil, 303, nil, core))
		is(s.stewardUserId, 12, #nextS.audit, 1, nextS.audit[1].userId, 13)
	end)
	it(
		"copies the configured realms, names and creed choices, so a later edit of the supplied tables changes nothing",
		function()
			local c = table.clone(settings)
			c.realms, c.nameIds = { realm_a = true }, { group_a = true }
			c.pursuits, c.paces, c.welcomes = { dungeons = true }, { steady = true }, { all_levels = true }
			local copied = Module.fellowship(c)
			local sets: { { src: { [string]: boolean }, dst: { [string]: boolean }, keep: string, add: string } } = {
				{ src = c.realms, dst = copied.REALMS, keep = "realm_a", add = "realm_b" },
				{ src = c.nameIds, dst = copied.NAME_IDS, keep = "group_a", add = "group_b" },
				{ src = c.pursuits, dst = copied.PURSUITS, keep = "dungeons", add = "questing" },
				{ src = c.paces, dst = copied.PACES, keep = "steady", add = "dedicated" },
				{ src = c.welcomes, dst = copied.WELCOMES, keep = "all_levels", add = "experienced" },
			}
			for _, x in sets do
				is(table.isfrozen(x.src), false, table.isfrozen(x.dst), true)
				x.src[x.add], x.src[x.keep] = true, nil
				equal(x.dst, { [x.keep] = true })
			end
			local function found(n: string, r: string)
				return copied.create(
					request({ fellowshipId = "fellowship:" .. n, nameId = n, realmId = r, homeSlotId = "slot" }),
					100
				)
			end
			is(found("group_a", "realm_a").ok, true, found("group_b", "realm_a").reason, "invalid_request")
			is(found("group_a", "realm_b").reason, "invalid_request")
			equal(
				copied.validCreed({ "dungeons" }, "steady", "all_levels"),
				{ pursuits = { "dungeons" }, pace = "steady", welcome = "all_levels" }
			)
			is(copied.validCreed({ "questing" }, "steady", "all_levels"), nil)
			is(copied.validCreed({ "dungeons" }, "dedicated", "all_levels"), nil)
			is(copied.validCreed({ "dungeons" }, "steady", "experienced"), nil)
		end
	)
end
