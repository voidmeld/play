--!strict

local Finish = require("./lib/check-result")
local fs = require("@std/fs")
local process = require("@std/process")

local DIRECTORY = "examples/snippets"
local REQUIRED = { ["docs/api.md"] = true }
local DOCUMENTS =
	{ "README.md", "docs/api.md", "docs/adoption.md", "docs/quickstart.md", ".agents/skills/play/SKILL.md" }
local UNRUN = "not run"
local RERUN = "; fix the fragment or its file, then run lute run tools/check-snippets.luau"

local findings: { string } = {}
local sources: { [string]: string } = {}
local used: { [string]: boolean } = {}

for _, entry in fs.listDirectory(DIRECTORY) do
	if entry.type == "file" and string.sub(entry.name, -5) == ".luau" then
		local path = DIRECTORY .. "/" .. entry.name
		sources[path] = (string.gsub(fs.readFileToString(path), "\r\n", "\n"))
	end
end

for _, document in DOCUMENTS do
	local fence: number? = nil
	local body: { string } = {}
	local owner: string? = nil
	local previous = ""
	local number = 0
	for line in string.gmatch(fs.readFileToString(document) .. "\n", "([^\r\n]*)\r?\n") do
		number += 1
		if fence == nil then
			if string.match(line, "^```luau%s*$") ~= nil then
				fence = number
				body = {}
				owner = string.match(previous, "%((%.?%.?/?[%w%./%-]*" .. DIRECTORY .. "/[%w%-]+%.luau)%)")
			elseif string.match(line, "%S") ~= nil then
				previous = line
			end
		elseif string.match(line, "^```%s*$") ~= nil then
			local where = document .. ":" .. tostring(fence)
			if owner == nil then
				if REQUIRED[document] and string.find(previous, UNRUN, 1, true) == nil then
					table.insert(
						findings,
						where
							.. ": this luau fragment names no snippet file; link "
							.. DIRECTORY
							.. "/<name>.luau on the line before it, or say there that it is "
							.. UNRUN
							.. RERUN
					)
				end
			else
				local path = DIRECTORY .. "/" .. assert(string.match(owner, "([%w%-]+%.luau)$"))
				local source = sources[path]
				if source == nil then
					table.insert(findings, where .. ": " .. path .. " does not exist" .. RERUN)
				elseif string.find(source, table.concat(body, "\n") .. "\n", 1, true) == nil then
					table.insert(findings, where .. ": this fragment is not a contiguous part of " .. path .. RERUN)
				else
					used[path] = true
				end
			end
			fence = nil
			previous = ""
		else
			table.insert(body, line)
		end
	end
end

local paths: { string } = {}
for path in sources do
	table.insert(paths, path)
end
table.sort(paths)
for _, path in paths do
	if not used[path] then
		table.insert(findings, path .. ": no document shows this snippet; link it before a luau fragment or delete it")
	end
	local result = process.run({ "lute", "run", path })
	if not result.ok then
		table.insert(
			findings,
			path .. ": the snippet failed; run lute run " .. path .. "\n" .. result.stdout .. result.stderr
		)
	end
end

Finish("check-snippets (" .. tostring(#paths) .. " run)", findings)
