--!strict

local Finish = require("./lib/check-result")
local Snippets = require("./lib/snippets")
local Walk = require("@verify/src/checks/walk")
local process = require("@std/process")

local documents: { string } = {}
for _, path in Walk.paths("docs", { ".md" }) do
	if path ~= "docs/api-signatures.md" then
		table.insert(documents, path)
	end
end
table.move({ "README.md", ".agents/skills/play/SKILL.md" }, 1, 2, #documents + 1, documents)

local report = Snippets.check({
	documents = documents,
	examples = "examples",
	snippets = "snippets",
	unrun = { ["consumer-manifest"] = "README.md", ["hit-pause-host"] = "docs/api/roblox-camera.md" },
	nonce = ("%d-%d"):format(process.pid(), os.time()),
	languages = { "luau", "sh", "console", "json", "text" },
	gate = "tools/gate.luau",
	root = "",
}, Snippets.host("examples", ".lute", 3600))

Finish(
	("check-snippets (%d documents, %d files run, %d fragments run through %d marked statements, %d fragments not run, %d gate commands resolved)"):format(
		#documents,
		report.ran,
		report.proven,
		report.marks,
		report.unrun,
		report.commands
	),
	report.findings
)
