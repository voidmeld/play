--!strict
--!native
local Exploration = require("./exploration")
local Fields = require("../internal/fields")
local MapViewportModel = require("./viewport")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local UpdateTypes = require("./updates")
local Value = require("../../kernel/value")
export type PreferredInput = "pointer" | "touch"
export type Surface = {
	preferredInput: PreferredInput,
	enabled: boolean,
	diameterPx: number,
	northLocked: boolean,
	rotates: boolean,
}
export type Input<K> = {
	preferredInput: PreferredInput,
	explicitEnabled: boolean?,
	previousUpdateState: UpdateTypes.State,
	sample: UpdateTypes.Sample,
	zoneId: string,
	markerRows: { Exploration.Record<K> },
	exploredMap: Exploration.ExploredState,
	imageScale: number,
	trackedWaypoint: MapViewportModel.TrackedWaypoint?,
}

export type Result = {
	surface: Surface,
	updateState: UpdateTypes.State,
	viewportUpdate: MapViewportModel.Viewport?,
}

local Renderer = {}
function Renderer.new<K>(deps: {
	read normalize: (unknown) -> Exploration.CatalogValue<K>?,
	read resolve: (unknown, unknown) -> Surface?,
	read update: (unknown, unknown) -> UpdateTypes.Result?,
})
	local normalize, resolve, transition = deps.normalize, deps.resolve, deps.update
	local INPUT_FIELDS: { [string]: boolean } = Fields.set(
		"preferredInput",
		"explicitEnabled",
		"previousUpdateState",
		"sample",
		"zoneId",
		"markerRows",
		"exploredMap",
		"imageScale",
		"trackedWaypoint"
	)

	local function copyState(value: unknown): UpdateTypes.State?
		return Read.from(Value.raw(value), function(state): UpdateTypes.State
			return {
				lastSampleAtSeconds = Read.optional(state.lastSampleAtSeconds, Shape.number),
				lastPanAtSeconds = Read.optional(state.lastPanAtSeconds, Shape.number),
				markerRevision = Read.optional(state.markerRevision, Shape.number),
			}
		end)
	end

	local MinimapRenderCore = {}

	function MinimapRenderCore.compose(input: unknown): Result?
		local source = Value.record(input, INPUT_FIELDS, false, false)
		local surface = if source == nil then nil else resolve(source.preferredInput, source.explicitEnabled)
		if source == nil or surface == nil then
			return nil
		end
		if not surface.enabled then
			local prior = copyState(source.previousUpdateState)
			return if prior == nil then nil else { surface = surface, updateState = prior }
		end
		local update = transition(source.previousUpdateState, source.sample)
		if update == nil then
			return nil
		elseif update.output.pan == nil and update.output.markers == nil then
			return { surface = surface, updateState = update.state }
		end

		local catalog, sample = normalize(source.markerRows), Value.raw(source.sample)
		if catalog == nil or sample == nil then
			return nil
		end
		local rows: { MapViewportModel.MarkerRow } = {}
		for index, record in catalog.records do
			rows[index] = {
				zoneId = record.zoneId,
				poiId = record.poiId,
				position = { u = record.position.u, v = record.position.v },
			}
		end
		local viewport = MapViewportModel.build({
			zoneId = source.zoneId,
			exploredMap = source.exploredMap,
			markerRows = rows,
			player = sample.player,
			imageScale = source.imageScale,
			trackedWaypoint = source.trackedWaypoint,
		})
		return if viewport == nil
			then nil
			else { surface = surface, updateState = update.state, viewportUpdate = viewport }
	end

	return table.freeze(MinimapRenderCore)
end
return table.freeze(Renderer)
