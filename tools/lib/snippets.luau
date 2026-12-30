--!strict

local Markers = require("./snippet-markers")
local TemporaryDirectory = require("@verify/src/checks/temporary-directory")
local fs = require("@std/fs")
local parser = require("@std/syntax/parser")
local process = require("@std/process")

export type Run = { read ok: boolean, read output: string }
export type Host = {
	read read: (path: string) -> string?,
	read list: (directory: string) -> { string },
	read mirror: (directory: string, changed: { [string]: string }, body: ((entry: string) -> Run) -> ()) -> (),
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
export type Point = Markers.Point
export type Mark = Markers.Mark

type Fragment = { read where: string, read path: string, read points: { Point }, read tokens: { string } }
type Plan = { read marks: { [string]: { Mark } }, read fragments: { [string]: { Fragment } } }

local RERUN = "; fix it, then run lute run tools/check-snippets.luau"
local SHELL: { [string]: boolean } = { sh = true, console = true }
local TOKEN = "snippet-fragment:"
local MIRROR = "snippet-check"

local function check(config: Config, host: Host): Report
	local findings: { string }, sources: { [string]: string }, missing: { [string]: boolean } = {}, {}, {}
	local cases: { [string]: { string } }, plans: { [string]: Plan }, shown: { [string]: boolean } = {}, {}, {}
	local uses: { [string]: { string } }, serial, unrun, commands = {}, 0, 0, 0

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
		sources[path] = Markers.normalized(text)
		return sources[path]
	end

	local function report(where: string, message: string)
		table.insert(findings, where .. ": " .. message .. RERUN)
	end

	local function linked(where: string, path: string, body: { string }, bottom: number)
		local directory, file = string.match(string.sub(path, #config.examples + 2), "^([^/]+)/([^/]+)$")
		if directory == nil or file == nil then
			return report(where, `{path} is not {config.examples}/<name>/<file>.luau`)
		elseif string.sub(file, -12) == ".verify.luau" then
			return report(where, `{path} is a specification; show lines of a file that an example runs`)
		end
		local source = read(path)
		if source == nil then
			return report(where, path .. " does not exist")
		end
		local entry = `{config.examples}/{directory}/run.luau`
		if directory ~= config.snippets and read(entry) == nil then
			return report(where, `{path} has no {entry} to run it`)
		end
		local first = Markers.locate(source, body)
		if first == nil then
			return report(where, "this fragment is not a contiguous run of lines of " .. path)
		end
		shown[path] = true
		local last = first + bottom - 1
		local points, failure = Markers.plan(source, first, last)
		if points == nil then
			return report(where, `no marker fits lines {first} to {last} of {path}: {failure or ""}`)
		end
		local held: Plan = plans[directory] or { marks = {}, fragments = {} }
		plans[directory] = held
		local marks, fragments = held.marks[file] or {}, held.fragments[file] or {}
		held.marks[file], held.fragments[file] = marks, fragments
		local tokens: { string } = {}
		for _, place in points do
			serial += 1
			local token = `{TOKEN}{config.nonce}:{serial}:`
			table.insert(tokens, token)
			table.insert(marks, { line = place.line, column = place.column, token = token })
		end
		table.insert(fragments, { where = where, path = path, points = points, tokens = tokens })
	end

	local function shell(document: string, first: number, lines: { string })
		for index, line in lines do
			local asked = Markers.command(line, config.gate)
			if asked == nil or (#asked.files == 0 and asked.name == nil) then
				continue
			end
			commands += 1
			local where, name = `{document}:{first + index}`, asked.name
			if #asked.files == 0 then
				report(where, "this command selects cases with --name and no --file; name the specification file too")
				continue
			end
			local readable, matched = true, false
			for _, file in asked.files do
				if name == nil and read(config.root .. file) ~= nil then
					continue
				end
				local found = cases[file]
				if found == nil then
					local source = read(config.root .. file)
					local parsed = if source ~= nil then Markers.titles(source) else nil
					if parsed == nil then
						readable = false
						report(
							where,
							`this command names {file}, which {if source == nil
								then "does not exist"
								else "does not parse"}`
						)
						continue
					end
					cases[file], found = parsed, parsed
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
		local fences, problems = Markers.outline(document, text, config.languages, RERUN)
		table.move(problems, 1, #problems, #findings + 1, findings)
		for index, line in string.split(text, "\n") do
			for inline in string.gmatch(line, "`(lute run [^`]+)`") do
				shell(document, index - 1, { inline })
			end
		end
		for _, fence in fences do
			if SHELL[fence.language] then
				shell(document, fence.line, fence.body)
			end
			if fence.language ~= "luau" then
				continue
			end
			local where, bottom = `{document}:{fence.line}`, 0
			for index, line in fence.body do
				if string.match(line, "%S") ~= nil then
					bottom = index
				end
			end
			if bottom == 0 then
				report(where, "this luau fence is empty")
				continue
			end
			local kind, subject = Markers.classify(document, fence.introduction, config.examples)
			if kind == "linked" then
				linked(where, subject, fence.body, bottom)
			elseif kind == "unrun" then
				unrun += 1
				local held = uses[subject] or {}
				table.insert(held, where)
				uses[subject] = held
				local owner = config.unrun[subject]
				if owner == nil then
					report(where, `the unrun fragment \`{subject}\` is not on the allow-list of this check`)
				elseif owner ~= document then
					report(where, `the unrun fragment \`{subject}\` belongs to {owner}`)
				end
				if #held > 1 then
					report(where, `the unrun fragment \`{subject}\` is already used at {held[1]}`)
				end
				if not pcall(parser.parseBlock, table.concat(fence.body, "\n") .. "\n") then
					report(where, `the unrun fragment \`{subject}\` does not parse as Luau`)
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
				`the allow-list expects the unrun fragment \`{name}\` here and no fence names it; name one or remove the entry`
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
		local changed: { [string]: string }, every: { Fragment } = {}, {}
		for file, marks in held.marks do
			changed[file] = Markers.instrument(read(root .. "/" .. file) or "", marks)
			marked += #marks
		end
		for _, fragments in held.fragments do
			table.move(fragments, 1, #fragments, #every + 1, every)
		end
		local entries: { string } = if directory == config.snippets then host.list(root) else { "run.luau" }
		table.sort(entries)
		host.mirror(directory, changed, function(run)
			for _, entry in entries do
				local path = root .. "/" .. entry
				local expected: { Fragment } = if directory == config.snippets
					then held.fragments[entry] or {}
					else every
				if directory == config.snippets and not shown[path] then
					report(path, "no document shows this snippet; link it before a luau fragment or delete it")
				end
				local result = run(entry)
				ran += 1
				if not result.ok then
					local plain = if #expected > 0 then host.run(path) else result
					if plain.ok then
						report(path, "this file runs alone but fails with fragment markers added\n" .. result.output)
					else
						table.insert(findings, `{path}: this file failed; run lute run {path}\n{plain.output}`)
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
					else
						report(
							fragment.where,
							`this fragment did not run: lute run {path} never reached the end of {table.concat(
								unreached,
								", "
							)} of {fragment.path}; show lines that run, outside a dead branch, code after a return or a function that is never called`
						)
					end
				end
			end
		end)
	end
	return { findings = findings, ran = ran, proven = proven, marks = marked, unrun = unrun, commands = commands }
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
	local result = process.run({ "lute", "run", path }, { timeout = 300 })
	return { ok = result.ok, output = result.stdout .. result.stderr }
end

local function host(examples: string, scratch: string, staleSeconds: number): Host
	for _, entry in if fs.exists(scratch) then fs.listDirectory(scratch) else {} do
		local path = scratch .. "/" .. entry.name
		if
			entry.type == "dir"
			and string.sub(entry.name, 1, #MIRROR) == MIRROR
			and os.time() - fs.metadata(path).modified:toSeconds() > staleSeconds
		then
			fs.removeDirectory(path, { recursive = true })
		end
	end
	return {
		read = function(path: string): string?
			return if fs.exists(path) and fs.type(path) == "file" then fs.readFileToString(path) else nil
		end,
		list = function(directory: string): { string }
			local names: { string } = {}
			for _, entry in fs.listDirectory(directory) do
				if
					entry.type == "file"
					and string.sub(entry.name, -5) == ".luau"
					and string.sub(entry.name, -12) ~= ".verify.luau"
				then
					table.insert(names, entry.name)
				end
			end
			return names
		end,
		mirror = function(directory: string, changed: { [string]: string }, body: ((entry: string) -> Run) -> ())
			fs.createDirectory(scratch, { makeParents = true })
			local prefix = MIRROR .. "-" .. string.gsub(directory, "[^%w%-]", "-")
			TemporaryDirectory.run(scratch, prefix, function(target: string): boolean
				copy(examples .. "/" .. directory, target, changed)
				body(function(entry: string): Run
					return execute(target .. "/" .. entry)
				end)
				return true
			end)
		end,
		run = execute,
	}
end

return table.freeze({ check = check, host = host, instrument = Markers.instrument, plan = Markers.plan })
