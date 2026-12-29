--!strict

local Denylist = require("@verify/src/checks/denylist")
export type Rule = Denylist.Rule

local function id(name: string): string
	return "%f[%w_]" .. name .. "%f[^%w_]"
end

local function addPatterns(out: { Rule }, patterns: { string }, why: string)
	for _, pattern in patterns do
		table.insert(out, { pattern = pattern, why = why })
	end
end

local function addIdentifiers(out: { Rule }, names: { string }, why: string)
	for _, name in names do
		table.insert(out, { pattern = id(name), why = why })
	end
end

local boundary: { Rule } = {}
addPatterns(boundary, { "@std/", "@lute/" }, "modules take host operations by injection")
addIdentifiers(
	boundary,
	{ "game", "workspace", "Instance", "RBXScriptSignal", "RBXScriptConnection", "Enum", "DataModel" },
	"core must not name a Roblox global"
)
addIdentifiers(boundary, {
	"Vector2",
	"Vector3",
	"CFrame",
	"UDim",
	"UDim2",
	"Color3",
	"BrickColor",
	"TweenInfo",
	"NumberSequence",
	"ColorSequence",
	"NumberRange",
	"Rect",
	"Region3",
	"PhysicalProperties",
}, "core must not name a Roblox datatype")
addIdentifiers(boundary, {
	"GetService",
	"ReplicatedStorage",
	"ReplicatedFirst",
	"RunService",
	"UserInputService",
	"TweenService",
	"Players",
	"StarterGui",
	"StarterPlayer",
	"SoundService",
	"ContextActionService",
	"CollectionService",
	"HttpService",
	"MarketplaceService",
	"GuiService",
}, "core must not name a Roblox service")
addPatterns(boundary, { "%.Parent%f[^%w_]" }, "core must reparent through host.insertChild/removeChild")
addPatterns(boundary, { id("Destroy") }, "core must release nodes through host.destroyNode")
addPatterns(boundary, { ":Connect%s*%(", "%f[%w_]Connect%s*%(" }, "core must subscribe through host.connectEvent")
addPatterns(boundary, { "%f[%w_]Disconnect%f[^%w_]" }, "core must unsubscribe through the returned unsubscribe")
addPatterns(boundary, { id("GetPropertyChangedSignal") }, "core must observe through the host observation capability")
addIdentifiers(boundary, { "WaitForChild", "FindFirstChild" }, "core must not traverse a host tree by name")
addPatterns(boundary, { id("IsA") }, "core must not interrogate host node classes")
addPatterns(
	boundary,
	{ "%f[%w_]tick%s*%(", "os%.clock", "os%.time", "os%.date" },
	"core must take time from an injected driver"
)
addPatterns(
	boundary,
	{ "task%.wait", "task%.spawn", "task%.defer", "task%.delay" },
	"core must not schedule on an ambient scheduler"
)
addPatterns(boundary, { "%f[%w_]wait%s*%(" }, "core must never yield on an ambient scheduler")
addPatterns(boundary, { id("script") }, "core must not assume a Roblox script instance")

local productMaterial: { Rule } = {}
addPatterns(productMaterial, { "rbxassetid://", "rbxthumb://" }, "product asset identifier")
addPatterns(productMaterial, { "%f[%w_]placeId%s*=%s*[1-9]" }, "product place identifier")
addPatterns(productMaterial, { "%f[%w_]universeId%s*=%s*[1-9]" }, "product universe identifier")

local canon: { Rule } = {}
addPatterns(canon, { "[Aa]rtinel" }, "game identity belongs in the adopter")
addPatterns(
	canon,
	{ "[Dd]ewmere", "[Ll]ightwood", "[Ff]rostgard", "[Ss]underfall" },
	"game destination belongs in the adopter"
)
addPatterns(canon, { "[Dd]awnmoor", "[Mm]istglen", "[Rr]imefell" }, "game faction belongs in the adopter")
addPatterns(canon, { "[Vv]eilward" }, "game class belongs in the adopter")
addPatterns(canon, { "ash_vigil", "lantern_watch", "moorward_circle" }, "game group name belongs in the adopter")

return { boundary = boundary, canon = canon, leakage = productMaterial, selfPath = "tools/checks-policy.luau" }
