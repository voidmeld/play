--!strict

local Chat = require("../../src/core/chat/channels")
local Protocol = require("./protocol")
local State = require("./state")

type Recipient = { userId: number, acquisitionId: string }
type Ports = {
	clock: () -> number,
	filter: (number, string, number) -> string?,
	deliver: (number, Protocol.Response) -> (),
	report: (string) -> (),
}
type Seats = { read active: { read [number]: unknown }, current: (number) -> State.Profile? }

local audience: Chat.Rule = { audience = "say", sameRealm = true, selfDelivery = true }

local function member(userId: number): Chat.Member
	return { id = userId, realm = "harbor", party = false, guild = false, warband = false }
end

local function new(ports: Ports, seats: Seats)
	local buckets: { [number]: Chat.Bucket } = {}
	local function same(userId: number, acquisitionId: string): boolean
		local profile = seats.current(userId)
		return profile ~= nil and profile.acquisitionId == acquisitionId
	end
	return function(userId: number, text: string): (boolean, string?)
		local allowed, bucket = Chat.consume(buckets[userId], { capacity = 2, refillPerSec = 1 }, ports.clock())
		buckets[userId] = bucket
		if not allowed then
			return false, "chat_limited"
		end
		local sender = seats.current(userId)
		if sender == nil then
			return false, "not_admitted"
		end
		local acquisitionId = sender.acquisitionId
		local listeners: { Recipient } = {}
		for listenerId in seats.active do
			local profile = seats.current(listenerId)
			if profile ~= nil and Chat.allows(audience, member(userId), member(listenerId), true, nil) then
				table.insert(listeners, { userId = listenerId, acquisitionId = profile.acquisitionId })
			end
		end
		table.sort(listeners, function(first: Recipient, second: Recipient): boolean
			return first.userId < second.userId
		end)
		local lines: { [number]: string } = {}
		for _, listener in listeners do
			local filtered, line = pcall(ports.filter, userId, text, listener.userId)
			if not filtered then
				ports.report("chat_unavailable")
			end
			if not filtered or not same(userId, acquisitionId) then
				return false, "chat_unavailable"
			end
			if type(line) == "string" and #line > 0 and #line <= 120 then
				lines[listener.userId] = line
			end
		end
		for _, listener in listeners do
			if not same(userId, acquisitionId) then
				return false, "chat_unavailable"
			end
			local line = lines[listener.userId]
			if same(listener.userId, listener.acquisitionId) and line ~= nil then
				ports.deliver(
					listener.userId,
					{ ok = true, line = { senderId = userId, text = line, at = ports.clock() } }
				)
			end
		end
		return true, nil
	end
end

return table.freeze({ new = new })
