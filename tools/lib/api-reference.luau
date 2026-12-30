--!strict

local Parser = require("@std/syntax/parser")
local Surface = require("@verify/src/checks/surface")
local Syntax = require("@std/syntax/types")
local fs = require("@std/fs")

export type Reader = (path: string) -> string?

type Functions = { [string]: Syntax.CstExprFunction }
type Values = { [string]: Syntax.CstExpr }
type Location = { read beginLine: number, read beginColumn: number, read endLine: number, read endColumn: number }
type Module = {
	read source: string,
	read entry: string,
	read block: Syntax.CstStatBlock,
	read functions: Functions,
	read requires: { [string]: string },
	read locals: Values,
	read members: Values,
	read types: { [string]: Syntax.CstStatTypeAlias },
	read through: string?,
}

local lineCache: { [string]: { string } } = setmetatable({}, { __mode = "k" })

local function slice(source: string, location: Location): string
	local lines = lineCache[source]
	if lines == nil then
		lines = string.split(source, "\n")
		lineCache[source] = lines
	end
	if location.beginLine == location.endLine then
		return string.sub(lines[location.beginLine] or "", location.beginColumn, location.endColumn - 1)
	end
	local selected: { string } = {}
	for index = location.beginLine, location.endLine do
		local line = lines[index] or ""
		local first = if index == location.beginLine then location.beginColumn else 1
		local last = if index == location.endLine then location.endColumn - 1 else #line
		table.insert(selected, string.sub(line, first, last))
	end
	return table.concat(selected, "\n")
end

local COMPACT_RULES = {
	{ "[ \t]*\n[ \t]*", " " },
	{ "%(%s+", "(" },
	{ "%s+%)", ")" },
	{ ",%s*%)", ")" },
	{ "([=:,])%s*[|&]%s+", "%1 " },
	{ "%(%s*[|&]%s+", "(" },
}

local function compactOutside(chunk: string): string
	local text = chunk
	for _, pair in COMPACT_RULES do
		text = string.gsub(text, pair[1], pair[2])
	end
	repeat
		local nextText, changed = string.gsub(text, ",%s*}", " }")
		text = nextText
	until changed == 0
	return (string.gsub(text, "{%s+}", "{}"))
end

local function compact(text: string): string
	if string.find(text, "\n", 1, true) == nil then
		return text
	end
	local out: { string }, index, length = {}, 1, #text
	while index <= length do
		local quoteAt = string.find(text, "[\"']", index)
		if quoteAt == nil then
			table.insert(out, compactOutside(string.sub(text, index)))
			break
		end
		if quoteAt > index then
			table.insert(out, compactOutside(string.sub(text, index, quoteAt - 1)))
		end
		local quote, cursor = string.sub(text, quoteAt, quoteAt), quoteAt + 1
		while cursor <= length do
			local char = string.sub(text, cursor, cursor)
			if char == "\\" then
				cursor += 2
			elseif char == quote then
				break
			else
				cursor += 1
			end
		end
		table.insert(out, string.sub(text, quoteAt, cursor))
		index = cursor + 1
	end
	return (string.gsub(table.concat(out), "%s+$", ""))
end

local function signature(source: string, func: Syntax.CstExprFunction): string
	local ending = if func.returnAnnotation ~= nil then func.returnAnnotation.location else func.closeParens.location
	return compact(slice(source, {
		beginLine = func.functionKeyword.location.beginLine,
		beginColumn = func.functionKeyword.location.beginColumn,
		endLine = ending.endLine,
		endColumn = ending.endColumn,
	}))
end

local function functions(source: string, block: Syntax.CstStatBlock): Functions
	local out: Functions = {}
	for _, stat in block.statements do
		if stat.tag == "function" then
			local name = if stat.name.tag == "indexname"
				then stat.name.index.text
				else slice(source, stat.name.location)
			out[name] = stat.func
		elseif stat.tag == "localfunction" then
			out[stat.name.name.text] = stat.func
		end
	end
	return out
end

local function unwrapped(expr: Syntax.CstExpr): Syntax.CstExpr
	return if expr.tag == "call" and #expr.arguments == 1 then unwrapped(expr.arguments[1]) else expr
end

local function returnedTable(expr: Syntax.CstExpr): Syntax.CstExprTable?
	local inner = unwrapped(expr)
	return if inner.tag == "table" then inner else nil
end

type Operation = { read name: string, read declaration: string }

local function returns(source: string, func: Syntax.CstExprFunction, outer: Functions): { Operation }
	local scope = table.clone(outer)
	for name, value in functions(source, func.body) do
		scope[name] = value
	end
	local out: { Operation } = {}
	for _, stat in func.body.statements do
		if stat.tag ~= "return" then
			continue
		end
		for _, expr in stat.expressions do
			local record = returnedTable(expr)
			if record == nil then
				local name = slice(source, unwrapped(expr).location)
				for _, member in func.body.statements do
					if
						member.tag == "function"
						and member.name.tag == "indexname"
						and slice(source, member.name.expression.location) == name
					then
						table.insert(
							out,
							{ name = member.name.index.text, declaration = signature(source, member.func) }
						)
					end
				end
				continue
			end
			for _, item in record.entries do
				if item.kind ~= "record" then
					continue
				end
				local value = item.value
				local resolved = if value.tag == "function"
					then value
					elseif value.tag == "local" then scope[value["local"].name.text]
					else nil
				local declaration = if resolved ~= nil
					then signature(source, resolved)
					else compact(slice(source, value.location))
				table.insert(out, { name = item.key.text, declaration = declaration })
			end
		end
	end
	return out
end

local function required(source: string, expr: Syntax.CstExpr): string?
	if expr.tag ~= "call" or slice(source, expr.func.location) ~= "require" then
		return nil
	end
	local path = expr.arguments[1]
	return if path ~= nil and path.tag == "string" then path.value.text else nil
end

local function analyse(input: string, entry: string): Module
	local source = string.gsub(input, "\r\n", "\n")
	local block = Parser.parseBlock(source)
	local declared = functions(source, block)
	local requires: { [string]: string }, locals: Values, assigned: { [string]: Values } = {}, {}, {}
	local types: { [string]: Syntax.CstStatTypeAlias } = {}
	for _, stat in block.statements do
		if stat.tag == "local" and #stat.variables == 1 and #stat.values == 1 then
			local name = stat.variables[1].name.text
			locals[name], requires[name] = stat.values[1], required(source, stat.values[1])
		elseif stat.tag == "typealias" and stat.isExported then
			types[stat.name.text] = stat
		elseif stat.tag == "assign" and #stat.variables == 1 and #stat.values == 1 then
			local target = stat.variables[1]
			if target.tag == "indexname" and target.expression.tag == "local" then
				local owner = target.expression.token.text
				local held = assigned[owner] or {}
				held[target.index.text], assigned[owner] = stat.values[1], held
			end
		end
	end
	local members: Values, through: string? = {}, nil
	for _, stat in block.statements do
		if stat.tag ~= "return" then
			continue
		end
		for _, expr in stat.expressions do
			local record, returned = returnedTable(expr), unwrapped(expr)
			if returned.tag == "local" then
				local name = returned.token.text
				local bound = locals[name]
				through, record = requires[name], if bound ~= nil then returnedTable(bound) else nil
				for key, value in assigned[name] or {} do
					members[key] = value
				end
			end
			if record ~= nil then
				for _, item in record.entries do
					if item.kind == "record" and members[item.key.text] == nil then
						members[item.key.text] = item.value
					end
				end
			end
		end
	end
	for key, value in members do
		if value.tag == "function" then
			declared[key] = value
		elseif value.tag == "local" and declared[value.token.text] ~= nil then
			declared[key] = declared[value.token.text]
		end
	end
	return {
		source = source,
		entry = entry,
		block = block,
		functions = declared,
		requires = requires,
		locals = locals,
		members = members,
		types = types,
		through = through,
	}
end

local function located(entry: string, path: string): string?
	if string.sub(path, 1, 1) ~= "." then
		return nil
	end
	local parts: { string } = string.split(entry, "/")
	if table.remove(parts) == "init.luau" then
		table.remove(parts)
	end
	for _, part in string.split(path, "/") do
		if part == ".." then
			if #parts == 0 then
				return nil
			end
			table.remove(parts)
		elseif part ~= "." and part ~= "" then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

local function loadModule(entry: string, path: string, load: Reader, cache: { [string]: Module }): Module?
	local file = located(entry, path)
	if file == nil then
		return nil
	end
	for _, candidate in { file .. ".luau", file .. "/init.luau" } do
		local cached = cache[candidate]
		if cached ~= nil then
			return cached
		end
		local input = load(candidate)
		if input ~= nil then
			local parsed = analyse(input, candidate)
			cache[candidate] = parsed
			return parsed
		end
	end
	return nil
end

local function collectFields(
	module: Module,
	node: Syntax.CstType,
	load: Reader,
	cache: { [string]: Module },
	fields: { [string]: boolean },
	seen: { [string]: boolean }
)
	if node.tag == "table" then
		for _, entry in node.entries do
			if entry.kind == "property" then
				fields[entry.key.text] = true
			end
		end
	elseif node.tag == "intersection" or node.tag == "union" then
		for index = 1, #node.types do
			collectFields(module, node.types[index], load, cache, fields, seen)
		end
	elseif node.tag == "group" then
		collectFields(module, node.type, load, cache, fields, seen)
	elseif node.tag == "reference" then
		local target = module
		if node.prefix ~= nil then
			local path = module.requires[node.prefix.text]
			local imported = if path ~= nil then loadModule(module.entry, path, load, cache) else nil
			if imported == nil then
				return
			end
			target = imported
		end
		local key = target.entry .. ":" .. node.name.text
		if seen[key] then
			return
		end
		seen[key] = true
		local declared = target.types[node.name.text]
		if declared ~= nil then
			collectFields(target, declared.type, load, cache, fields, seen)
		end
	end
end

local function declaredFields(
	module: Module,
	func: Syntax.CstExprFunction,
	load: Reader,
	cache: { [string]: Module }
): { [string]: boolean }
	local fields: { [string]: boolean } = {}
	local annotation = func.returnAnnotation
	if annotation ~= nil and annotation.tag == "explicit" then
		for index = 1, #annotation.types do
			collectFields(module, annotation.types[index], load, cache, fields, {})
		end
	end
	return fields
end

local function component(entry: string, path: string): string
	local file = located(entry, path)
	return if file == nil then path else (string.gsub(string.gsub(file, "^src/", ""), "/", "."))
end

local function find(
	module: Module,
	name: string,
	load: Reader,
	cache: { [string]: Module }
): (Module, Syntax.CstExprFunction?, string?)
	local func = module.functions[name]
	if func ~= nil then
		return module, func, nil
	end
	local value = module.members[name]
	if value ~= nil then
		local bound = if value.tag == "local" then module.locals[value.token.text] else value
		return module, nil, if bound ~= nil then name .. " = " .. compact(slice(module.source, bound.location)) else nil
	end
	local through = module.through
	local imported = if through ~= nil then loadModule(module.entry, through, load, cache) else nil
	if imported ~= nil then
		return find(imported, name, load, cache)
	end
	return module, nil, nil
end

local function renderSource(input: string, prefix: string, entry: string, exported: { string }, load: Reader?): string
	local reader: Reader = load or function(_path: string): string?
		return nil
	end
	local cache: { [string]: Module } = {}
	local module = analyse(input, entry)
	cache[entry] = module
	local source = module.source
	local aliases: { string }, declarations: { string } = {}, {}
	for _, stat in module.block.statements do
		if stat.tag ~= "typealias" or not stat.isExported then
			continue
		end
		local target, name = stat.type, stat.name.text
		local prefixed = if target.tag == "reference" then target.prefix else nil
		local path = if prefixed ~= nil then module.requires[prefixed.text] else nil
		local home = if path ~= nil and string.find(path, "internal/", 1, true) ~= nil
			then loadModule(entry, path, reader, cache)
			else nil
		if home ~= nil and target.tag == "reference" and target.name.text == name and home.types[name] ~= nil then
			table.insert(declarations, compact(slice(home.source, home.types[name].location)))
		elseif prefixed ~= nil and path ~= nil then
			table.insert(
				aliases,
				`\`{prefix}.{name}\` = \`{component(entry, path)}{compact(
					string.sub(slice(source, target.location), #prefixed.text + 1)
				)}\``
			)
		else
			table.insert(declarations, compact(slice(source, stat.location)))
		end
	end
	local meta = "[Source](../"
		.. entry
		.. ")"
		.. if #aliases > 0 then " · Aliases: " .. table.concat(aliases, ", ") else ""
	local out = { "## `" .. prefix .. "`", meta }
	local names = table.clone(exported)
	table.sort(names)
	for _, name in names do
		local home, func, text = find(module, name, reader, cache)
		if func ~= nil then
			local declaration = signature(home.source, func)
			local spelled = string.match(declaration, "^function%s+([%w_.]+)")
			table.insert(
				declarations,
				if spelled ~= nil and string.match(spelled, "[%w_]+$") == name
					then declaration
					else name .. " = " .. declaration
			)
			local typed = declaredFields(home, func, reader, cache)
			for _, operation in returns(home.source, func, home.functions) do
				if not typed[operation.name] then
					table.insert(declarations, "\t" .. operation.name .. " = " .. operation.declaration)
				end
			end
		else
			assert(
				text ~= nil,
				`{entry} exports {name} in a form the signature generator cannot read; return a table constructor, a local bound to one, or a required module`
			)
			table.insert(declarations, text)
		end
	end
	if #declarations > 0 then
		table.insert(out, "```luau\n" .. table.concat(declarations, "\n") .. "\n```")
	end
	return table.concat(out, "\n")
end

local function entries(reference: string): { string }
	local out: { string } = {}
	local prefix: string? = nil
	for line in string.gmatch(reference, "[^\n]+") do
		prefix = string.match(line, "^## `([%w_.%-]+)`") or prefix
		local aliasPart = string.match(line, "Aliases: (.+)$")
		if aliasPart ~= nil then
			for alias in string.gmatch(aliasPart, "`([%w_.%-]+)` = ") do
				table.insert(out, alias)
			end
		else
			local name = string.match(line, "^export type ([%w_]+)")
				or string.match(line, "^function [%w_.]-([%w_]+)[<(]")
				or string.match(line, "^([%w_]+) = ")
			if prefix ~= nil and name ~= nil then
				table.insert(out, prefix .. "." .. name)
			end
		end
	end
	return out
end

local function render(packages: { Surface.Package }): string
	local out = {
		"## Signature appendix\n\nDeclarations below are generated. Edit the contracts in the [API reference](api.md) by hand.\nRefresh this page with `lute run tools/generate-api.luau --write`.\nThe gate checks exact declarations and factory return operations against source.\n\nEach module lists its exported types, then its functions and values. The indented lines after a factory are the\noperations it returns; a factory whose result type is an exported type, here or in an imported module, lists them in that type.\n\n<details>\n<summary>Exact declarations and factory returns</summary>\n",
	}
	local function load(path: string): string?
		return if fs.exists(path) and fs.type(path) == "file" then fs.readFileToString(path) else nil
	end
	for _, package in packages do
		local value = package.load()
		assert(type(value) == "table", package.entry .. " must return a table")
		local names: { string } = {}
		for key in value do
			assert(type(key) == "string", package.entry .. " exports a non-string key")
			table.insert(names, key)
		end
		table.insert(out, renderSource(fs.readFileToString(package.entry), package.prefix, package.entry, names, load))
	end
	table.insert(out, "</details>\n")
	return table.concat(out, "\n")
end

return table.freeze({ render = render, renderSource = renderSource, entries = entries })
