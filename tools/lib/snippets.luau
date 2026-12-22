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
}
export type Report = {
	read findings: { string },
	read ran: number,
	read proven: number,
	read unrun: number,
}
export type Mark = { read where: string, read path: string, read line: number, read after: number, read token: string }

type Fence = { read line: number, read introduction: string, read body: { string } }
type Statement = { tag: string, beginLine: number, beginColumn: number, endLine: number, endColumn: number }

local RERUN = "; fix it, then run lute run tools/check-snippets.luau"
local UNRUN = "not run"
local LAST: { [string]: boolean } = { ["return"] = true, ["break"] = true, ["continue"] = true }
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

local function outline(document: string, text: string): ({ Fence }, { string })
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
				local word = string.lower(string.match(info, "^%S*") or "")
				if string.sub(word, 1, 3) == "lua" and info ~= "luau" then
					table.insert(
						findings,
						("%s:%d: a `%s` fence is not checked; open it with ```luau and nothing else%s"):format(
							document,
							number,
							info,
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
			if language == "luau" then
				table.insert(fences, { line = start, introduction = introduction, body = body })
			end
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
	local pending: { [number]: { string } } = {}
	for _, mark in marks do
		local held = pending[mark.after] or {}
		table.insert(held, 'print("' .. mark.token .. '");')
		pending[mark.after] = held
	end
	local out: { string } = table.clone(pending[0] or {})
	for number, line in split(source) do
		table.insert(out, line)
		table.move(pending[number] or {}, 1, #(pending[number] or {}), #out + 1, out)
	end
	return table.concat(out, "\n") .. "\n"
end

local function place(source: string, last: number): (number?, string?)
	local found, failure = statements(source)
	if found == nil then
		return nil, "the file does not parse: " .. (failure or "")
	end
	local line: number? = nil
	for _, statement in found do
		if statement.endLine == last then
			line = last
		end
	end
	if line == nil then
		for _, statement in found do
			if statement.beginLine <= last and last < statement.endLine then
				line = statement.endLine
			end
		end
	end
	if line == nil then
		return nil, "no statement holds line " .. tostring(last)
	end
	local target: Statement? = nil
	for _, statement in found do
		if statement.endLine == line and (target == nil or statement.endColumn > target.endColumn) then
			target = statement
		end
	end
	local after = line
	if target ~= nil and LAST[target.tag] then
		local opening = split(source)[target.beginLine] or ""
		if string.match(string.sub(opening, 1, target.beginColumn - 1), "%S") ~= nil then
			return nil, "the `" .. target.tag .. "` that ends line " .. tostring(line) .. " shares its line"
		end
		after = target.beginLine - 1
	end
	local probe = instrument(source, { { where = "", path = "", line = last, after = after, token = "probe" } })
	if not pcall(parser.parseBlock, probe) then
		return nil, "a statement does not fit after line " .. tostring(after)
	end
	return after, nil
end

local function check(config: Config, host: Host): Report
	local findings: { string } = {}
	local sources: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local plans: { [string]: { [string]: { Mark } } } = {}
	local shown: { [string]: boolean } = {}
	local uses: { [string]: { string } } = {}
	local serial = 0
	local unrun = 0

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

	local function linked(where: string, path: string, body: { string }, last: number)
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
		local line = first + last - 1
		local after, failure = place(source, line)
		if after == nil then
			report(where, "no marker fits after line " .. tostring(line) .. " of " .. path .. ": " .. (failure or ""))
			return
		end
		serial += 1
		local files = plans[directory] or {}
		local marks = files[file] or {}
		table.insert(marks, {
			where = where,
			path = path,
			line = line,
			after = after,
			token = "snippet-fragment:" .. config.nonce .. ":" .. tostring(serial),
		})
		files[file] = marks
		plans[directory] = files
	end

	for _, document in config.documents do
		local text = host.read(document)
		if text == nil then
			report(document, "this document does not exist")
			continue
		end
		local fences, problems = outline(document, text)
		table.move(problems, 1, #problems, #findings + 1, findings)
		for _, fence in fences do
			local where = document .. ":" .. tostring(fence.line)
			local last = 0
			for index, line in fence.body do
				if string.match(line, "%S") ~= nil then
					last = index
				end
			end
			if last == 0 then
				report(where, "this luau fence is empty")
				continue
			end
			local kind, subject = classify(document, fence.introduction, config.examples)
			if kind == "linked" then
				linked(where, subject, fence.body, last)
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
	local ran, proven = 0, 0
	for _, directory in directories do
		local root = config.examples .. "/" .. directory
		local files = plans[directory] or {}
		local changed: { [string]: string } = {}
		local every: { Mark } = {}
		for file, marks in files do
			changed[file] = instrument(read(root .. "/" .. file) or "", marks)
			table.move(marks, 1, #marks, #every + 1, every)
		end
		local entries: { string } = if directory == config.snippets then host.list(root) else { "run.luau" }
		table.sort(entries)
		local workspace = host.mirror(directory, changed)
		local finished, failure: unknown = pcall(function()
			for _, entry in entries do
				local path = root .. "/" .. entry
				local expected: { Mark } = if directory == config.snippets then files[entry] or {} else every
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
				for _, mark in expected do
					if string.find(result.output, mark.token, 1, true) ~= nil then
						proven += 1
					else
						report(
							mark.where,
							"this fragment did not run: lute run "
								.. path
								.. " never reached the end of line "
								.. tostring(mark.line)
								.. " of "
								.. mark.path
								.. "; show lines that run, outside a dead branch, code after a return or a function that is never called"
						)
					end
				end
			end
		end)
		workspace.close()
		if not finished then
			error(failure, 0)
		end
	end
	return { findings = findings, ran = ran, proven = proven, unrun = unrun }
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
	place = place,
})
