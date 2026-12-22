--!strict
local Bdd = require("@verify/src/bdd")
local Locomotion = require("./locomotion")
local Verify = require("@verify/src/core")

local CONFIG: Locomotion.Config = {
	gaits = { { name = "idle", speed = 0 }, { name = "walk", speed = 0.5 }, { name = "run", speed = 10 } },
	settle = 0.15,
}

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("motion locomotion", function()
		it("picks the fastest gait the speed reaches", function()
			expect(Locomotion.classify(CONFIG, 0)):toBe "idle"
			expect(Locomotion.classify(CONFIG, 0.4)):toBe "idle"
			expect(Locomotion.classify(CONFIG, 0.5)):toBe "walk"
			expect(Locomotion.classify(CONFIG, 9.9)):toBe "walk"
			expect(Locomotion.classify(CONFIG, 16)):toBe "run"
		end)

		it("holds a gait through a brief flicker and switches once the new gait settles", function()
			local state = Locomotion.new(CONFIG)
			expect(Locomotion.step(CONFIG, state, 6, 0)):toBe "walk"
			expect(Locomotion.step(CONFIG, state, 12, 0.05)):toBe "walk"
			expect(Locomotion.step(CONFIG, state, 6, 0.1)):toBe "walk"
			expect(Locomotion.step(CONFIG, state, 12, 0.2)):toBe "walk"
			expect(Locomotion.step(CONFIG, state, 12, 0.3)):toBe "run"
		end)

		it("chooses the gait held longest when the settle time passes", function()
			local state = Locomotion.new(CONFIG)
			Locomotion.step(CONFIG, state, 6, 0)
			Locomotion.settle(CONFIG, state, "jump", 0.02)
			Locomotion.settle(CONFIG, state, "fall", 0.12)
			expect(Locomotion.settle(CONFIG, state, "jump", 0.16)):toBe "fall"
		end)

		it("returns to rest at once", function()
			local state = Locomotion.new(CONFIG)
			Locomotion.step(CONFIG, state, 12, 0)
			expect(Locomotion.step(CONFIG, state, 0, 0.01)):toBe "idle"
		end)

		it("refuses gaits that do not rise in speed", function()
			expect(function()
				Locomotion.new({ gaits = { { name = "run", speed = 10 }, { name = "walk", speed = 1 } }, settle = 0 })
			end):toThrow "locomotion_gaits_must_rise_in_speed"
		end)
	end)
end
