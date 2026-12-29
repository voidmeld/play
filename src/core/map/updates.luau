--!strict
--!native

local Fields = require("../internal/fields")
local MapRead = require("../internal/map-read")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type NormalizedPoint = {
	u: number,
	v: number,
}

export type Sample = {
	atSeconds: number,
	player: NormalizedPoint,
	markerRevision: number,
}

export type State = {
	lastSampleAtSeconds: number?,
	lastPanAtSeconds: number?,
	markerRevision: number?,
}

export type PanUpdate = {
	atSeconds: number,
	player: NormalizedPoint,
}

export type MarkerUpdate = {
	atSeconds: number,
	player: NormalizedPoint,
	revision: number,
}

export type Output = {
	pan: PanUpdate?,
	markers: MarkerUpdate?,
}

export type Result = {
	state: State,
	output: Output,
}

local STATE_FIELDS: { [string]: boolean } = Fields.set("lastSampleAtSeconds", "lastPanAtSeconds", "markerRevision")
local SAMPLE_FIELDS: { [string]: boolean } = Fields.set("atSeconds", "player", "markerRevision")
local need, check = Read.need, Read.check

local function readState(value: unknown): State?
	return Read.from(Value.record(value, STATE_FIELDS, false, false), function(state): State
		if next(state) == nil then
			return {}
		end
		local sample, pan = need(Read.finite(state.lastSampleAtSeconds)), need(Read.finite(state.lastPanAtSeconds))
		check(pan <= sample)
		return {
			lastSampleAtSeconds = sample,
			lastPanAtSeconds = pan,
			markerRevision = need(Value.whole(state.markerRevision, 0, math.huge)),
		}
	end)
end

local function readSample(value: unknown): Sample?
	return Read.from(Value.record(value, SAMPLE_FIELDS, false, false), function(sample): Sample
		return {
			atSeconds = need(Read.finite(sample.atSeconds)),
			player = need(MapRead.uv(sample.player)),
			markerRevision = need(Value.whole(sample.markerRevision, 0, math.huge)),
		}
	end)
end

local Updates = {}
function Updates.new(updateHz: number)
	assert(updateHz == updateHz and updateHz > 0 and updateHz < math.huge, "invalid update frequency")
	local UPDATE_INTERVAL_SECONDS = 1 / updateHz
	local MinimapUpdateCore = {}

	function MinimapUpdateCore.emptyState(): State
		return {}
	end

	function MinimapUpdateCore.transition(previous: unknown, nextSample: unknown): Result?
		local state, sample = readState(previous), readSample(nextSample)
		if state == nil or sample == nil then
			return nil
		end
		local at, lastSampleAtSeconds, lastPanAtSeconds =
			sample.atSeconds, state.lastSampleAtSeconds, state.lastPanAtSeconds
		local panDue = true
		if lastSampleAtSeconds ~= nil and lastPanAtSeconds ~= nil then
			local elapsed = at - lastPanAtSeconds
			if at < lastSampleAtSeconds or not Value.finite(elapsed) then
				return nil
			end
			local dueAtSeconds = lastPanAtSeconds + UPDATE_INTERVAL_SECONDS
			panDue = elapsed >= UPDATE_INTERVAL_SECONDS
				or (at > lastPanAtSeconds and Value.finite(dueAtSeconds) and at >= dueAtSeconds)
		end
		local shownRevision = state.markerRevision
		local markersDue = shownRevision == nil or sample.markerRevision > shownRevision
		return {
			state = {
				lastSampleAtSeconds = at,
				lastPanAtSeconds = if panDue then at else lastPanAtSeconds,
				markerRevision = if markersDue then sample.markerRevision else shownRevision,
			},
			output = {
				pan = if panDue then { atSeconds = at, player = table.clone(sample.player) } else nil,
				markers = if markersDue
					then { atSeconds = at, player = table.clone(sample.player), revision = sample.markerRevision }
					else nil,
			},
		}
	end

	MinimapUpdateCore.UPDATE_INTERVAL_SECONDS = UPDATE_INTERVAL_SECONDS
	MinimapUpdateCore.UPDATE_HZ = updateHz

	return table.freeze(MinimapUpdateCore)
end
return table.freeze(Updates)
