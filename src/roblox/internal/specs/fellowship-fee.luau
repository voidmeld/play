--!strict

local Formations = require("../../social-formation")
local Transfer = require("../../profile-transfer")

return function()
	local balances: { [number]: number } = { [1] = 50 }
	local held: { [string]: boolean } = {}
	local committed: { [string]: boolean } = {}
	local refunded: { [string]: boolean } = {}
	local faults: { hold: boolean, commit: boolean, refund: string? } = { hold = false, commit = false }
	local port: Formations.FeePort = {
		hold = function(id: number, key: string): Transfer.Result
			if held[key] then
				return { ok = true, outcome = "replayed" }
			end
			if (balances[id] or 0) < 7 then
				return { ok = false, outcome = "rejected", reason = "coin_insufficient" }
			end
			balances[id] -= 7
			held[key] = true
			if faults.hold then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			return { ok = true, outcome = "committed" }
		end,
		commit = function(_id: number, key: string): Transfer.Result
			if faults.commit then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			committed[key] = true
			return { ok = true, outcome = "committed" }
		end,
		refund = function(id: number, key: string): Transfer.Result
			if faults.refund ~= nil then
				return { ok = false, outcome = "not_durable", reason = faults.refund }
			end
			if refunded[key] then
				return { ok = true, outcome = "replayed" }
			end
			if not held[key] then
				return { ok = false, outcome = "rejected", reason = "fee_not_held" }
			end
			if committed[key] then
				return { ok = false, outcome = "rejected", reason = "fee_committed" }
			end
			balances[id] += 7
			refunded[key] = true
			return { ok = true, outcome = "committed" }
		end,
	}
	return { port = port, balances = balances, faults = faults }
end
