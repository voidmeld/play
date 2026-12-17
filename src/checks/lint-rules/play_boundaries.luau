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

local function lint(root: syntax.CstStatBlock, file: path.Path?): { Finding }
	local findings: { Finding } = {}
	local function report(location: syntax.Span, category: string, message: string)
		table.insert(findings, {
			lintname = NAME,
			category = category,
			sourcepath = file,
			location = location,
			message = message,
			severity = ERROR,
		})
	end
	local walk = visitor.create()
	walk.visitTypeTypeof = function()
		return false
	end
	local function check(key: string?, location: syntax.Span)
		if key == "OnClientEvent" or key == "OnClientInvoke" or key == "FireServer" or key == "InvokeServer" then
			report(
				location,
				"remote",
				"Keep client channel calls in the client's host adapter; Play's network adapters admit them on the server."
			)
		elseif
			key == "RemoteEvent"
			or key == "RemoteFunction"
			or key == "UnreliableRemoteEvent"
			or key == "OnServerEvent"
			or key == "OnServerInvoke"
			or key == "FireClient"
			or key == "FireAllClients"
			or key == "InvokeClient"
		then
			report(
				location,
				"remote",
				"Use the Play network adapter (remote-events.transport or remote-admission.new)."
			)
		elseif
			key == "UserInputService"
			or key == "ContextActionService"
			or key == "BindAction"
			or key == "BindActionAtPriority"
			or key == "InputBegan"
			or key == "InputChanged"
			or key == "InputEnded"
		then
			report(
				location,
				"input",
				"Use input-contexts.mount and input-bindings.forContext, or delegate UI input to Facet controls."
			)
		elseif key == "DataStoreService" or key == "GetDataStore" or key == "GetOrderedDataStore" then
			report(
				location,
				"store",
				"Supply the budgeted host to Play persistence/store.new inside the storage adapter."
			)
		elseif
			key == "MemoryStoreService"
			or key == "MessagingService"
			or key == "GetHashMap"
			or key == "GetSortedMap"
			or key == "GetQueue"
		then
			report(
				location,
				"cross-server",
				"Bind cross-server operations in a host adapter. Use Play kernel/store.confirm for durable readback and kernel/lease for fencing."
			)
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
		local lookup = method == "GetService"
			or method == "FindService"
			or method == "IsA"
			or method == "new"
			or method == "create"
			or method == "FindFirstChildOfClass"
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
