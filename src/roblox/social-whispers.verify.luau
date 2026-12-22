--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Whispers = require("./social-whispers")

type Rig = {
	service: Whispers.Service,
	realms: { [number]: string },
	names: { [number]: string },
	opened: { { number } },
	closed: { string },
	pairs: { { number } },
	control: { refusal: string?, refuse: boolean, fail: boolean, failClose: { [string]: boolean } },
}

local function rig(withoutOpen: boolean?, withoutClose: boolean?): Rig
	local realms: { [number]: string } = { [1] = "realm_a", [2] = "realm_a", [3] = "realm_a", [4] = "realm_b" }
	local names: { [number]: string } = { [1] = "One", [2] = "Two" }
	local opened: { { number } } = {}
	local closed: { string } = {}
	local pairs: { { number } } = {}
	local control: { refusal: string?, refuse: boolean, fail: boolean, failClose: { [string]: boolean } } =
		{ refusal = nil, refuse = false, fail = false, failClose = {} }
	local function openWhisper(actorUserId: number, targetUserId: number): (string?, string?)
		table.insert(opened, { actorUserId, targetUserId })
		if control.fail then
			error("host_failed", 0)
		end
		if control.refuse then
			return nil, control.refusal
		end
		return `channel-{#opened}`, nil
	end
	local function closeWhisper(channelName: string)
		if control.failClose[channelName] then
			error(`close_failed {channelName}`, 0)
		end
		table.insert(closed, channelName)
	end
	local service = Whispers.configure({
		pairName = function(first: number, second: number): string
			table.insert(pairs, { first, second })
			return `{math.min(first, second)}:{math.max(first, second)}`
		end,
		memberFallback = function(userId: number): string
			return `Member {userId}`
		end,
	}).create({
		openWhisper = if withoutOpen then nil else openWhisper,
		closeWhisper = if withoutClose then nil else closeWhisper,
		realmFor = function(userId: number): string?
			return realms[userId]
		end,
	}, function(userId: number): string?
		return names[userId]
	end)
	return {
		service = service,
		realms = realms,
		names = names,
		opened = opened,
		closed = closed,
		pairs = pairs,
		control = control,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("whisper host", function()
		it("opens a channel once and lists it for both participants", function()
			local scene = rig()
			expect(scene.service.open(1, 2)):toEqual({ ok = true, reason = nil, channelName = "channel-1" })
			expect(scene.opened):toEqual({ { 1, 2 } })
			expect(scene.pairs):toEqual({ { 1, 2 } })
			expect(scene.service.projection(1)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-1" },
			})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 1, displayName = "One", channelName = "channel-1" },
			})
			expect(scene.closed):toEqual({})
		end)
		it("is unavailable without a host open operation", function()
			local scene = rig(true)
			expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "direct_chat_unavailable" })
			expect(scene.pairs):toEqual({})
			expect(scene.service.projection(1)):toEqual({})
		end)
		it("refuses self, unplaced and cross-realm targets before asking the host", function()
			local scene = rig()
			for _, pair in { { 1, 1 }, { 5, 1 }, { 1, 5 }, { 1, 4 }, { 4, 1 } } do
				expect(scene.service.open(pair[1], pair[2])):toEqual({
					ok = false,
					reason = "direct_chat_target_absent",
				})
			end
			expect(scene.opened):toEqual({})
			expect(scene.pairs):toEqual({})
		end)
		it("reports the host refusal reason and a default when none is given", function()
			local scene = rig()
			scene.control.refuse = true
			scene.control.refusal = "privacy_denied"
			expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "privacy_denied" })
			scene.control.refusal = nil
			expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "direct_chat_refused" })
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.service.projection(2)):toEqual({})
			expect(scene.closed):toEqual({})
		end)
		it("rethrows a host failure and releases the pair for a retry", function()
			local scene = rig()
			scene.control.fail = true
			expect(function()
				scene.service.open(1, 2)
			end):toThrowMatching("host_failed")
			expect(scene.service.projection(1)):toEqual({})
			scene.control.fail = false
			expect(scene.service.open(2, 1).ok):toBe(true)
			expect(#scene.opened):toBe(2)
		end)
		it("releases the pair after a refusal so a later attempt reaches the host", function()
			local scene = rig()
			scene.control.refuse = true
			expect(scene.service.open(1, 2).ok):toBe(false)
			scene.control.refuse = false
			expect(scene.service.open(1, 2).ok):toBe(true)
			expect(#scene.opened):toBe(2)
		end)
		it("drops an opened channel when a participant leaves the realm and no close operation exists", function()
			local realms: { [number]: string } = { [1] = "realm_a", [2] = "realm_a" }
			local service = Whispers.configure({
				pairName = function(first: number, second: number): string
					return `{first}:{second}`
				end,
				memberFallback = function(userId: number): string
					return `Member {userId}`
				end,
			}).create({
				openWhisper = function(_actor: number, _target: number): (string?, string?)
					realms[1] = nil
					return "channel", nil
				end,
				realmFor = function(userId: number): string?
					return realms[userId]
				end,
			}, function(_userId: number): string?
				return nil
			end)
			expect(service.open(1, 2)):toEqual({ ok = false, reason = "direct_chat_target_absent" })
			expect(service.projection(1)):toEqual({})
			expect(service.projection(2)):toEqual({})
		end)
		it("projects frozen rows ordered by user id with fallback names", function()
			local scene = rig()
			assert(scene.service.open(3, 1).ok)
			assert(scene.service.open(2, 1).ok)
			local rows = scene.service.projection(1)
			expect(rows):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-2" },
				{ userId = 3, displayName = "Member 3", channelName = "channel-1" },
			})
			expect(table.isfrozen(rows)):toBe(true)
			expect(table.isfrozen(rows[1])):toBe(true)
			expect(scene.service.projection(9)):toEqual({})
		end)
		it("reads names at projection time", function()
			local scene = rig()
			assert(scene.service.open(1, 3).ok)
			expect(scene.service.projection(1)[1].displayName):toBe("Member 3")
			scene.names[3] = "Three"
			expect(scene.service.projection(1)[1].displayName):toBe("Three")
		end)
		it("closes every channel of a user once and reports the affected users in order", function()
			local scene = rig()
			assert(scene.service.open(1, 3).ok)
			assert(scene.service.open(2, 1).ok)
			assert(scene.service.open(2, 3).ok)
			expect(scene.service.close(1)):toEqual({ 2, 3 })
			expect(scene.closed):toEqual({ "channel-2", "channel-1" })
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 3, displayName = "Member 3", channelName = "channel-3" },
			})
			expect(scene.service.projection(3)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-3" },
			})
		end)
		it("closes idempotently and for users with no channels", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			expect(scene.service.close(1)):toEqual({ 2 })
			expect(scene.service.close(1)):toEqual({})
			expect(scene.service.close(2)):toEqual({})
			expect(scene.service.close(9)):toEqual({})
			expect(scene.closed):toEqual({ "channel-1" })
		end)
		it("forgets channels on close even without a host close operation", function()
			local scene = rig(false, true)
			assert(scene.service.open(1, 2).ok)
			expect(scene.service.close(2)):toEqual({ 1 })
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.closed):toEqual({})
		end)
		it("returns the open channel for a repeated open in either direction without asking the host", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			expect(scene.service.open(2, 1)):toEqual({ ok = true, reason = nil, channelName = "channel-1" })
			expect(scene.service.open(1, 2)):toEqual({ ok = true, reason = nil, channelName = "channel-1" })
			expect(scene.opened):toEqual({ { 1, 2 } })
			expect(scene.pairs):toEqual({ { 1, 2 } })
			expect(scene.service.projection(1)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-1" },
			})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 1, displayName = "One", channelName = "channel-1" },
			})
			expect(scene.closed):toEqual({})
			expect(scene.service.close(1)):toEqual({ 2 })
			expect(scene.closed):toEqual({ "channel-1" })
		end)
		it("asks the host again once the pair has been closed", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			expect(scene.service.close(2)):toEqual({ 1 })
			expect(scene.service.open(2, 1)):toEqual({ ok = true, reason = nil, channelName = "channel-2" })
			expect(scene.service.open(1, 2)):toEqual({ ok = true, reason = nil, channelName = "channel-2" })
			expect(scene.opened):toEqual({ { 1, 2 }, { 2, 1 } })
			expect(scene.closed):toEqual({ "channel-1" })
		end)
		it("refuses a repeated open across realms instead of returning the open channel", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			scene.realms[2] = "realm_b"
			expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "direct_chat_target_absent" })
			expect(scene.service.open(2, 1)):toEqual({ ok = false, reason = "direct_chat_target_absent" })
			expect(scene.opened):toEqual({ { 1, 2 } })
			expect(scene.service.close(2)):toEqual({ 1 })
			expect(scene.closed):toEqual({ "channel-1" })
		end)
		it("keeps the first channel when the host would name a repeated open differently", function()
			local names = { "first", "second" }
			local asked = 0
			local closed: { string } = {}
			local service = Whispers.configure({
				pairName = function(first: number, second: number): string
					return `{math.min(first, second)}:{math.max(first, second)}`
				end,
				memberFallback = function(userId: number): string
					return `Member {userId}`
				end,
			}).create({
				openWhisper = function(_actor: number, _target: number): (string?, string?)
					asked += 1
					return names[asked], nil
				end,
				closeWhisper = function(channelName: string)
					table.insert(closed, channelName)
				end,
				realmFor = function(_userId: number): string?
					return "realm_a"
				end,
			}, function(_userId: number): string?
				return nil
			end)
			expect(service.open(1, 2).channelName):toBe("first")
			expect(service.open(2, 1).channelName):toBe("first")
			expect(asked):toBe(1)
			expect(service.close(1)):toEqual({ 2 })
			expect(closed):toEqual({ "first" })
		end)
		it("forgets every channel and still closes the rest when a host close throws", function()
			local scene = rig()
			assert(scene.service.open(1, 3).ok)
			assert(scene.service.open(2, 1).ok)
			assert(scene.service.open(2, 3).ok)
			scene.control.failClose["channel-2"] = true
			expect(function()
				scene.service.close(1)
			end):toThrowMatching("close_failed channel%-2")
			expect(scene.closed):toEqual({ "channel-1" })
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 3, displayName = "Member 3", channelName = "channel-3" },
			})
			expect(scene.service.projection(3)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-3" },
			})
			expect(scene.service.close(1)):toEqual({})
			scene.control.failClose["channel-2"] = nil
			expect(scene.service.open(1, 2)):toEqual({ ok = true, reason = nil, channelName = "channel-4" })
		end)
		it("rethrows the first failure when several host closes throw", function()
			local scene = rig()
			assert(scene.service.open(1, 3).ok)
			assert(scene.service.open(2, 1).ok)
			scene.control.failClose["channel-1"] = true
			scene.control.failClose["channel-2"] = true
			expect(function()
				scene.service.close(1)
			end):toThrowMatching("close_failed channel%-2")
			expect(scene.closed):toEqual({})
			expect(scene.service.projection(2)):toEqual({})
			expect(scene.service.projection(3)):toEqual({})
		end)
		it("keeps the configuration it was given when the caller later changes its table", function()
			local config = {
				pairName = function(first: number, second: number): string
					return `{first}:{second}`
				end,
				memberFallback = function(userId: number): string
					return `Member {userId}`
				end,
			}
			local api = Whispers.configure(config)
			config.memberFallback = function(_userId: number): string
				return "Changed"
			end
			local service = api.create({
				openWhisper = function(_actor: number, _target: number): (string?, string?)
					return "channel", nil
				end,
				realmFor = function(_userId: number): string?
					return "realm_a"
				end,
			}, function(_userId: number): string?
				return nil
			end)
			assert(service.open(1, 2).ok)
			expect(service.projection(1)[1].displayName):toBe("Member 2")
			expect(table.isfrozen(config)):toBe(false)
			expect(table.isfrozen(api)):toBe(true)
			expect(table.isfrozen(service)):toBe(true)
		end)
	end)
end
