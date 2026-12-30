--!strict

local Bdd = require("@verify/src/bdd")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("value", function()
		it("copies bounded dense arrays and refuses oversized, sparse and mixed records", function()
			local source = { "a", "b" }
			local copied = assert(Value.dense(source, 2))
			Spec.is(copied == source, false, copied[2], "b", Value.dense(source, 1), nil)
			Spec.is(Value.dense({ [1000000] = true }, 2), nil, Value.dense({ [2] = true }, 2), nil)
			Spec.is(Value.dense({ [1] = true, extra = true }, 2), nil, Value.dense({}, -1), nil)
			Spec.is(#assert(Value.dense({}, 0)), 0, Value.dense(setmetatable({ 1 }, {}), 1), nil)
			expect(assert(Value.dense(setmetatable({ 1 }, {}), 1, false))[1]):toBe(1)
		end)
		it("keeps permissive field copies separate from plain-record admission", function()
			local original = setmetatable({ held = 1 }, { __index = { virtual = 2 } })
			local fields = assert(Value.raw(original))
			expect(Value.hasMetatable(original)):toBe(true)
			original.held = 2
			Spec.is(fields.held, 1, fields.virtual, nil, Value.hasMetatable(fields), false)
			expect(Value.record(original, { held = true }, true)):toBe(nil)
			expect(Value.record(fields, { held = true }, true) ~= nil):toBe(true)
		end)
		it("accepts only finite numbers", function()
			local accepted: { unknown } = { 0, -0.5, 1e308, -1e308, 2 ^ 53 }
			for _, value in accepted do
				expect(Value.finite(value)):toBe(true)
			end
			local refused: { unknown } = { math.nan, math.huge, -math.huge, "1", true, {}, nil }
			for _, value in refused do
				expect(Value.finite(value)):toBe(false)
			end
		end)

		it("accepts only strings with content", function()
			Spec.is(Value.nonempty("a"), true, Value.nonempty(" "), true)
			local refused: { unknown } = { "", 1, true, {}, nil }
			for _, value in refused do
				expect(Value.nonempty(value)):toBe(false)
			end
		end)

		it("keeps whole numbers inside their bounds", function()
			Spec.is(Value.whole(3, 1, 5), 3, Value.whole(0, 1, 5), nil, Value.whole(1.5, 1, 5), nil)
			expect(Value.whole(math.huge, 1, math.huge)):toBeNil()
			expect(Value.whole(math.nan, -math.huge, math.huge)):toBeNil()
		end)
	end)
end
