--!strict
local Bdd = require("@verify/src/bdd")
local Bindings = require("./input-bindings")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("input-bindings", function()
		test.it("takes one snapshot for context and device lookups and leaves the input mutable", function()
			local action: Bindings.Action<string> = {
				id = "jump",
				context = "world",
				keyboard = { "Space" },
				gamepad = "A",
				touch = "button",
				affordance = "Jump",
			}
			local actions = { action }
			local bindings = Bindings.create(actions, { A = "South" }, "Shift")
			table.clear(actions)
			test.expect(bindings.actions):toEqual({ action })
			test.expect(bindings.forContext("world")):toEqual({ action })
			test.expect(bindings.gamepadLabel("jump")):toBe("South")
			test.expect(bindings.matches("jump", "Space")):toBe(true)
		end)
	end)
end
