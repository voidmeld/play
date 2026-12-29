--!strict

local Destination = require("@verify/src/checks/markdown-destination")
local Walk = require("@verify/src/checks/walk")
local parser = require("@std/syntax/parser")
local syntax = require("@std/syntax")
local visitor = require("@std/syntax/visitor")

export type Point = { read line: number, read column: number, read shown: number, read tail: boolean }
export type Mark = { read line: number, read column: number, read token: string }
export type Fence = { read line: number, read language: string, read introduction: string, read body: { string } }
export type Command = { read files: { string }, read name: string? }

type Statement = { tag: string, beginLine: number, beginColumn: number, endLine: number, endColumn: number }

local LAST: { [string]: boolean } = { ["return"] = true, ["break"] = true, ["continue"] = true }
local UNRUN = "not run"

local function normalized(text: string): string
	local unix = string.gsub(text, "\r\n", "\n")
	return if unix == "" or string.sub(unix, -1) == "\n" then unix else unix .. "\n"
end

local function split(text: string): { string }
	local lines: { string } = {}
	for line in string.gmatch(normalized(text), "([^\n]*)\n") do
		table.insert(lines, line)
	end
	return lines
end

local function opener(line: string): (string?, string?)
	local marker, info = string.match(line, "^[%s>]*(```+)%s*(.-)%s*$")
	if marker == nil then
		marker, info = string.match(line, "^[%s>]*(~~~+)%s*(.-)%s*$")
	end
	return marker, info
end

local function outline(document: string, text: string, languages: { string }, rerun: string): ({ Fence }, { string })
	local fences: { Fence }, findings: { string }, body: { string } = {}, {}, {}
	local open: string?, language, start, introduction = nil, "", 0, ""
	for number, line in split(text) do
		local marker, info = opener(line)
		if open == nil then
			if marker ~= nil and info ~= nil then
				open, language, start, body = marker, info, number, {}
				if table.find(languages, info) == nil then
					local word = string.lower(string.match(info, "^%S*") or "")
					local label = if info == "" then "a fence with no language" else "a `" .. info .. "` fence"
					local want = if string.sub(word, 1, 3) == "lua"
						then "```luau"
						else "one of " .. table.concat(languages, ", ")
					table.insert(
						findings,
						`{document}:{number}: {label} is not checked; open it with {want} and nothing else{rerun}`
					)
				end
			elseif string.match(line, "%S") ~= nil then
				introduction = line
			end
		elseif
			marker ~= nil
			and info == ""
			and string.sub(marker, 1, 1) == string.sub(open, 1, 1)
			and #marker >= #open
		then
			table.insert(fences, { line = start, language = language, introduction = introduction, body = body })
			open, introduction = nil, ""
		else
			table.insert(body, line)
		end
	end
	if open ~= nil then
		table.insert(findings, `{document}:{start}: this fence is never closed{rerun}`)
	end
	return fences, findings
end

local function resolve(document: string, target: string): string?
	local bare = string.match(target, "^[^#?]*") or ""
	if bare == "" or string.find(bare, ":", 1, true) ~= nil or string.sub(bare, 1, 1) == "/" then
		return nil
	end
	local dir = Destination.dirname(document)
	local parts: { string } = {}
	for part in string.gmatch(if dir == "" then bare else dir .. "/" .. bare, "[^/]+") do
		if part == ".." then
			if #parts == 0 then
				return nil
			end
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

local function classify(document: string, introduction: string, examples: string): (string, string)
	local linked: { string } = {}
	for target in string.gmatch(introduction, "%]%(([^%)%s]+)%)") do
		local path = resolve(document, target)
		if
			path ~= nil
			and string.sub(path, 1, #examples + 1) == examples .. "/"
			and string.sub(path, -5) == ".luau"
		then
			table.insert(linked, path)
		end
	end
	local unrun = string.find(introduction, UNRUN, 1, true) ~= nil
	local name = string.match(introduction, "fragment%s+`([^`]*)`")
	if unrun and name ~= nil then
		if #linked > 0 then
			return "invalid", `the line before this fragment links {linked[1]} and also says it is {UNRUN}; keep one`
		elseif
			string.match(name, "^[a-z][a-z0-9%-]*$") == nil
			or string.find(name, "--", 1, true) ~= nil
			or string.sub(name, -1) == "-"
		then
			return "invalid", `the fragment name \`{name}\` must be lower-case words joined by hyphens`
		end
		return "unrun", name
	elseif #linked > 1 then
		return "invalid", `the line before this fragment links {#linked} example files; link one`
	elseif #linked == 1 then
		return "linked", linked[1]
	elseif unrun then
		return "invalid",
			`the line before this fragment says it is {UNRUN} but gives no name; write: fragment \`<name>\` is {UNRUN}`
	end
	return "invalid",
		`this luau fragment names no file; link {examples}/<name>/<file>.luau on the line before it, or name it there as an engine fragment that is {UNRUN}`
end

local function locate(source: string, body: { string }): number?
	local text = "\n" .. normalized(source)
	local at = string.find(text, "\n" .. table.concat(body, "\n") .. "\n", 1, true)
	return if at ~= nil then Walk.lineOf(text, at) else nil
end

local function instrument(source: string, marks: { Mark }): string
	local pending: { [number]: { Mark } } = {}
	for _, mark in marks do
		local held = pending[mark.line] or {}
		table.insert(held, mark)
		pending[mark.line] = held
	end
	local out: { string } = {}
	for number, line in split(source) do
		local held = pending[number]
		if held ~= nil then
			table.sort(held, function(left: Mark, right: Mark): boolean
				return if left.column ~= right.column then left.column > right.column else left.token > right.token
			end)
			for _, mark in held do
				line = string.sub(line, 1, mark.column - 1)
					.. ' print("'
					.. mark.token
					.. '"); '
					.. string.sub(line, mark.column)
			end
		end
		table.insert(out, line)
	end
	return table.concat(out, "\n") .. "\n"
end

local function holds(outer: Statement, inner: Statement): boolean
	return outer ~= inner
		and (outer.beginLine < inner.beginLine or (outer.beginLine == inner.beginLine and outer.beginColumn <= inner.beginColumn))
		and (inner.endLine < outer.endLine or (inner.endLine == outer.endLine and inner.endColumn <= outer.endColumn))
end

local function point(statement: Statement, shown: number, tail: boolean): Point
	return if LAST[statement.tag]
		then { line = statement.beginLine, column = statement.beginColumn, shown = shown, tail = tail }
		else { line = statement.endLine, column = statement.endColumn, shown = shown, tail = tail }
end

local function plan(source: string, first: number, last: number): ({ Point }?, string?)
	local parsed, root = pcall(parser.parseBlock, source)
	if not parsed then
		return nil, "the file does not parse: " .. tostring(root)
	end
	local found: { Statement }, walk = {}, visitor.create()
	walk.visitStat = function(statement: syntax.CstStat): boolean
		if statement.tag ~= "block" then
			local loc = statement.location
			table.insert(found, {
				tag = statement.tag,
				beginLine = loc.beginLine,
				beginColumn = loc.beginColumn,
				endLine = loc.endLine,
				endColumn = loc.endColumn,
			})
		end
		return true
	end
	visitor.visitBlock(root, walk)
	local whole: { Statement }, points: { Point }, closed = {}, {}, false
	for _, statement in found do
		if statement.beginLine >= first and statement.endLine <= last then
			table.insert(whole, statement)
		end
	end
	for _, statement in found do
		if statement.endLine < first or statement.endLine > last then
			continue
		end
		closed = closed or statement.endLine == last
		local nested = false
		for _, shown in whole do
			if holds(shown, statement) then
				nested = true
				break
			end
		end
		if not nested then
			table.insert(points, point(statement, statement.endLine, false))
		end
	end
	if not closed then
		local tail: Statement? = nil
		for _, statement in found do
			if statement.beginLine <= last and last < statement.endLine then
				tail = statement
			end
		end
		if tail == nil then
			return nil, "no statement holds line " .. tostring(last)
		end
		table.insert(points, point(tail, last, true))
	end
	return points, nil
end

local function command(line: string, gate: string): Command?
	local list: { string }, current: string?, quote: string?, index = {}, nil, nil, 1
	while index <= #line do
		local char, following = string.sub(line, index, index), string.sub(line, index + 1, index + 1)
		if quote == nil and (char == '"' or char == "'") then
			quote, current = char, current or ""
		elseif quote == nil and string.match(char, "%s") ~= nil then
			if current ~= nil then
				table.insert(list, current)
			end
			current = nil
		elseif char == quote then
			quote = nil
		elseif
			char == "\\"
			and following ~= ""
			and (quote == nil or (quote == '"' and string.find('"\\$`', following, 1, true) ~= nil))
		then
			current, index = (current or "") .. following, index + 1
		else
			current = (current or "") .. char
		end
		index += 1
	end
	if current ~= nil then
		table.insert(list, current)
	end
	for i = 1, #list - 2 do
		if list[i] == "lute" and list[i + 1] == "run" and list[i + 2] == gate then
			local files: { string }, name: string?, at = {}, nil, i + 3
			while at < #list do
				if list[at] == "--file" then
					table.insert(files, list[at + 1])
					at += 1
				elseif list[at] == "--name" then
					name = list[at + 1]
					at += 1
				end
				at += 1
			end
			return { files = files, name = name }
		end
	end
	return nil
end

local function titles(source: string): { string }?
	local parsed, root = pcall(parser.parseBlock, source)
	if not parsed then
		return nil
	end
	local found: { string }, walk = {}, visitor.create()
	walk.visitExprCall = function(call: syntax.CstExprCall): boolean
		local callee = call.func
		local name = if callee.tag == "local"
			then callee.token.text
			elseif callee.tag == "global" then callee.name.text
			else nil
		local title = call.arguments[1]
		if name == "it" and title ~= nil and title.tag == "string" then
			table.insert(found, (string.gsub(title.value.text, "\\(.)", "%1")))
		end
		return name ~= "it"
	end
	visitor.visitBlock(root, walk)
	return found
end

return table.freeze({
	normalized = normalized,
	outline = outline,
	classify = classify,
	locate = locate,
	instrument = instrument,
	plan = plan,
	command = command,
	titles = titles,
})
