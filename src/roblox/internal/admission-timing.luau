--!strict

local Stores = require("../../core/persistence/store-host")
local Types = require("./admission-types")

type Timeline<P> = {
	player: P,
	startedAt: number,
	lastMs: number,
	stages: { string },
	operations: { string },
	dropped: number,
}

local OPERATION = "%s.%s(ms=%d,budgetMs=%d,budgetSleeps=%d,retries=%d)"

local function create<P, F>(host: Types.NativePorts<P, F>, limits: Types.Config<F>)
	local timing = if type(host.timing) == "table" then host.timing else nil
	local storePrefix = if timing ~= nil and type(timing.storePrefix) == "string" then timing.storePrefix else ""
	local timelines: { [thread]: Timeline<P> } = (setmetatable({}, { __mode = "k" }))

	local function timelineOf(player: P): Timeline<P>?
		local timeline = timelines[coroutine.running()]
		return if timeline ~= nil and timeline.player == player then timeline else nil
	end

	local function record(observation: Stores.Observation)
		local timeline = timelines[coroutine.running()]
		if timeline == nil then
			return
		end
		if #timeline.operations >= limits.timingOperationLimit then
			timeline.dropped += 1
			return
		end
		local store = tostring(observation.store)
		if storePrefix ~= "" and string.sub(store, 1, #storePrefix) == storePrefix then
			store = string.sub(store, #storePrefix + 1)
		end
		table.insert(
			timeline.operations,
			OPERATION:format(
				store,
				tostring(observation.operation),
				observation.durationMs,
				observation.budgetWaitMs,
				observation.budgetSleeps,
				observation.retries
			)
		)
	end

	return {
		begin = function(player: P)
			if timing == nil then
				return
			end
			local ticked, startedAt = pcall(timing.clock)
			if ticked and type(startedAt) == "number" then
				timelines[coroutine.running()] =
					{ player = player, startedAt = startedAt, lastMs = 0, stages = {}, operations = {}, dropped = 0 }
			end
		end,
		stamp = function(player: P, stage: string)
			if type(host.stage) == "function" then
				pcall(host.stage, player, stage)
			end
			local timeline = timelineOf(player)
			if timeline == nil then
				return
			end
			local ticked, now = pcall(assert(timing).clock)
			if ticked and type(now) == "number" then
				local ms = math.max(math.floor((now - timeline.startedAt) * 1000 + 0.5), timeline.lastMs)
				timeline.lastMs = ms
				table.insert(timeline.stages, stage .. ":" .. tostring(ms))
			end
		end,
		settle = function(player: P, reason: string?)
			local timeline = timelineOf(player)
			if timeline == nil then
				return
			end
			timelines[coroutine.running()] = nil
			local outcome = "admitted"
			if reason ~= nil then
				local condensed = string.gsub(reason, "%s+", "_")
				outcome = "refused reason=" .. string.sub(condensed, 1, limits.timingReasonLimit)
			end
			local line = ("outcome=%s stages=%s"):format(outcome, table.concat(timeline.stages, ","))
			local kept: { string } = {}
			local length = #line + #" ops="
			for _, operation in timeline.operations do
				length += #operation + 1
				if length > limits.timingRecordLimit - #" dropped=99999" then
					break
				end
				table.insert(kept, operation)
			end
			line ..= " ops=" .. (if #kept > 0 then table.concat(kept, ";") else "none")
			local dropped = timeline.dropped + #timeline.operations - #kept
			if dropped > 0 then
				line ..= " dropped=" .. tostring(dropped)
			end
			pcall(assert(timing).publish, player, line)
		end,
		observe = function(): (() -> ())?
			if timing == nil or type(timing.observe) ~= "function" then
				return nil
			end
			local observing, halt = pcall(timing.observe, record)
			return if observing and type(halt) == "function" then halt else nil
		end,
	}
end

return table.freeze({ create = create })
