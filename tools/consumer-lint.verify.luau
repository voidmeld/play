--!strict

local Bdd = require("@verify/src/bdd")
local Rule = require("../src/checks/lint-rules/play_boundaries")
local Verify = require("@verify/src/core")
local parser = require("@std/syntax/parser")
local path = require("@std/path")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	it("respects context.options.allow path and glob exemptions", function()
		local ast = parser.parse([[
			local event = Instance.new("RemoteEvent")
			event:FireServer(payload)
		]]).root
		local context = {
			options = {
				allow = {
					"src/client/remotes.luau",
					"src/host/**",
					"src/adapters/*.luau",
				},
			},
		}
		expect(#Rule.lint(ast, path.parse("src/client/remotes.luau"), context)):toBe(0)
		expect(#Rule.lint(ast, path.parse("/repo/src/client/remotes.luau"), context)):toBe(0)
		expect(#Rule.lint(ast, path.parse("src/host/net/bridge.luau"), context)):toBe(0)
		expect(#Rule.lint(ast, path.parse("src/adapters/input.luau"), context)):toBe(0)
		expect(#Rule.lint(ast, path.parse("src/adapters/nested/input.luau"), context)):toBe(2)
		expect(#Rule.lint(ast, path.parse("src/client/hud.luau"), context)):toBe(2)
	end)

	it("allows service type checks while reporting acquisition and channel checks", function()
		local hits = Rule.lint(
			parser.parse([[
				assert(memory:IsA("MemoryStoreService"))
				assert(bus:IsA("MessagingService"))
				game:GetService("MemoryStoreService"):GetHashMap(name)
				game:FindService("MessagingService")
				event:IsA("RemoteEvent")
			]]).root,
			nil
		)
		expect(#hits):toBe(4)
		expect(hits[1].category):toBe("cross-server")
		expect(hits[2].category):toBe("cross-server")
		expect(hits[3].category):toBe("cross-server")
		expect(hits[4].category):toBe("remote")
	end)

	describe("Play consumer boundaries", function()
		it("requires adapters for raw transport, input and storage", function()
			local hits = Rule.lint(
				parser.parse([[
				local event = Instance.new("RemoteEvent")
				local rpc = Instance.new("RemoteFunction")
				event:FireServer(payload)
				rpc.OnServerInvoke = invoke
				game:GetService("UserInputService").InputBegan:Connect(handler)
				game:GetService("ContextActionService"):BindAction(key, callback)
				game:GetService("DataStoreService"):GetDataStore(name)
				local memory = game:GetService("MemoryStoreService")
				local bus = game:GetService("MessagingService")
			]]).root,
				nil
			)
			expect(#hits):toBe(12)
			expect(hits[1].message):toContain("remote-events.transport")
			expect(hits[3].message):toContain("client's host adapter")
			expect(hits[3].category):toBe("remote")
			expect(hits[5].category):toBe("input")
			expect(hits[9].category):toBe("store")
			expect(hits[11].category):toBe("cross-server")
			expect(#Rule.lint(
				parser.parse([[
				local transport = RemoteEvents.transport(host)
				local mounted = Contexts.mount(plan, surfaces, phases)
				local store = Store.new(backend)
				return transport, mounted, store, Lease, "RemoteEvent"
			]]).root,
				nil
			)):toBe(0)
		end)
	end)
end
