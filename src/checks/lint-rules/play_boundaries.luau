--!strict

local ERROR: "error" = "error"
local NAME = "play_boundaries"
local path = require("@std/path")
local syntax = require("@std/syntax")
local visitor = require("@std/syntax/visitor")

type Finding = {
	lintname: string,
	category: string,
	sourcepath: path.Path?,
	location: syntax.Span,
	message: string,
	severity: "error",
}

type Boundary = { read category: string, read message: string, read keys: { string } }

local BOUNDARIES: { Boundary } = {
	{
		category = "remote",
		message = "Keep client channel calls in the client's host adapter; Play's network adapters admit them on the server.",
		keys = { "OnClientEvent", "OnClientInvoke", "FireServer", "InvokeServer" },
	},
	{
		category = "remote",
		message = "Use the Play network adapter (remote-events.transport or remote-admission.new).",
		keys = {
			"RemoteEvent",
			"RemoteFunction",
			"UnreliableRemoteEvent",
			"OnServerEvent",
			"OnServerInvoke",
			"FireClient",
			"FireAllClients",
			"InvokeClient",
		},
	},
	{
		category = "input",
		message = "Use input-contexts.mount and input-bindings.forContext, or delegate UI input to Facet controls.",
		keys = {
			"UserInputService",
			"ContextActionService",
			"BindAction",
			"BindActionAtPriority",
			"InputBegan",
			"InputChanged",
			"InputEnded",
		},
	},
	{
		category = "store",
		message = "Supply the budgeted host to Play persistence/store.new inside the storage adapter.",
		keys = { "DataStoreService", "GetDataStore", "GetOrderedDataStore" },
	},
	{
		category = "cross-server",
		message = "Bind cross-server operations in a host adapter. Use Play kernel/store.confirm for durable readback and kernel/lease for fencing.",
		keys = { "MemoryStoreService", "MessagingService", "GetHashMap", "GetSortedMap", "GetQueue" },
	},
}
local boundaryOf: { [string]: Boundary } = {}
for _, boundary in BOUNDARIES do
	for _, key in boundary.keys do
		boundaryOf[key] = boundary
	end
end
local LOOKUPS: { [string]: boolean } = {
	GetService = true,
	FindService = true,
	IsA = true,
	new = true,
	create = true,
	FindFirstChildOfClass = true,
}

local function nameOf(expr: syntax.CstExpr): string?
	if expr.tag == "global" then
		return expr.name.text
	elseif expr.tag == "local" then
		return expr.token.text
	elseif expr.tag == "indexname" then
		return expr.index.text
	elseif expr.tag == "index" and expr.index.tag == "string" then
		return expr.index.value.text
	elseif expr.tag == "group" then
		return nameOf(expr.expression)
	end
	return nil
end

local function toSlashes(value: string): string
	local normalized = string.gsub(value, "\\", "/")
	local trimmed = string.gsub(normalized, "^%./", "")
	return trimmed
end

local function matchesPattern(actual: string, entry: string): boolean
	local wanted = toSlashes(entry)
	if wanted == "" then
		return false
	end
	if string.sub(wanted, -3) == "/**" then
		local prefix = string.sub(wanted, 1, -3)
		return string.sub(actual, 1, #prefix) == prefix or string.find(actual, "/" .. prefix, 1, true) ~= nil
	end
	if string.sub(wanted, -1) == "/" then
		return string.sub(actual, 1, #wanted) == wanted or string.find(actual, "/" .. wanted, 1, true) ~= nil
	end
	if string.find(wanted, "[%*%?]") ~= nil then
		local escaped = string.gsub(wanted, "([%^%$%(%)%%%.%[%]%+%-])", "%%%1")
		local withDouble = string.gsub(escaped, "%*%*", "\0")
		local withSingle = string.gsub(withDouble, "%*", "[^/]*")
		local withAny = string.gsub(withSingle, "%?", "[^/]")
		local pattern = string.gsub(withAny, "%z", ".*")
		return string.match(actual, "^" .. pattern .. "$") ~= nil or string.match(actual, "/" .. pattern .. "$") ~= nil
	end
	return actual == wanted or string.sub(actual, -(#wanted + 1)) == "/" .. wanted
end

local function entryOf(value: unknown, name: string): unknown
	if type(value) == "table" then
		for key, entry in value do
			if key == name then
				return entry
			end
		end
	end
	return nil
end

local function isAllowed(file: path.Path?, context: unknown?): boolean
	local allow = entryOf(entryOf(context, "options"), "allow")
	if file == nil or type(allow) ~= "table" then
		return false
	end
	local actual = toSlashes(tostring(file))
	for _, entry in allow do
		if type(entry) == "string" and matchesPattern(actual, entry) then
			return true
		end
	end
	return false
end

local function lint(root: syntax.CstStatBlock, file: path.Path?, context: unknown?): { Finding }
	if isAllowed(file, context) then
		return {}
	end
	local findings: { Finding } = {}
	local walk = visitor.create()
	walk.visitTypeTypeof = function()
		return false
	end
	local function check(key: string?, location: syntax.Span)
		local boundary = if key ~= nil then boundaryOf[key] else nil
		if boundary ~= nil then
			table.insert(findings, {
				lintname = NAME,
				category = boundary.category,
				sourcepath = file,
				location = location,
				message = boundary.message,
				severity = ERROR,
			})
		end
	end
	local function member(node: syntax.CstExprIndexName | syntax.CstExprIndexExpr): boolean
		check(nameOf(node), node.location)
		return true
	end
	walk.visitExprIndexName = member
	walk.visitExprIndexExpr = member
	walk.visitExprGlobal = function(node: syntax.CstExprGlobal): boolean
		check(node.name.text, node.location)
		return true
	end
	walk.visitExprCall = function(call: syntax.CstExprCall): boolean
		local method = nameOf(call.func)
		local lookup = method ~= nil and LOOKUPS[method] == true
		local signal = method == "connect" or method == "on"
		local arg = call.arguments[if signal then 2 else 1]
		if (lookup or signal) and arg and arg.tag == "string" then
			if method == "IsA" and (arg.value.text == "MemoryStoreService" or arg.value.text == "MessagingService") then
				return true
			end
			check(arg.value.text, arg.location)
		end
		return true
	end
	visitor.visitBlock(root, walk)
	return findings
end

return table.freeze({ name = NAME, lint = lint })
