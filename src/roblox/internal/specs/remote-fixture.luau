--!strict

local Admission = require("../../remote-admission")
local Payload = require("../../../core/net/payload")
local Result = require("../../../kernel/result")

type Policies = {
	noticePolicy: ("window" | "streak")?,
	retainBudgets: boolean?,
	spawn: ((() -> ()) -> ())?,
	decode: ((...unknown) -> Result.Result<Payload.Arguments>)?,
	unbounded: boolean?,
	externalPayload: boolean?,
}
local function fixture(capacity: number?, supplied: Policies?)
	local policies: Policies = supplied or {}
	local state = { now = 0, connected = 0, disconnected = 0, notices = 0, hooks = 0, calls = 0, failConnect = false }
	local callbacks: { [string]: (string, ...unknown) -> () } = {}
	local service = Admission.new({
		clock = function(): number
			return state.now
		end,
		keyFor = function(player: string): string
			return player
		end,
		budget = function(_name: string): { capacity: number, refillPerSec: number }
			return { capacity = capacity or 3, refillPerSec = 1 }
		end,
		payload = if policies.externalPayload
			then nil
			else { bounds = { maxArguments = 2, maxEntries = 4, maxDepth = 2, maxString = 8, maxKey = 8 } },
		maxChannels = if policies.unbounded then nil else 2,
		maxHandlers = if policies.unbounded then nil else 4,
		maxKeys = if policies.unbounded then nil else 2,
		maxText = if policies.unbounded then nil else 16,
		refusalWindow = if policies.unbounded then nil else 2,
		noticePolicy = policies.noticePolicy,
		retainBudgets = policies.retainBudgets,
		spawn = policies.spawn,
		decode = policies.decode,
		connect = function(event: string, callback: (string, ...unknown) -> ()): () -> ()
			if state.failConnect then
				error("connect failed")
			end
			state.connected += 1
			callbacks[event] = callback
			return function()
				state.disconnected += 1
				callbacks[event] = nil
			end
		end,
		own = function(_release: () -> ()) end,
		notify = function(_name: string, _player: string, _reason: string)
			state.notices += 1
		end,
	})
	return {
		service = service,
		accepted = function(player: string, ...: unknown): number
			return service.receive("channel", player, ...).accepted
		end,
		denied = function(player: string, ...: unknown): number
			return service.receive("channel", player, ...).refused
		end,
		reason = function(player: string, ...: unknown): string?
			return service.receive("channel", player, ...).reason
		end,
		state = state,
		callbacks = callbacks,
		handler = function(_player: string, args: Payload.Arguments)
			state.calls += 1
			assert(args.n <= 2)
		end,
		refused = function(_player: string, _reason: string)
			state.hooks += 1
		end,
	}
end

local function recorder(): ({ string }, (Admission.Refusal<string>) -> ())
	local reasons: { string } = {}
	return reasons, function(record: Admission.Refusal<string>)
		table.insert(reasons, record.reason)
	end
end

return table.freeze({ fixture = fixture, recorder = recorder })
