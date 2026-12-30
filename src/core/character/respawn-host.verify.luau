--!strict
local Bdd = require("@verify/src/bdd")
local Engine = require("../../../tools/fixtures/engine")
local Ports = require("../../../tools/fixtures/ports")
local Respawn = require("./respawn-host")
local Sessions = require("../../roblox/profile-sessions")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local yes, no, noop = Ports.always(true), Ports.always(false), function() end
local equal = Spec.equal
local function rd<T>(m: { [string]: T }, k: string): () -> T
	return function(): T
		return m[k]
	end
end
local function okSpawn(): (unknown, string?, string?)
	return true, nil, "destination"
end
local function complete(sp: () -> (unknown, string?, string?), ok: (() -> boolean)?, result: ((string?) -> ())?)
	return Respawn.completeSpawn(sp, ok or yes, yes, noop, result or noop)
end
local function child(o: Sessions.Owner)
	return o.createChild()
end
local function disp(o: Sessions.Owner)
	o.dispose()
end
local function own(o: Sessions.Owner, fn: () -> ())
	o.own(fn)
end
local function fail(_: number, r: unknown): ()
	error(r)
end
local function nextP(_: boolean?, alive: boolean, prior: number?, now: number)
	return if alive then nil else prior or now
end
local function fixture()
	local clock, root = Engine.clock(), Engine.owner()
	local f: { [string]: boolean } =
		{ saved = true, auto = true, ready = false, pending = false, kill = false, hum = true }
	local s: { [string]: string }, v, prepared: { string } =
		{ ctx = "one", char = "old" }, { respawns = 0, deaths = 0 }, {}
	local cb: { o: ((Respawn.Observation<string>) -> ())?, c: ((string?) -> ())?, w: (() -> ())? } = {}
	local observed: Respawn.Observation<string> = {
		characterPresent = true,
		engineCharacter = "old",
		liveBody = true,
		actorPresent = true,
		alive = true,
		hp = 100,
		zoneId = "zone-a",
	}
	local life = Respawn.create({
		owner = root,
		child = child,
		dispose = disp,
		own = own,
		clock = clock.clock,
		schedule = clock.schedule,
		spawn = function(fn: () -> ())
			return clock.schedule(0, fn)
		end,
		pollSec = 1,
		observe = function(o: Sessions.Owner, _: number, fn: (Respawn.Observation<string>) -> ())
			cb.o = fn
			o.own(function()
				cb.o = nil
			end)
			fn(observed)
		end,
		sample = Ports.always(observed),
		stamp = yes,
		record = noop,
		error = fail,
		characterChanged = noop,
		rememberBody = noop,
		nextPending = nextP,
		recordDeath = noop,
		onCancel = noop,
		onUntrack = noop,
		canSchedule = function()
			return f.saved and not f.ready
		end,
		delaySec = Ports.always(5),
		automatic = rd(f, "auto"),
		respawn = function()
			v.respawns += 1
			return true
		end,
		ready = function()
			f.ready = true
		end,
		isNative = yes,
		currentCharacter = rd(s, "char"),
		observeCharacter = function(o: Sessions.Owner, _: number, fn: (string?) -> ())
			cb.c = fn
			o.own(function()
				cb.c = nil
			end)
		end,
		findHumanoid = function(c: string): string?
			return if f.hum then c .. "-body" else nil
		end,
		waitHumanoid = function(c: string): string?
			if cb.w then
				cb.w()
			end
			return c .. "-body"
		end,
		prepareHumanoid = function(h: string)
			table.insert(prepared, h)
		end,
		observeDeath = noop,
		isDead = no,
		engineDeath = function()
			v.deaths += 1
			if f.kill then
				observed.alive, observed.hp = false, 0
			end
		end,
		context = rd(s, "ctx"),
		present = yes,
		refreshPending = function(_: number, p: boolean)
			f.pending = p
		end,
	})
	return f, s, v, prepared, life, observed, clock.advance, cb
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	describe("Cancellable character lifecycle", function()
		it("uses authoritative death state after a previously live body disappears", function()
			local f, _, v, _, life, observed, _, cb = fixture()
			f.kill = true
			life.track(1)
			observed.liveBody = false
			assert(cb.o)(table.clone(observed))
			equal(v.deaths, 1, life.pendingAt[1], 0)
			life.dispose()
		end)
		it("does not restore a missing body or one lost during the final validity check", function()
			for _, drop in { false, true } do
				local checks, restores = 0, 0
				local function valid()
					checks += 1
					return drop and checks == 1
				end
				local function result()
					restores += 1
				end
				equal((complete(okSpawn, valid, result)), false, restores, 0)
			end
		end)
		it("retains the acknowledged destination and does not respawn after restoration refuses", function()
			local attempts, restores = 0, 0
			local function sp(): (unknown, string?, string?)
				attempts += 1
				return true, nil, "destination"
			end
			local function result(d: string?): ()
				restores += 1
				equal(d, "destination")
				error("placement_refused", 0)
			end
			local ok, why = complete(sp, nil, result)
			equal(ok, false, string.find(why or "", "placement_refused", 1, true) ~= nil, true, attempts, 1)
			equal(restores, 1)
		end)
		it("keeps recovery state without an engine body and cancels it when character state leaves", function()
			local _, _, v, _, life, observed, advance, cb = fixture()
			observed.engineCharacter, observed.liveBody, observed.alive, observed.hp = nil, false, false, 0
			life.track(1)
			equal(life.pendingAt[1], 0)
			life.schedulePending(1)
			observed.characterPresent = false
			assert(cb.o)(observed)
			advance(20)
			equal(life.pendingAt[1], nil, v.respawns, 0)
			life.dispose()
		end)
		it("waits for recovery persistence and cancels delayed return on departure", function()
			local f, _, v, _, life, observed, advance, cb = fixture()
			life.track(1)
			f.saved, observed.alive, observed.hp = false, false, 0
			assert(cb.o)(observed)
			life.schedulePending(1)
			advance(6)
			equal(v.respawns, 0)
			f.saved = true
			life.schedulePending(1)
			life.untrack(1)
			advance(20)
			equal(v.respawns, 0, life.pendingAt[1], nil, cb.o, nil)
		end)
		it("honors explicit recovery and invalidates a pending timer when the actor becomes alive", function()
			local f, _, v, _, life, observed, advance, cb = fixture()
			f.auto = false
			life.track(1)
			observed.alive, observed.hp = false, 0
			assert(cb.o)(observed)
			life.schedulePending(1)
			advance(5)
			equal(f.ready, true, v.respawns, 0)
			observed.alive, observed.hp = true, 100
			assert(cb.o)(observed)
			advance(20)
			equal(life.pendingAt[1], nil, v.respawns, 0)
			life.dispose()
		end)
		it("does not bind a humanoid returned after a character replacement", function()
			local f, s, _, prepared, life, _, advance, cb = fixture()
			f.hum = false
			life.track(1)
			cb.w = function()
				f.hum, s.char = true, "new"
				assert(cb.c)("new")
			end
			advance(0)
			equal(prepared, { "new-body" })
			life.dispose()
		end)
		it("refuses actor restoration after profile context changes during spawn", function()
			local _, s, _, _, life = fixture()
			local restores = 0
			life.track(1)
			local function sp(cur: () -> boolean): (unknown, string?, string?)
				equal(cur(), true)
				s.ctx = "two"
				return true, nil, "destination"
			end
			local function result()
				restores += 1
			end
			equal(life.refresh(1, sp, yes, noop, result), false, restores, 0, life.refreshes[1], nil)
			life.dispose()
		end)
		it("retries failed spawns and restores only one valid acknowledged destination", function()
			local attempts, restores = 0, 0
			local function sp(): (unknown, string?, string?)
				attempts += 1
				return attempts == 3, nil, if attempts == 3 then "destination" else nil
			end
			local function result(d: string?): ()
				equal(d, "destination")
				restores += 1
			end
			equal((complete(sp, nil, result)), true, attempts, 3, restores, 1)
		end)
		it("keeps the replacement request active when an older spawn returns late", function()
			local f, _, _, _, life = fixture()
			local restored = 0
			life.track(1)
			local function sp(): (unknown, string?, string?)
				coroutine.yield()
				return true, nil, "destination"
			end
			local function result()
				restored += 1
			end
			local function op()
				return life.refresh(1, sp, yes, noop, result)
			end
			local a, b = coroutine.create(op), coroutine.create(op)
			equal((coroutine.resume(a)), true, (coroutine.resume(b)), true)
			local ran, acc = coroutine.resume(a)
			equal(ran, true, acc, false, f.pending, true, life.refreshes[1] ~= nil, true)
			local done, ok = coroutine.resume(b)
			equal(done, true, ok, true, restored, 1, f.pending, false)
			life.dispose()
		end)
	end)
	it("returns a frozen respawn host", function()
		local _, _, _, _, life = fixture()
		equal(table.isfrozen(life), true)
	end)
end
