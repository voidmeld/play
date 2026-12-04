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
	end)
end
