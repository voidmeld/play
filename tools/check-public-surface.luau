--!strict

local Checks = require("@verify/src/checks")
local Config = require("./checks-config")
local Finish = require("./lib/check-result")
local Reference = require("./lib/api-reference")
local fs = require("@std/fs")

local INDEX = ".lute/tmp/public-surface.md"
local documented: { [string]: boolean } = {}
local headings: { string } = {}
for _, entry in Reference.entries(fs.readFileToString(Config.signatures)) do
	documented[entry] = true
	table.insert(headings, "### `" .. entry .. "`")
end
fs.createDirectory(".lute/tmp", { makeParents = true })
fs.writeStringToFile(INDEX, table.concat(headings, "\n") .. "\n")

local findings = Checks.publicSurface({ docs = INDEX, packages = Config.publicSurface.packages, includeTypes = true })
for _, package in Config.publicSurface.packages do
	for name in string.gmatch(fs.readFileToString(package.entry), "export%s+type%s+([%w_]+)") do
		local qualified = package.prefix .. "." .. name
		if not documented[qualified] then
			table.insert(findings, qualified .. " is an exported type but undocumented")
		end
	end
end
table.sort(findings)
Finish("check-public-surface", findings)
