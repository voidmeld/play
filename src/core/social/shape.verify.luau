--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./shape")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local Shape = Module
	describe("shape", function()
		it("keeps optional allowed fields distinct from exact plain records", function()
			local fields = { id = true, active = true }
			Spec.is(Shape.onlyFields({}, fields), true, Shape.exact({}, fields), false)
			Spec.is(Shape.onlyFields({ id = "x" }, fields), true, Shape.exact({ id = "x" }, fields), false)
			expect((Shape.exact({ id = "x", active = false }, fields))):toBe(true)
			expect((Shape.onlyFields({ extra = true }, fields))):toBe(false)
			Spec.is(Shape.onlyFields({ [1] = "x" }, fields), false, Shape.onlyFields(false, fields), false)
			local virtual = setmetatable({ id = "x" }, { __index = { active = true } })
			Spec.is(Shape.onlyFields(virtual, fields), true, Shape.exact(virtual, fields), false)
			local guarded = setmetatable({}, {
				__iter = function(): never
					error("exact records must reject metatables before iteration")
				end,
			})
			expect((Shape.exact(guarded, fields))):toBe(false)
		end)

		it("recognizes every dense prefix and refuses holes and invalid keys", function()
			for mask = 0, 255 do
				local rows: { [number]: boolean } = {}
				local expected = 0
				for index = 1, 8 do
					if bit32.band(mask, bit32.lshift(1, index - 1)) ~= 0 then
						rows[index] = false
						expected += 1
					end
				end
				local length = if mask == 2 ^ expected - 1 then expected else nil
				expect((Shape.denseLength(rows))):toBe(length)
				for maximum = 0, 8 do
					expect((Shape.dense(rows, maximum))):toBe(
						if length ~= nil and length <= maximum then length else nil
					)
				end
			end
			local invalidKeys: { string | number } = { "1", 0, -1, 1.5, math.huge }
			for _, key in invalidKeys do
				Spec.is(Shape.denseLength({ [key] = true }), nil, Shape.dense({ [key] = true }, 8), nil)
			end
			expect((Shape.denseLength(false))):toBe(nil)
			local virtual = setmetatable({ [1] = true, [3] = true }, {
				__index = function(): boolean
					return false
				end,
			})
			Spec.is(Shape.denseLength(virtual), 2, Shape.dense(virtual, 8), nil)
		end)

		it("preserves value-only freezing while the key-aware variant freezes both", function()
			local key = { nested = {} }
			local child = { nested = {} }
			local root = { [key] = child, alias = child }
			Spec.is(Shape.freezeDeep(root), root, table.isfrozen(root), true)
			Spec.is(table.isfrozen(child.nested), true, table.isfrozen(key), false)
			expect((table.isfrozen(key.nested))):toBe(false)
			local keyed = { [key] = child }
			Spec.is(Shape.freezeDeepWithKeys(keyed), keyed, table.isfrozen(keyed), true)
			Spec.is(table.isfrozen(key), true, table.isfrozen(key.nested), true, keyed[key], child)
		end)

		it("returns scalars and frozen roots unchanged without walking their children", function()
			type Freeze = (unknown) -> unknown
			local freezers: { Freeze } = {
				function(value: unknown): unknown
					return Shape.freezeDeep(value)
				end,
				function(value: unknown): unknown
					return Shape.freezeDeepWithKeys(value)
				end,
			}
			for _, freeze in freezers do
				Spec.is(freeze(nil), nil, freeze(false), false, freeze("value"), "value")
				local key, child = {}, {}
				local root = table.freeze({ [key] = child })
				Spec.is(freeze(root), root, table.isfrozen(key), false, table.isfrozen(child), false)
			end
		end)

		it("keeps iterator behavior and does not freeze the metatable", function()
			local key, child = {}, {}
			local visits = 0
			local meta = {
				__iter = function()
					visits += 1
					return next, { [key] = child }
				end,
			}
			local root = setmetatable({}, meta)
			Shape.freezeDeepWithKeys(root)
			Spec.is(visits, 1, table.isfrozen(key), true, table.isfrozen(child), true)
			expect((table.isfrozen(meta))):toBe(false)
			Shape.freezeDeepWithKeys(root)
			expect(visits):toBe(1)
		end)
	end)
end
