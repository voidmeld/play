--!strict

local fs = require("@std/fs")
local process = require("@std/process")

local paths: { string } = { "tools/quickstart.luau" }
local names: { string } = {}
for _, entry in fs.listDirectory("examples") do
	if entry.type == "dir" and fs.exists("examples/" .. entry.name .. "/run.luau") then
		table.insert(names, entry.name)
	end
end
table.sort(names)
for _, name in names do
	table.insert(paths, "examples/" .. name .. "/run.luau")
end
assert(#paths > 1, "no example defines examples/<name>/run.luau")

for _, path in paths do
	local result = process.run({ "lute", "run", path })
	assert(result.ok, path .. " failed; run lute run " .. path .. "\n" .. result.stdout .. result.stderr)
	print(result.stdout)
end
print("examples: " .. tostring(#paths) .. " ran")
