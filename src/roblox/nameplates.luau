--!strict

local Labels = require("./screen-labels")

export type ScreenRect = Labels.ScreenRect
export type ScreenPlate = Labels.ScreenPlate
export type ScreenPlacement = Labels.ScreenPlacement
export type DistanceView = { visible: boolean, transparency: number }
export type Meta = {
	read displayName: string,
	read tone: string,
	read displayLevel: number?,
	read secondaryLine: string?,
}
export type Layout = {
	widthPx: number,
	heightPx: number,
	nameHeightPx: number,
	nameTextSizePx: number,
	nameLines: number,
	secondaryTextSizePx: number,
	secondaryHeightPx: number,
	secondaryLine: string?,
}
export type Measure = (text: string, textSizePx: number, widthPx: number?) -> (number, number?)
export type ToneStyle = {
	widthPx: number,
	heightPx: number,
	nameTextSizePx: number,
	minimumTextHeightPx: number,
	maxDistance: number,
	showsHealth: boolean?,
	unfocusedRange: number?,
	unfocusedFadeStart: number?,
	returningRange: number?,
}
export type HealthBar = { heightPx: number, gapPx: number, textSizePx: number, levelWidthPx: number }
export type ModelConfig = {
	tones: { [string]: ToneStyle },
	healthBar: HealthBar,
	fallbackViewportWidthPx: number?,
	maxPlateWidthPx: number?,
	maxCuedPlateWidthPx: number?,
	maxPlateHeightPx: number?,
	maxNameTextSizePx: number?,
	reachMarginStuds: number?,
	decorate: ((meta: Meta) -> string?)?,
}
export type Model = {
	read maxVisibleDistance: number,
	read style: (tone: string) -> ToneStyle,
	read meta: (displayName: unknown, tone: unknown, displayLevel: unknown, secondaryLine: unknown) -> Meta?,
	read viewForDistance: (
		tone: string,
		distanceStuds: number,
		focused: boolean?,
		returning: boolean?
	) -> DistanceView,
	read beyondEveryRange: (distanceStuds: number) -> boolean,
	read shouldShowHealth: (tone: string, currentHp: number, maxHp: number, hasThreat: boolean) -> boolean,
	read nameplateHeightPx: (tone: string, showingHealth: boolean) -> number,
	read screenHeightPx: (layout: Layout, tone: string) -> number,
	read layoutFor: (meta: Meta, viewportWidthPx: number?, measure: Measure?, barLabel: string?) -> Layout,
}
export type Sight = { occluded: boolean }
export type SightCache = {
	read read: (id: string, probed: boolean, now: number, measure: () -> Sight) -> Sight,
	read prune: (seen: { [string]: boolean }) -> (),
	read size: () -> number,
}
export type PassGate = { read due: (now: number, key: { number }, forced: boolean) -> boolean }
export type Admission = { visibleAtDistance: boolean, occluded: boolean, focused: boolean }
export type ScreenConfig = {
	maximum: number,
	farDistance: number,
	farCount: number,
	focusPriority: number,
	defaultPriority: number,
}
export type Screen = {
	read placementForScreen: (
		plates: { ScreenPlate },
		hudReserves: { ScreenRect }?,
		topbarFloorY: number?,
		screenBounds: ScreenRect?
	) -> { [string]: ScreenPlacement },
}

local NAME_HORIZONTAL_PADDING_PX = 24
local NAME_VERTICAL_PADDING_PX = 4
local GLYPH_ADVANCE_RATIO = 0.58
local SECONDARY_TEXT_RATIO = 0.75
local SECONDARY_MIN_TEXT_SIZE_PX = 13
local SECONDARY_GAP_PX = 2
local VIEWPORT_MARGIN_PX = 24
local MIN_LABEL_WIDTH_PX = 48
local BAR_LABEL_SLACK_PX = 12
local FADE_START_RATIO = 0.85
local FADE_EDGE_TRANSPARENCY = 0.3
local SAFE_GUTTER_PX = 16
local MIN_SAFE_LABEL_WIDTH_PX = 96
local STAGGER_SLOTS = 5
local EPSILON = 1e-4

local Nameplates = {
	MIN_LABEL_WIDTH_PX = MIN_LABEL_WIDTH_PX,
	NAME_HORIZONTAL_PADDING_PX = NAME_HORIZONTAL_PADDING_PX,
	SAFE_GUTTER_PX = SAFE_GUTTER_PX,
	MIN_SAFE_LABEL_WIDTH_PX = MIN_SAFE_LABEL_WIDTH_PX,
	SIGHT_REFRESH_SECONDS = 0.25,
	MOVING_INTERVAL_SECONDS = 1 / 30,
	STILL_INTERVAL_SECONDS = 0.1,
}

function Nameplates.defaultMeasure(text: string, textSizePx: number): number
	local glyphs = utf8.len(text)
	local count = if type(glyphs) == "number" then glyphs else #text
	return math.ceil(count * textSizePx * GLYPH_ADVANCE_RATIO)
end

function Nameplates.labelWidthPx(text: string, textSizePx: number, measure: Measure?): number
	local measured = if measure ~= nil then measure(text, textSizePx) else Nameplates.defaultMeasure(text, textSizePx)
	return math.max(MIN_LABEL_WIDTH_PX, math.max(1, math.ceil(measured)) + NAME_HORIZONTAL_PADDING_PX)
end

function Nameplates.roleLineTopPx(nameTextSizePx: number, nameLines: number): number
	return (nameTextSizePx + NAME_VERTICAL_PADDING_PX) * math.max(nameLines, 1)
end

function Nameplates.secondaryTextSizeFor(nameTextSizePx: number): number
	return math.max(SECONDARY_MIN_TEXT_SIZE_PX, math.floor(nameTextSizePx * SECONDARY_TEXT_RATIO))
end

function Nameplates.maxLabelWidthFor(viewportWidthPx: number): number
	local viewport = math.max(viewportWidthPx or 0, 0)
	if viewport <= 0 then
		return MIN_SAFE_LABEL_WIDTH_PX
	end
	return math.max(MIN_SAFE_LABEL_WIDTH_PX, viewport - SAFE_GUTTER_PX * 2)
end

function Nameplates.fade(distanceStuds: number, fadeStart: number, cutoff: number): DistanceView
	if distanceStuds <= fadeStart then
		return { visible = true, transparency = 0 }
	end
	local progress = (distanceStuds - fadeStart) / (cutoff - fadeStart)
	return { visible = true, transparency = math.clamp(progress * FADE_EDGE_TRANSPARENCY, 0, FADE_EDGE_TRANSPARENCY) }
end

function Nameplates.sameDistanceView(left: DistanceView?, right: DistanceView?): boolean
	return left ~= nil and right ~= nil and left.visible == right.visible and left.transparency == right.transparency
end

function Nameplates.model(config: ModelConfig): Model
	local tones, bar = config.tones, config.healthBar
	local fallbackWidth = config.fallbackViewportWidthPx or 390
	local maxPlateWidth = config.maxPlateWidthPx or 160
	local maxCuedWidth = config.maxCuedPlateWidthPx or 200
	local maxPlateHeight = config.maxPlateHeightPx or 108
	local maxNameSize = config.maxNameTextSizePx or 20
	local maxVisible = 0
	for _, style in tones do
		maxVisible = math.max(maxVisible, style.maxDistance)
	end
	local reach = maxVisible + (config.reachMarginStuds or 64)
	local function style(tone: string): ToneStyle
		return assert(tones[tone], "nameplate tone is not configured")
	end
	local function screenHeight(layout: Layout, tone: string): number
		return if style(tone).showsHealth == true then layout.heightPx + bar.gapPx + bar.heightPx else layout.heightPx
	end
	return table.freeze({
		maxVisibleDistance = maxVisible,
		style = style,
		meta = function(displayName: unknown, tone: unknown, displayLevel: unknown, secondaryLine: unknown): Meta?
			if type(displayName) ~= "string" or displayName == "" or type(tone) ~= "string" or tones[tone] == nil then
				return nil
			end
			return {
				displayName = displayName,
				tone = tone,
				displayLevel = if type(displayLevel) == "number" and displayLevel >= 1
					then math.floor(displayLevel)
					else nil,
				secondaryLine = if type(secondaryLine) == "string" and secondaryLine ~= "" then secondaryLine else nil,
			}
		end,
		viewForDistance = function(
			tone: string,
			distanceStuds: number,
			focused: boolean?,
			returning: boolean?
		): DistanceView
			local toneStyle = style(tone)
			local maxDistance = toneStyle.maxDistance
			if type(distanceStuds) ~= "number" or distanceStuds <= 0 then
				return { visible = true, transparency = 0 }
			end
			local unfocused = toneStyle.unfocusedRange
			if unfocused ~= nil then
				local cutoff = if returning == true and toneStyle.returningRange ~= nil
					then toneStyle.returningRange
					elseif focused == true then maxDistance
					else unfocused
				if returning == true and distanceStuds < cutoff then
					return { visible = true, transparency = 0 }
				end
				if distanceStuds >= cutoff then
					return { visible = false, transparency = 1 }
				end
				if focused == true then
					return { visible = true, transparency = 0 }
				end
				return Nameplates.fade(distanceStuds, toneStyle.unfocusedFadeStart or cutoff * FADE_START_RATIO, cutoff)
			end
			if distanceStuds >= maxDistance then
				return { visible = false, transparency = 1 }
			end
			return Nameplates.fade(distanceStuds, maxDistance * FADE_START_RATIO, maxDistance)
		end,
		beyondEveryRange = function(distanceStuds: number): boolean
			return distanceStuds > reach
		end,
		shouldShowHealth = function(tone: string, currentHp: number, maxHp: number, hasThreat: boolean): boolean
			if
				style(tone).showsHealth ~= true
				or type(maxHp) ~= "number"
				or maxHp <= 0
				or type(currentHp) ~= "number"
			then
				return false
			end
			return hasThreat == true or currentHp < maxHp
		end,
		nameplateHeightPx = function(tone: string, showingHealth: boolean): number
			local height = style(tone).heightPx
			return if showingHealth then height + bar.gapPx + bar.heightPx else height
		end,
		screenHeightPx = screenHeight,
		layoutFor = function(meta: Meta, viewportWidthPx: number?, measure: Measure?, barLabel: string?): Layout
			local toneStyle = style(meta.tone)
			local width = if type(viewportWidthPx) == "number" and viewportWidthPx > 0
				then viewportWidthPx
				else fallbackWidth
			local nameTextSizePx = math.clamp(toneStyle.nameTextSizePx, toneStyle.minimumTextHeightPx, maxNameSize)
			local secondaryTextSizePx = Nameplates.secondaryTextSizeFor(nameTextSizePx)
			local decorate = config.decorate
			local secondaryLine = if decorate ~= nil then decorate(meta) else meta.secondaryLine
			local budgetPx =
				math.max(MIN_LABEL_WIDTH_PX, math.min(math.floor(width - VIEWPORT_MARGIN_PX), maxPlateWidth))
			local nameWidthPx = Nameplates.labelWidthPx(meta.displayName, nameTextSizePx, measure)
			local secondaryWidthPx = if secondaryLine ~= nil
				then Nameplates.labelWidthPx(secondaryLine, secondaryTextSizePx, measure)
				else MIN_LABEL_WIDTH_PX
			local barWidthPx = if barLabel ~= nil and barLabel ~= ""
				then Nameplates.labelWidthPx(barLabel, bar.textSizePx, measure) + (if meta.displayLevel ~= nil
					then bar.levelWidthPx
					else 0)
				else MIN_LABEL_WIDTH_PX
			local cueBudgetPx =
				math.max(MIN_LABEL_WIDTH_PX, math.min(math.floor(width - VIEWPORT_MARGIN_PX), maxCuedWidth))
			local resolvedWidthPx = math.max(
				math.clamp(math.max(toneStyle.widthPx, nameWidthPx, secondaryWidthPx), MIN_LABEL_WIDTH_PX, budgetPx),
				math.min(barWidthPx + BAR_LABEL_SLACK_PX, cueBudgetPx)
			)
			local wrappedNameHeight: number? = nil
			local wrappedSecondaryHeight: number? = nil
			if measure ~= nil then
				local wrapWidthPx = math.max(MIN_LABEL_WIDTH_PX, resolvedWidthPx - NAME_HORIZONTAL_PADDING_PX)
				local _, measuredName = measure(meta.displayName, nameTextSizePx, wrapWidthPx)
				wrappedNameHeight = measuredName
				if secondaryLine ~= nil then
					local _, measuredSecondary = measure(secondaryLine, secondaryTextSizePx, wrapWidthPx)
					wrappedSecondaryHeight = measuredSecondary
				end
			end
			local nameLines = math.clamp(
				if wrappedNameHeight ~= nil
					then math.ceil(wrappedNameHeight / nameTextSizePx)
					else math.ceil(math.max(nameWidthPx - NAME_HORIZONTAL_PADDING_PX, 1) / resolvedWidthPx),
				1,
				3
			)
			local nameHeightPx = Nameplates.roleLineTopPx(nameTextSizePx, nameLines)
			local secondaryLines = math.clamp(
				if wrappedSecondaryHeight ~= nil
					then math.ceil(wrappedSecondaryHeight / secondaryTextSizePx)
					else math.ceil(math.max(secondaryWidthPx - NAME_HORIZONTAL_PADDING_PX, 1) / resolvedWidthPx),
				1,
				2
			)
			local secondaryHeightPx = if secondaryLine ~= nil
				then secondaryLines * (secondaryTextSizePx + SECONDARY_GAP_PX)
				else 0
			return {
				widthPx = resolvedWidthPx,
				heightPx = math.min(math.max(toneStyle.heightPx, nameHeightPx + secondaryHeightPx), maxPlateHeight),
				nameHeightPx = nameHeightPx,
				nameTextSizePx = nameTextSizePx,
				nameLines = nameLines,
				secondaryTextSizePx = secondaryTextSizePx,
				secondaryHeightPx = secondaryHeightPx,
				secondaryLine = secondaryLine,
			}
		end,
	})
end

function Nameplates.admitsToScreen(admission: Admission): boolean
	return admission.visibleAtDistance and (admission.focused or not admission.occluded)
end

function Nameplates.screen(config: ScreenConfig): Screen
	local place = Labels.create(config).placementForScreen
	return table.freeze({
		placementForScreen = function(
			plates: { ScreenPlate },
			hudReserves: { ScreenRect }?,
			topbarFloorY: number?,
			screenBounds: ScreenRect?
		): { [string]: ScreenPlacement }
			local focused: { ScreenPlate } = {}
			local ambient: { ScreenPlate } = {}
			for _, plate in plates do
				table.insert(
					if (plate.priority or config.defaultPriority) >= config.focusPriority then focused else ambient,
					plate
				)
			end
			local result = place(focused, nil, topbarFloorY, screenBounds)
			local occupied = table.clone(hudReserves or {})
			for _, plate in focused do
				local placement = result[plate.id]
				if placement ~= nil and not placement.collapsed then
					table.insert(occupied, placement.rect)
				end
			end
			for id, placement in place(ambient, occupied, topbarFloorY, screenBounds) do
				result[id] = placement
			end
			return result
		end,
	})
end

function Nameplates.sightCache(refreshSeconds: number?): SightCache
	local interval = refreshSeconds or Nameplates.SIGHT_REFRESH_SECONDS
	local entries: { [string]: { at: number, probed: boolean, sight: Sight } } = {}
	local count = 0
	return table.freeze({
		read = function(id: string, probed: boolean, now: number, measure: () -> Sight): Sight
			local entry = entries[id]
			if entry == nil or entry.probed ~= probed or now - entry.at >= interval then
				local stagger = if entry == nil then (#id % STAGGER_SLOTS) * (interval / STAGGER_SLOTS) else 0
				if entry == nil then
					count += 1
				end
				entry = { at = now - stagger, probed = probed, sight = measure() }
				entries[id] = entry
			end
			return entry.sight
		end,
		prune = function(seen: { [string]: boolean })
			for id in entries do
				if not seen[id] then
					entries[id] = nil
					count -= 1
				end
			end
		end,
		size = function(): number
			return count
		end,
	})
end

local function sameKey(left: { number }, right: { number }): boolean
	if #left ~= #right then
		return false
	end
	for index, value in left do
		if math.abs(value - right[index]) > EPSILON then
			return false
		end
	end
	return true
end

function Nameplates.passGate(movingInterval: number?, stillInterval: number?): PassGate
	local moving = movingInterval or Nameplates.MOVING_INTERVAL_SECONDS
	local still = stillInterval or Nameplates.STILL_INTERVAL_SECONDS
	local lastAt: number? = nil
	local lastKey: { number } = {}
	return table.freeze({
		due = function(now: number, key: { number }, forced: boolean): boolean
			local previous = lastAt
			if forced or previous == nil or now - previous >= (if sameKey(lastKey, key) then still else moving) then
				lastAt, lastKey = now, table.clone(key)
				return true
			end
			return false
		end,
	})
end

return table.freeze(Nameplates)
