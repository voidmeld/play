--!strict
local Bdd = require("@verify/src/bdd")
local Hearth = require("./hearth")
local Module = require("./hearth-host")
local Verify = require("@verify/src/core")

type Context = { id: string }
type Record = { travel: unknown, faction: string, token: boolean }
type World = {
	zone: string,
	clock: number,
	position: Module.Point?,
	alive: boolean,
	inCombat: boolean,
	restriction: string?,
	saves: boolean,
	failDepart: boolean,
	placed: { string },
	departed: { string },
	notices: { string },
	context: Context,
	record: Record,
}

local rules = Hearth.hearth({
	cooldownSec = 600,
	bindRange = 12,
	homeZones = { red = "home" },
	destinations = {
		home = { { npcId = "keeper", name = "Gate" } },
		away = { { npcId = "other", name = "Far" } },
	},
})

local function world(): World
	local context = { id = "c1" }
	return {
		zone = "home",
		clock = 1000,
		position = { x = 0, y = 0, z = 4 },
		alive = true,
		inCombat = false,
		restriction = nil,
		saves = true,
		failDepart = false,
		placed = {},
		departed = {},
		notices = {},
		context = context,
		record = { travel = nil, faction = "red", token = true },
	}
end

local function host(w: World): Module.Host<string, number>
	return Module.new({
		rules = rules,
		present = function(subject: string): boolean
			return subject == "p1"
		end,
		context = function(): Context?
			return w.context
		end,
		record = function(): Record?
			return w.record
		end,
		body = function(): string?
			return "body"
		end,
		admit = function(record: Record): string?
			return if record.token then nil else "item_missing"
		end,
		travel = function(record: Record): unknown
			return record.travel
		end,
		withTravel = function(record: Record, travel: unknown): Record
			return { travel = travel, faction = record.faction, token = record.token }
		end,
		faction = function(record: Record): unknown
			return record.faction
		end,
		update = function(_context: Context, change: (Record) -> Record)
			w.record = change(w.record)
		end,
		save = function(): boolean
			return w.saves
		end,
		zoneId = function(): string
			return w.zone
		end,
		observe = function(): Module.Observation?
			return { position = w.position, alive = w.alive, inCombat = w.inCombat }
		end,
		restriction = function(): string?
			return w.restriction
		end,
		departsFrom = function(zoneId: string): boolean
			return zoneId == "front"
		end,
		anchor = function(zoneId: string, npcId: string): Module.Anchor<string>?
			return if zoneId == "home" and npcId == "keeper"
				then { position = { x = 0, y = 0, z = 0 }, frame = "gate" }
				else nil
		end,
		place = function(body: string, frame: string)
			table.insert(w.placed, body .. "@" .. frame)
		end,
		depart = function(subject: string, zoneId: string): boolean
			if w.failDepart then
				error("router down")
			end
			table.insert(w.departed, subject .. ">" .. zoneId)
			return true
		end,
		clock = function(): number
			return w.clock
		end,
		resumes = function(departed: Context, current: Context, fence: number): boolean
			return departed.id == current.id and fence >= 1
		end,
		notify = function(_subject: string, accepted: boolean, reason: string, remaining: number)
			table.insert(
				w.notices,
				(if accepted then "ok:" else "no:") .. reason .. ":" .. tostring(math.floor(remaining))
			)
		end,
	})
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("bind and hearth host", function()
		it("binds at a home keeper within reach and saves the bind", function()
			local w = world()
			local h = host(w)
			expect(table.pack(h.bind("p1", "keeper"))):toEqual({ n = 2, true, "bound" })
			expect(h.status("p1")):toEqual({
				bindName = "Gate",
				bindZoneId = "home",
				hearthReadyAt = 0,
				returning = false,
			})
			expect(table.pack(h.bind("p1", "keeper"))):toEqual({ n = 2, true, "already_bound" })
			expect(w.notices[1]):toBe("ok:bound:0")
		end)

		it("refuses binds away from home, out of reach, without a token or for an absent subject", function()
			local w = world()
			local h = host(w)
			expect(select(2, h.bind("p2", "keeper"))):toBe("player_absent")
			w.position = { x = 0, y = 0, z = 20 }
			expect(select(2, h.bind("p1", "keeper"))):toBe("out_of_reach")
			w.position = nil
			expect(select(2, h.bind("p1", "keeper"))):toBe("anchor_unavailable")
			w.position = { x = 0, y = 0, z = 1 }
			w.zone = "away"
			expect(select(2, h.bind("p1", "other"))):toBe("destination_invalid")
			w.zone = "home"
			w.record.token = false
			expect(select(2, h.bind("p1", "keeper"))):toBe("item_missing")
		end)

		it("rolls the bind back when the save fails", function()
			local w = world()
			local h = host(w)
			w.saves = false
			expect(select(2, h.bind("p1", "keeper"))):toBe("persistence_unavailable")
			expect(w.record.travel):toBeNil()
		end)

		it("returns home in place, starts the cooldown and clears the pending return", function()
			local w = world()
			local h = host(w)
			h.bind("p1", "keeper")
			expect(table.pack(h.hearth("p1"))):toEqual({ n = 2, true, "arrived" })
			expect(w.placed):toEqual({ "body@gate" })
			local after = h.status("p1")
			expect(after.hearthReadyAt):toBe(1600)
			expect(after.returning):toBe(false)
			w.clock = 1100
			expect(select(2, h.hearth("p1"))):toBe("cooldown")
			expect(w.notices[#w.notices]):toBe("no:cooldown:500")
		end)

		it("refuses in order of observation, host restriction, life, combat, bind and departure zone", function()
			local w = world()
			local h = host(w)
			expect(select(2, h.hearth("p1"))):toBe("bind_missing")
			h.bind("p1", "keeper")
			w.restriction = "instance_exit_required"
			w.alive = false
			expect(select(2, h.hearth("p1"))):toBe("instance_exit_required")
			w.restriction = nil
			expect(select(2, h.hearth("p1"))):toBe("not_alive")
			w.alive = true
			w.inCombat = true
			expect(select(2, h.hearth("p1"))):toBe("in_combat")
			w.inCombat = false
			w.zone = "away"
			expect(select(2, h.hearth("p1"))):toBe("destination_unavailable")
		end)

		it("departs from an allowed zone and finishes the return on arrival", function()
			local w = world()
			local h = host(w)
			h.bind("p1", "keeper")
			w.zone = "front"
			expect(table.pack(h.hearth("p1"))):toEqual({ n = 2, true, "departing" })
			expect(w.departed):toEqual({ "p1>home" })
			expect(h.status("p1").returning):toBe(true)
			expect(select(2, h.hearth("p1"))):toBe("return_pending")
			w.zone = "home"
			expect(table.pack(h.resume("p1"))):toEqual({ n = 2, true, "arrived" })
			expect(h.status("p1").returning):toBe(false)
		end)

		it("restores the pre-departure travel only for a resuming lease", function()
			local w = world()
			local h = host(w)
			h.bind("p1", "keeper")
			w.zone = "front"
			h.hearth("p1")
			h.recover("p1", 0)
			expect(h.status("p1").returning):toBe(true)
			h.recover("p1", 2)
			expect(h.status("p1")):toEqual({
				bindName = "Gate",
				bindZoneId = "home",
				hearthReadyAt = 0,
				returning = false,
			})
		end)

		it("reports a failing host operation as a failed request and frees the subject", function()
			local w = world()
			w.failDepart = true
			local h = host(w)
			h.bind("p1", "keeper")
			w.zone = "front"
			expect(select(2, h.hearth("p1"))):toBe("request_failed")
			expect(w.notices[#w.notices]):toBe("no:request_failed:600")
			w.failDepart = false
			expect(select(2, h.resume("p1"))):toBe("departing")
		end)

		it("debounces repeated requests per subject", function()
			local accepts = Module.debounce(0.2)
			expect(accepts("a", 1)):toBe(true)
			expect(accepts("a", 1.1)):toBe(false)
			expect(accepts("b", 1.1)):toBe(true)
			expect(accepts("a", 1.3)):toBe(true)
		end)
	end)
end
