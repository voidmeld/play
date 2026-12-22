--!strict

local fs = require("@std/fs")
local parser = require("@std/syntax/parser")
local process = require("@std/process")
local syntax = require("@std/syntax")
local visitor = require("@std/syntax/visitor")

export type Run = { read ok: boolean, read output: string }
export type Workspace = { read run: (entry: string) -> Run, read close: () -> () }
export type Host = {
	read read: (path: string) -> string?,
	read list: (directory: string) -> { string },
	read mirror: (directory: string, changed: { [string]: string }) -> Workspace,
	read run: (path: string) -> Run,
}
export type Config = {
	read documents: { string },
	read examples: string,
	read snippets: string,
	read unrun: { [string]: string },
	read nonce: string,
	read languages: { string },
	read gate: string,
	read root: string,
}
export type Report = {
	read findings: { string },
	read ran: number,
	read proven: number,
	read marks: number,
	read unrun: number,
	read commands: number,
}
export type Point = { read line: number, read column: number, read shown: number, read tail: boolean }
export type Mark = { read line: number, read column: number, read token: string }

type Fence = { read line: number, read language: string, read introduction: string, read body: { string } }
type Statement = { tag: string, beginLine: number, beginColumn: number, endLine: number, endColumn: number }
type Fragment = { read where: string, read path: string, read points: { Point }, read tokens: { string } }
type Plan = { read marks: { [string]: { Mark } }, read fragments: { [string]: { Fragment } } }
type Command = { read files: { string }, read name: string? }

local RERUN = "; fix it, then run lute run tools/check-snippets.luau"
local UNRUN = "not run"
local CODE = "luau"
local SHELL: { [string]: boolean } = { sh = true, console = true }
local CASE = "it"
local LAST: { [string]: boolean } = { ["return"] = true, ["break"] = true, ["continue"] = true }
local TOKEN = "snippet-fragment:"
local TIMEOUT = 300
local MIRROR = "snippet-check-"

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

local function outline(document: string, text: string, languages: { string }): ({ Fence }, { string })
	local fences: { Fence } = {}
	local findings: { string } = {}
	local open: string? = nil
	local language = ""
	local start = 0
	local body: { string } = {}
	local introduction = ""
	for number, line in split(text) do
		local marker, info = opener(line)
		if open == nil then
			if marker ~= nil and info ~= nil then
				open, language, start, body = marker, info, number, {}
				if table.find(languages, info) == nil then
					local word = string.lower(string.match(info, "^%S*") or "")
					table.insert(
						findings,
						("%s:%d: %s is not checked; open it with %s and nothing else%s"):format(
							document,
							number,
							if info == "" then "a fence with no language" else "a `" .. info .. "` fence",
							if string.sub(word, 1, 3) == "lua"
								then "```" .. CODE
								else "one of " .. table.concat(languages, ", "),
							RERUN
						)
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
		table.insert(findings, ("%s:%d: this fence is never closed%s"):format(document, start, RERUN))
	end
	return fences, findings
end

local function resolve(document: string, target: string): string?
	local bare = string.match(target, "^[^#?]*") or ""
	if bare == "" or string.find(bare, ":", 1, true) ~= nil or string.sub(bare, 1, 1) == "/" then
		return nil
	end
	local parts: { string } = {}
	for part in string.gmatch(string.match(document, "^(.*)/[^/]*$") or "", "[^/]+") do
		table.insert(parts, part)
	end
	for part in string.gmatch(bare, "[^/]+") do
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

local function named(name: string): boolean
	return string.match(name, "^[a-z][a-z0-9%-]*$") ~= nil
		and string.find(name, "--", 1, true) == nil
		and string.sub(name, -1) ~= "-"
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
			return "invalid",
				"the line before this fragment links " .. linked[1] .. " and also says it is " .. UNRUN .. "; keep one"
		elseif not named(name) then
			return "invalid", "the fragment name `" .. name .. "` must be lower-case words joined by hyphens"
		end
		return "unrun", name
	elseif #linked > 1 then
		return "invalid", "the line before this fragment links " .. tostring(#linked) .. " example files; link one"
	elseif #linked == 1 then
		return "linked", linked[1]
	elseif unrun then
		return "invalid",
			"the line before this fragment says it is "
				.. UNRUN
				.. " but gives no name; write: fragment `<name>` is "
				.. UNRUN
	end
	return "invalid",
		"this luau fragment names no file; link "
			.. examples
			.. "/<name>/<file>.luau on the line before it, or name it there as an engine fragment that is "
			.. UNRUN
end

local function locate(source: string, body: { string }): number?
	local text = "\n" .. normalized(source)
	local at = string.find(text, "\n" .. table.concat(body, "\n") .. "\n", 1, true)
	if at == nil then
		return nil
	end
	local line = 1
	for _ in string.gmatch(string.sub(text, 1, at - 1), "\n") do
		line += 1
	end
	return line
end

local function statements(source: string): ({ Statement }?, string?)
	local parsed, root = pcall(parser.parseBlock, source)
	if not parsed then
		return nil, tostring(root)
	end
	local found: { Statement } = {}
	local walk = visitor.create()
	walk.visitStat = function(statement: syntax.CstStat): boolean
		local location = statement.location
		if statement.tag ~= "block" then
			table.insert(found, {
				tag = statement.tag,
				beginLine = location.beginLine,
				beginColumn = location.beginColumn,
				endLine = location.endLine,
				endColumn = location.endColumn,
			})
		end
		return true
	end
	visitor.visitBlock(root, walk)
	return found, nil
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
				if left.column ~= right.column then
					return left.column > right.column
				end
				return left.token > right.token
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
	local begins = outer.beginLine < inner.beginLine
		or (outer.beginLine == inner.beginLine and outer.beginColumn <= inner.beginColumn)
	local ends = inner.endLine < outer.endLine
		or (inner.endLine == outer.endLine and inner.endColumn <= outer.endColumn)
	return outer ~= inner and begins and ends
end

local function point(statement: Statement, shown: number, tail: boolean): Point
	if LAST[statement.tag] then
		return { line = statement.beginLine, column = statement.beginColumn, shown = shown, tail = tail }
	end
	return { line = statement.endLine, column = statement.endColumn, shown = shown, tail = tail }
end

local function plan(source: string, first: number, last: number): ({ Point }?, string?)
	local found, failure = statements(source)
	if found == nil then
		return nil, "the file does not parse: " .. (failure or "")
	end
	local whole: { Statement } = {}
	for _, statement in found do
		if statement.beginLine >= first and statement.endLine <= last then
			table.insert(whole, statement)
		end
	end
	local points: { Point } = {}
	local closed = false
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

local function words(line: string): { string }
	local out: { string } = {}
	local current: string? = nil
	local quote: string? = nil
	local index = 1
	while index <= #line do
		local char = string.sub(line, index, index)
		local following = string.sub(line, index + 1, index + 1)
		if quote == nil and (char == '"' or char == "'") then
			quote, current = char, current or ""
		elseif quote == nil and string.match(char, "%s") ~= nil then
			if current ~= nil then
				table.insert(out, current)
			end
			current = nil
		elseif char == quote then
			quote = nil
		elseif
			char == "\\"
			and following ~= ""
			and (quote == nil or (quote == '"' and string.find('"\\$`', following, 1, true) ~= nil))
		then
			current = (current or "") .. following
			index += 1
		else
			current = (current or "") .. char
		end
		index += 1
	end
	if current ~= nil then
		table.insert(out, current)
	end
	return out
end

local function command(line: string, gate: string): Command?
	local list = words(line)
	for index = 1, #list - 2 do
		if list[index] == "lute" and list[index + 1] == "run" and list[index + 2] == gate then
			local files: { string } = {}
			local name: string? = nil
			local at = index + 3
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
	local found: { string } = {}
	local walk = visitor.create()
	walk.visitExprCall = function(call: syntax.CstExprCall): boolean
		local callee = call.func
		local name: string? = nil
		if callee.tag == "local" then
			name = callee.token.text
		elseif callee.tag == "global" then
			name = callee.name.text
		end
		local title = call.arguments[1]
		if name == CASE and title ~= nil and title.tag == "string" then
			table.insert(found, (string.gsub(title.value.text, "\\(.)", "%1")))
		end
		return name ~= CASE
	end
	visitor.visitBlock(root, walk)
	return found
end

local function check(config: Config, host: Host): Report
	local findings: { string } = {}
	local sources: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local cases: { [string]: { string } } = {}
	local plans: { [string]: Plan } = {}
	local shown: { [string]: boolean } = {}
	local uses: { [string]: { string } } = {}
	local serial = 0
	local unrun = 0
	local commands = 0

	local function read(path: string): string?
		local cached = sources[path]
		if cached ~= nil or missing[path] then
			return cached
		end
		local text = host.read(path)
		if text == nil then
			missing[path] = true
			return nil
		end
		local source = normalized(text)
		sources[path] = source
		return source
	end

	local function report(where: string, message: string)
		table.insert(findings, where .. ": " .. message .. RERUN)
	end

	local function linked(where: string, path: string, body: { string }, bottom: number)
		local directory, file = string.match(string.sub(path, #config.examples + 2), "^([^/]+)/([^/]+)$")
		if directory == nil or file == nil then
			report(where, path .. " is not " .. config.examples .. "/<name>/<file>.luau")
			return
		end
		if string.sub(file, -12) == ".verify.luau" then
			report(where, path .. " is a specification; show lines of a file that an example runs")
			return
		end
		local source = read(path)
		if source == nil then
			report(where, path .. " does not exist")
			return
		end
		local entry = config.examples .. "/" .. directory .. "/run.luau"
		if directory ~= config.snippets and read(entry) == nil then
			report(where, path .. " has no " .. entry .. " to run it")
			return
		end
		local first = locate(source, body)
		if first == nil then
			report(where, "this fragment is not a contiguous run of lines of " .. path)
			return
		end
		shown[path] = true
		local last = first + bottom - 1
		local points, failure = plan(source, first, last)
		if points == nil then
			report(where, ("no marker fits lines %d to %d of %s: %s"):format(first, last, path, failure or ""))
			return
		end
		local held: Plan = plans[directory] or { marks = {}, fragments = {} }
		plans[directory] = held
		local marks = held.marks[file] or {}
		held.marks[file] = marks
		local fragments = held.fragments[file] or {}
		held.fragments[file] = fragments
		local tokens: { string } = {}
		for _, place in points do
			serial += 1
			local token = TOKEN .. config.nonce .. ":" .. tostring(serial) .. ":"
			table.insert(tokens, token)
			table.insert(marks, { line = place.line, column = place.column, token = token })
		end
		table.insert(fragments, { where = where, path = path, points = points, tokens = tokens })
	end

	local function titled(file: string): ({ string }?, string?)
		local known = cases[file]
		if known ~= nil then
			return known, nil
		end
		local source = read(config.root .. file)
		if source == nil then
			return nil, "does not exist"
		end
		local found = titles(source)
		if found == nil then
			return nil, "does not parse"
		end
		cases[file] = found
		return found, nil
	end

	local function shell(document: string, fence: Fence)
		for index, line in fence.body do
			local asked = command(line, config.gate)
			if asked == nil or (#asked.files == 0 and asked.name == nil) then
				continue
			end
			commands += 1
			local where = document .. ":" .. tostring(fence.line + index)
			local name = asked.name
			if #asked.files == 0 then
				report(where, "this command selects cases with --name and no --file; name the specification file too")
				continue
			end
			local readable, matched = true, false
			for _, file in asked.files do
				if name == nil and read(config.root .. file) ~= nil then
					continue
				end
				local found, failure = titled(file)
				if found == nil then
					readable = false
					report(where, "this command names " .. file .. ", which " .. (failure or ""))
					continue
				end
				for _, title in found do
					matched = matched or (name ~= nil and string.find(title, name, 1, true) ~= nil)
				end
			end
			if readable and name ~= nil and not matched then
				report(
					where,
					("no case of %s has a title that contains %q; --name selects cases by their own title, not by a group"):format(
						table.concat(asked.files, ", "),
						name
					)
				)
			end
		end
	end

	for _, document in config.documents do
		local text = host.read(document)
		if text == nil then
			report(document, "this document does not exist")
			continue
		end
		local fences, problems = outline(document, text, config.languages)
		table.move(problems, 1, #problems, #findings + 1, findings)
		for _, fence in fences do
			if SHELL[fence.language] then
				shell(document, fence)
			end
			if fence.language ~= CODE then
				continue
			end
			local where = document .. ":" .. tostring(fence.line)
			local bottom = 0
			for index, line in fence.body do
				if string.match(line, "%S") ~= nil then
					bottom = index
				end
			end
			if bottom == 0 then
				report(where, "this luau fence is empty")
				continue
			end
			local kind, subject = classify(document, fence.introduction, config.examples)
			if kind == "linked" then
				linked(where, subject, fence.body, bottom)
			elseif kind == "unrun" then
				unrun += 1
				local held = uses[subject] or {}
				table.insert(held, where)
				uses[subject] = held
				local owner = config.unrun[subject]
				if owner == nil then
					report(where, "the unrun fragment `" .. subject .. "` is not on the allow-list of this check")
				elseif owner ~= document then
					report(where, "the unrun fragment `" .. subject .. "` belongs to " .. owner)
				end
				if #held > 1 then
					report(where, "the unrun fragment `" .. subject .. "` is already used at " .. held[1])
				end
				if not pcall(parser.parseBlock, table.concat(fence.body, "\n") .. "\n") then
					report(where, "the unrun fragment `" .. subject .. "` does not parse as Luau")
				end
			else
				report(where, subject)
			end
		end
	end

	local names: { string } = {}
	for name in config.unrun do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local owner = config.unrun[name]
		if owner ~= nil and uses[name] == nil then
			report(
				owner,
				"the allow-list expects the unrun fragment `"
					.. name
					.. "` here and no fence names it; name one or remove the entry"
			)
		end
	end

	local directories: { string } = { config.snippets }
	for directory in plans do
		if directory ~= config.snippets then
			table.insert(directories, directory)
		end
	end
	table.sort(directories)
	local ran, proven, marked = 0, 0, 0
	for _, directory in directories do
		local root = config.examples .. "/" .. directory
		local held: Plan = plans[directory] or { marks = {}, fragments = {} }
		local changed: { [string]: string } = {}
		local every: { Fragment } = {}
		for file, marks in held.marks do
			changed[file] = instrument(read(root .. "/" .. file) or "", marks)
			marked += #marks
		end
		for _, fragments in held.fragments do
			table.move(fragments, 1, #fragments, #every + 1, every)
		end
		local entries: { string } = if directory == config.snippets then host.list(root) else { "run.luau" }
		table.sort(entries)
		local workspace = host.mirror(directory, changed)
		local finished, failure: unknown = pcall(function()
			for _, entry in entries do
				local path = root .. "/" .. entry
				local expected: { Fragment } = if directory == config.snippets
					then held.fragments[entry] or {}
					else every
				if directory == config.snippets and not shown[path] then
					report(path, "no document shows this snippet; link it before a luau fragment or delete it")
				end
				local result = workspace.run(entry)
				ran += 1
				if not result.ok then
					local plain = if #expected > 0 then host.run(path) else result
					if plain.ok then
						report(path, "this file runs alone but fails with fragment markers added\n" .. result.output)
					else
						table.insert(
							findings,
							path .. ": this file failed; run lute run " .. path .. "\n" .. plain.output
						)
					end
					continue
				end
				for _, fragment in expected do
					local unreached: { string } = {}
					for index, place in fragment.points do
						if string.find(result.output, fragment.tokens[index], 1, true) == nil then
							table.insert(
								unreached,
								(if place.tail then "the statement that holds line " else "line ")
									.. tostring(place.shown)
							)
						end
					end
					if #unreached == 0 then
						proven += 1
						continue
					end
					report(
						fragment.where,
						"this fragment did not run: lute run "
							.. path
							.. " never reached the end of "
							.. table.concat(unreached, ", ")
							.. " of "
							.. fragment.path
							.. "; show lines that run, outside a dead branch, code after a return or a function that is never called"
					)
				end
			end
		end)
		workspace.close()
		if not finished then
			error(failure, 0)
		end
	end
	return {
		findings = findings,
		ran = ran,
		proven = proven,
		marks = marked,
		unrun = unrun,
		commands = commands,
	}
end

local function copy(from: string, to: string, changed: { [string]: string })
	fs.createDirectory(to, { makeParents = true })
	for _, entry in fs.listDirectory(from) do
		local source, target = from .. "/" .. entry.name, to .. "/" .. entry.name
		if entry.type == "dir" then
			copy(source, target, {})
		elseif entry.type == "file" then
			local replacement = changed[entry.name]
			if replacement == nil then
				fs.copy(source, target)
			else
				fs.writeStringToFile(target, replacement)
			end
		end
	end
end

local function execute(path: string): Run
	local result = process.run({ "lute", "run", path }, { timeout = TIMEOUT })
	return { ok = result.ok, output = result.stdout .. result.stderr }
end

local function host(examples: string, scratch: string, staleSeconds: number): Host
	local function remove(path: string)
		if fs.exists(path) then
			fs.removeDirectory(path, { recursive = true })
		end
	end
	for _, entry in if fs.exists(scratch) then fs.listDirectory(scratch) else {} do
		local path = scratch .. "/" .. entry.name
		if
			entry.type == "dir"
			and string.sub(entry.name, 1, #MIRROR) == MIRROR
			and os.time() - fs.metadata(path).modified:toSeconds() > staleSeconds
		then
			remove(path)
		end
	end
	return {
		read = function(path: string): string?
			if not fs.exists(path) or fs.type(path) ~= "file" then
				return nil
			end
			return fs.readFileToString(path)
		end,
		list = function(directory: string): { string }
			local names: { string } = {}
			for _, entry in fs.listDirectory(directory) do
				local name = entry.name
				if
					entry.type == "file"
					and string.sub(name, -5) == ".luau"
					and string.sub(name, -12) ~= ".verify.luau"
				then
					table.insert(names, name)
				end
			end
			return names
		end,
		mirror = function(directory: string, changed: { [string]: string }): Workspace
			local target = ("%s/%s%d-%s"):format(scratch, MIRROR, process.pid(), directory)
			remove(target)
			local copied, failure: unknown = pcall(copy, examples .. "/" .. directory, target, changed)
			if not copied then
				remove(target)
				error(failure, 0)
			end
			return {
				run = function(entry: string): Run
					return execute(target .. "/" .. entry)
				end,
				close = function()
					remove(target)
				end,
			}
		end,
		run = execute,
	}
end

return table.freeze({
	check = check,
	host = host,
	instrument = instrument,
	plan = plan,
})
