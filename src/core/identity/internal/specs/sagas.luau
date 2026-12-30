--!strict

local Spec = require("../../../../../tools/fixtures/spec")

type State = {
	read userId: number,
	read operationId: string,
	read fingerprint: string,
	read characterId: string,
	read displayName: string,
	read revision: number,
	read fence: number,
}
export type Patch = { [string]: unknown }
export type Refusal = { read patch: Patch, read reason: string }

local function event(state: State, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({ expectedRevision = state.revision, expectedFence = state.fence }, patch or {})
end

local function receipt(state: State, flag: string, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({
		operationId = state.operationId,
		fingerprint = state.fingerprint,
		characterId = state.characterId,
		revision = state.revision,
		fence = state.fence,
		[flag] = true,
	}, patch or {})
end

local function claim(state: State, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({
		displayName = state.displayName,
		userId = state.userId,
		characterId = state.characterId,
		claimedAtUnix = 50,
		schemaVersion = 1,
	}, patch or {})
end

local function receiptRefusals(state: State, flag: string): { Refusal }
	return {
		{ patch = { operationId = "operation.other" }, reason = "foreign_collision" },
		{ patch = { characterId = "character.other" }, reason = "foreign_collision" },
		{ patch = { revision = state.revision + 1 }, reason = "future_readback" },
		{ patch = { fence = state.fence + 1 }, reason = "future_readback" },
		{ patch = { revision = state.revision - 1 }, reason = "readback_mismatch" },
		{ patch = { [flag] = false }, reason = "readback_mismatch" },
	}
end

local function acquired(state: State, leaseRevision: number): { [unknown]: unknown }
	local fence = state.fence + 1
	local readback = receipt(state, "acquired", {
		revision = state.revision + 1,
		fence = fence,
		leaseRevision = leaseRevision,
	})
	return event(state, { fence = fence, leaseRevision = leaseRevision, readback = readback })
end

return table.freeze({
	event = event,
	receipt = receipt,
	claim = claim,
	receiptRefusals = receiptRefusals,
	acquired = acquired,
})
