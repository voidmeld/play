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
	control: Control,
}
type Control = {
	refusal: string?,
	refuse: boolean,
	fail: boolean,
	failClose: { [string]: boolean },
	channelName: string?,
	blocked: { [string]: boolean },
	onOpen: (() -> ())?,
}

local function rig(withoutOpen: boolean?, withoutClose: boolean?): Rig
	local realms: { [number]: string } = { [1] = "realm_a", [2] = "realm_a", [3] = "realm_a", [4] = "realm_b" }
	local names: { [number]: string } = { [1] = "One", [2] = "Two" }
	local opened: { { number } } = {}
	local closed: { string } = {}
	local pairs: { { number } } = {}
	local control: Control = {
		refusal = nil,
		refuse = false,
		fail = false,
		failClose = {},
		channelName = nil,
		blocked = {},
		onOpen = nil,
	}
	local function openWhisper(actorUserId: number, targetUserId: number): (string?, string?)
		table.insert(opened, { actorUserId, targetUserId })
		if control.onOpen ~= nil then
			control.onOpen()
		end
		if control.fail then
			error("host_failed", 0)
		end
		if control.refuse then
			return nil, control.refusal
		end
		if control.blocked[`{math.min(actorUserId, targetUserId)}:{math.max(actorUserId, targetUserId)}`] then
			return nil, "privacy_denied"
		end
		return control.channelName or `channel-{#opened}`, nil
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
		it("asks the host on every open and keeps the channel it names again", function()
			local scene = rig()
			scene.control.channelName = "pair-1-2"
			assert(scene.service.open(1, 2).ok)
			expect(scene.service.open(2, 1)):toEqual({ ok = true, reason = nil, channelName = "pair-1-2" })
			expect(scene.service.open(1, 2)):toEqual({ ok = true, reason = nil, channelName = "pair-1-2" })
			expect(scene.opened):toEqual({ { 1, 2 }, { 2, 1 }, { 1, 2 } })
			expect(scene.pairs):toEqual({ { 1, 2 }, { 2, 1 }, { 1, 2 } })
			expect(scene.service.projection(1)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "pair-1-2" },
			})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 1, displayName = "One", channelName = "pair-1-2" },
			})
			expect(scene.closed):toEqual({})
			expect(scene.service.close(1)):toEqual({ 2 })
			expect(scene.closed):toEqual({ "pair-1-2" })
		end)
		it("closes an open pair for both when the host refuses it, and opens it again once allowed", function()
			for _, order in { { 1, 2 }, { 2, 1 } } do
				local scene = rig()
				assert(scene.service.open(1, 2).ok)
				assert(scene.service.open(1, 3).ok)
				scene.control.blocked["1:2"] = true
				expect(scene.service.open(order[1], order[2])):toEqual({ ok = false, reason = "privacy_denied" })
				expect(scene.opened):toEqual({ { 1, 2 }, { 1, 3 }, order })
				expect(scene.closed):toEqual({ "channel-1" })
				expect(scene.service.projection(1)):toEqual({
					{ userId = 3, displayName = "Member 3", channelName = "channel-2" },
				})
				expect(scene.service.projection(2)):toEqual({})
				expect(scene.service.open(order[2], order[1])):toEqual({ ok = false, reason = "privacy_denied" })
				expect(#scene.opened):toBe(4)
				expect(scene.closed):toEqual({ "channel-1" })
				expect(scene.service.close(2)):toEqual({})
				scene.control.blocked["1:2"] = nil
				expect(scene.service.open(order[1], order[2])):toEqual({
					ok = true,
					reason = nil,
					channelName = "channel-5",
				})
				expect(scene.service.projection(2)):toEqual({
					{ userId = 1, displayName = "One", channelName = "channel-5" },
				})
				expect(scene.service.projection(1)):toEqual({
					{ userId = 2, displayName = "Two", channelName = "channel-5" },
					{ userId = 3, displayName = "Member 3", channelName = "channel-2" },
				})
				expect(scene.closed):toEqual({ "channel-1" })
			end
		end)
		it("forgets a refused pair without a host close operation", function()
			local scene = rig(false, true)
			assert(scene.service.open(1, 2).ok)
			scene.control.refuse = true
			expect(scene.service.open(2, 1)):toEqual({ ok = false, reason = "direct_chat_refused" })
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.service.projection(2)):toEqual({})
			expect(scene.closed):toEqual({})
		end)
		it("forgets a refused pair before a host close that throws, and rethrows", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			scene.control.blocked["1:2"] = true
			scene.control.failClose["channel-1"] = true
			expect(function()
				scene.service.open(1, 2)
			end):toThrowMatching("close_failed channel%-1")
			expect(scene.service.projection(1)):toEqual({})
			expect(scene.service.projection(2)):toEqual({})
			expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "privacy_denied" })
			expect(scene.closed):toEqual({})
		end)
		it("keeps an open pair when the host fails instead of refusing", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			scene.control.fail = true
			expect(function()
				scene.service.open(2, 1)
			end):toThrowMatching("host_failed")
			expect(scene.service.projection(1)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-1" },
			})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 1, displayName = "One", channelName = "channel-1" },
			})
			expect(scene.closed):toEqual({})
		end)
		it("closes the pair once when a participant leaves the realm during a repeated open", function()
			for _, channelName in { "pair-1-2", "pair-new" } do
				local scene = rig()
				scene.control.channelName = "pair-1-2"
				assert(scene.service.open(1, 2).ok)
				scene.control.channelName = channelName
				scene.control.onOpen = function()
					scene.realms[2] = "realm_b"
				end
				expect(scene.service.open(1, 2)):toEqual({ ok = false, reason = "direct_chat_target_absent" })
				expect(scene.service.projection(1)):toEqual({})
				expect(scene.service.projection(2)):toEqual({})
				expect(scene.closed):toEqual(
					if channelName == "pair-1-2" then { "pair-1-2" } else { "pair-new", "pair-1-2" }
				)
				expect(scene.service.close(1)):toEqual({})
			end
		end)
		it("adopts the channel the host names for a repeated open and closes the one it replaces", function()
			local scene = rig()
			assert(scene.service.open(1, 2).ok)
			assert(scene.service.open(1, 3).ok)
			expect(scene.service.open(2, 1)):toEqual({ ok = true, reason = nil, channelName = "channel-3" })
			expect(scene.closed):toEqual({ "channel-1" })
			expect(scene.service.projection(1)):toEqual({
				{ userId = 2, displayName = "Two", channelName = "channel-3" },
				{ userId = 3, displayName = "Member 3", channelName = "channel-2" },
			})
			expect(scene.service.projection(2)):toEqual({
				{ userId = 1, displayName = "One", channelName = "channel-3" },
			})
			expect(scene.service.close(1)):toEqual({ 2, 3 })
			expect(scene.closed):toEqual({ "channel-1", "channel-3", "channel-2" })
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
			expect(scene.closed):toEqual({ "channel-1" })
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
	end)
end
