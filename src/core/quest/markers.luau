--!strict
--!native

export type QuestStatus = string

export type MarkerState = "turnIn" | "available" | "inProgress" | "notCurrentlyAcceptable"

export type QuestEntry = {
	status: QuestStatus,
	available: boolean,
}

export type Config = {
	aliases: { [string]: string },
	completedStatus: string,
	inProgressStatus: string,
	unstartedStatus: string,
}
local RANKS: { [string]: number } = { turnIn = 4, available = 3, inProgress = 2, notCurrentlyAcceptable = 1 }
local System = {}
function System.markers(config: Config)
	local function stateForEntry(entry: QuestEntry): MarkerState?
		local status = config.aliases[entry.status] or entry.status
		if status == config.completedStatus then
			return "turnIn"
		elseif status == config.inProgressStatus then
			return "inProgress"
		elseif status == config.unstartedStatus then
			return if entry.available then "available" else "notCurrentlyAcceptable"
		end
		return nil
	end

	local function stateForGiver(entries: { QuestEntry }): MarkerState?
		local bestRank = 0
		local best: MarkerState? = nil
		for _, entry in entries do
			local state: MarkerState? = stateForEntry(entry)
			local stateRank = if state ~= nil then RANKS[state] else 0
			if stateRank > bestRank then
				best, bestRank = state, stateRank
			end
		end
		return best
	end

	local function isActionable(state: MarkerState?): boolean
		return state == "turnIn" or state == "available"
	end

	local function shownState(state: MarkerState?, occluded: boolean, visibleAtDistance: boolean): MarkerState?
		return if occluded or not visibleAtDistance then nil else state
	end

	local function colorForState<T>(
		palette: {
			questTurnIn: T,
			questAvailable: T,
			questInProgress: T,
			questLocked: T,
		},
		state: MarkerState?
	): T
		if state == "turnIn" then
			return palette.questTurnIn
		elseif state == "available" then
			return palette.questAvailable
		elseif state == "inProgress" then
			return palette.questInProgress
		end
		return palette.questLocked
	end

	return table.freeze({
		stateForEntry = stateForEntry,
		stateForGiver = stateForGiver,
		isActionable = isActionable,
		shownState = shownState,
		colorForState = colorForState,
	})
end
return table.freeze(System)
