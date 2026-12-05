--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./engagement")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("engagement", function()
		it("matches each group once in input order across sides", function()
			local resolved = ""
			local count = Module.step({ "a1", "a2", "b1", "b2" }, {
				side = function(id: string)
					return string.sub(id, 1, 1)
				end,
				eligible = function(_left: string, _right: string)
					return true
				end,
				resolve = function(left: string, right: string)
					resolved ..= left .. right
				end,
			})
			expect(count):toBe(2)
			expect(resolved):toBe("a1b1a2b2")
		end)
		it("retains reachable engagements before distributing unclaimed members", function()
			local attackers: { Module.Fighter } = {
				{ id = "c", pos = { x = 0, z = 0 } },
				{ id = "b", pos = { x = 0, z = 0 }, targetId = "far" },
				{ id = "a", pos = { x = 0, z = 0 }, targetId = "far" },
			}
			local rivals: { Module.Fighter } = {
				{ id = "far", pos = { x = 5, z = 0 } },
				{ id = "near", pos = { x = 1, z = 0 }, targetId = "a" },
			}
			local assigned = Module.assignTargets(attackers, rivals, 10)
			expect(assigned.a):toBe("near")
			expect(assigned.b):toBe("far")
			expect(assigned.c):toBe("near")
			expect(attackers[1].id):toBe("c")
			expect(next(Module.assignTargets(attackers, {}, 10))):toBeNil()
			expect(next(Module.assignTargets(attackers, rivals, 1))):toBeNil()
		end)

		it("breaks score ties by id and uses the supplied lateral preference", function()
			local attackers: { Module.Fighter } = { { id = "a", pos = { x = 0, z = 0 } } }
			local rivals: { Module.Fighter } = {
				{ id = "y", pos = { x = 0, z = 2 } },
				{ id = "x", pos = { x = 2, z = 0 } },
			}
			expect(Module.assignTargets(attackers, rivals, 5).a):toBe("x")
			expect(Module.assignTargets(attackers, rivals, 5, { x = 1, z = 0 }, 1).a):toBe("y")
		end)
	end)
end
