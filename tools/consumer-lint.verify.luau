--!strict

local Bdd = require("@verify/src/bdd")
local Rule = require("../src/checks/lint-rules/play_boundaries")
local Verify = require("@verify/src/core")
local parser = require("@std/syntax/parser")
local path = require("@std/path")

local function lint(source: string, file: string?, context: unknown?)
	return Rule.lint(parser.parse(source).root, if file ~= nil then path.parse(file) else nil, context)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	it("respects context.options.allow path and glob exemptions", function()
		local source = 'local event = Instance.new("RemoteEvent")\nevent:FireServer(payload)\n'
		local context = {
			options = { allow = { "src/client/remotes.luau", "src/host/**", "src/adapters/*.luau" } },
		}
		local cases: { [string]: number } = {
			["src/client/remotes.luau"] = 0,
			["/repo/src/client/remotes.luau"] = 0,
			["src/host/net/bridge.luau"] = 0,
			["src/adapters/input.luau"] = 0,
			["src/adapters/nested/input.luau"] = 2,
			["src/client/hud.luau"] = 2,
		}
		for file, expected in cases do
			expect(#lint(source, file, context)):toBe(expected)
		end
	end)

	it("allows service type checks while reporting acquisition and channel checks", function()
		local hits = lint([[
			assert(memory:IsA("MemoryStoreService"))
			assert(bus:IsA("MessagingService"))
			game:GetService("MemoryStoreService"):GetHashMap(name)
			game:FindService("MessagingService")
			event:IsA("RemoteEvent")
		]])
		expect(#hits):toBe(4)
		for index, category in { "cross-server", "cross-server", "cross-server", "remote" } do
			expect(hits[index].category):toBe(category)
		end
	end)

	describe("Play consumer boundaries", function()
		it("requires adapters for raw transport, input and storage", function()
			local hits = lint([[
				local event = Instance.new("RemoteEvent")
				local rpc = Instance.new("RemoteFunction")
				event:FireServer(payload)
				rpc.OnServerInvoke = invoke
				game:GetService("UserInputService").InputBegan:Connect(handler)
				game:GetService("ContextActionService"):BindAction(key, callback)
				game:GetService("DataStoreService"):GetDataStore(name)
				local memory = game:GetService("MemoryStoreService")
				local bus = game:GetService("MessagingService")
			]])
			expect(#hits):toBe(12)
			expect(hits[1].message):toContain("remote-events.transport")
			expect(hits[3].message):toContain("client's host adapter")
			for index, category in { [3] = "remote", [5] = "input", [9] = "store", [11] = "cross-server" } do
				expect(hits[index].category):toBe(category)
			end
			expect(#lint([[
				local transport = RemoteEvents.transport(host)
				local mounted = Contexts.mount(plan, surfaces, phases)
				local store = Store.new(backend)
				return transport, mounted, store, Lease, "RemoteEvent"
			]])):toBe(0)
		end)
	end)
end
