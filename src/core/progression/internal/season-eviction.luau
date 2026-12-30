--!strict
--!native

type State = {
	read seasonId: string,
	read endsAtSec: number,
	read earnedTier: number,
	read claimedTiers: { [string]: boolean },
}

local function fullyClaimed(state: State): boolean
	for tier = 1, state.earnedTier do
		if not state.claimedTiers[tostring(tier)] then
			return false
		end
	end
	return true
end

local function evictsBefore(candidate: State, chosen: State): boolean
	local candidateClaimed, chosenClaimed = fullyClaimed(candidate), fullyClaimed(chosen)
	if candidateClaimed ~= chosenClaimed then
		return candidateClaimed
	elseif candidate.endsAtSec ~= chosen.endsAtSec then
		return candidate.endsAtSec < chosen.endsAtSec
	end
	return candidate.seasonId < chosen.seasonId
end

return function(tracks: { read [string]: State }, protected: { [string]: boolean }, nowSec: number): string?
	local chosen: State? = nil
	for _, state in tracks do
		if
			protected[state.seasonId] ~= true
			and state.endsAtSec <= nowSec
			and (chosen == nil or evictsBefore(state, chosen))
		then
			chosen = state
		end
	end
	return if chosen == nil then nil else chosen.seasonId
end
