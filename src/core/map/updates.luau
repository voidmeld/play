--!strict
--!native

local Fields = require("../internal/fields")
local MapRead = require("../internal/map-read")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type NormalizedPoint = MapRead.NormalizedPoint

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

local function readState(value: unknown): State?
	local state = Value.record(value, STATE_FIELDS, false, false)
	if state == nil or next(state) == nil then
		return if state == nil then nil else {}
	end
	local sample, pan = Read.finite(state.lastSampleAtSeconds), Read.finite(state.lastPanAtSeconds)
	local revision = Value.whole(state.markerRevision, 0, math.huge)
	if sample == nil or pan == nil or revision == nil or pan > sample then
		return nil
	end
	return { lastSampleAtSeconds = sample, lastPanAtSeconds = pan, markerRevision = revision }
end

local function readSample(value: unknown): Sample?
	local sample = Value.record(value, SAMPLE_FIELDS, false, false)
	if sample == nil then
		return nil
	end
	local at, player = Read.finite(sample.atSeconds), MapRead.uv(sample.player)
	local revision = Value.whole(sample.markerRevision, 0, math.huge)
	if at == nil or player == nil or revision == nil then
		return nil
	end
	return { atSeconds = at, player = player, markerRevision = revision }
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
