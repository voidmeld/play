--!strict

local Destination = require("@verify/src/checks/markdown-destination")
local Repository = require("@verify/src/checks/repository")
local fs = require("@std/fs")

local cache: { [string]: { [string]: boolean } } = {}
local function available(path: string): boolean
	return fs.exists(path)
end

for _, path in Repository.selected({ untracked = true, suffixes = { ".md" } }) do
	local fenced = false
	for line in string.gmatch(fs.readFileToString(path) .. "\n", "([^\r\n]*)\r?\n") do
		if string.match(line, "^%s*```") or string.match(line, "^%s*~~~") then
			fenced = not fenced
		elseif not fenced then
			for target in string.gmatch(line, "%b[]%(([^%)]+)%)") do
				Destination.check(path, target, cache, available)
			end
			local reference = string.match(line, "^%s*%[[^]]+%]:%s*(%S+)")
			if reference ~= nil then
				Destination.check(path, reference, cache, available)
			end
		end
	end
end
print("links: tracked Markdown relative links and anchors resolve")
