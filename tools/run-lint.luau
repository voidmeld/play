--!strict

local process = require("@std/process")
local lint = require("@verify/src/checks/lint-repository")

lint(function(argv)
	if argv[1] == "lute" and argv[2] == "lint" then
		table.insert(argv, 3, "--sequential")
	end
	return process.run(argv)
end)
