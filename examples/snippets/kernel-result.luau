--!strict

local Result = require("@play/src/kernel/result")

local function halve(amount: number): Result.Result<number>
	if amount % 2 ~= 0 then
		return Result.fail("amount_odd", tostring(amount))
	end
	return Result.ok(amount / 2)
end

local even = halve(8)
assert(even.ok and even.value == 4 and Result.reason(even) == nil)
local odd = halve(7)
assert(not odd.ok and odd.reason == "amount_odd" and odd.detail == "7")
assert(Result.reason(odd) == "amount_odd")
assert(Result.unwrap(even) == 4)
local raised, message = pcall(Result.unwrap, odd)
assert(not raised and string.find(tostring(message), "amount_odd", 1, true) ~= nil)

local absent: Result.Result<string?> = Result.ok(nil)
assert(absent.ok and Result.unwrap(absent) == nil)
