--!strict

local Finish = require("./lib/check-result")
local Snippets = require("./lib/snippets")
local fs = require("@std/fs")
local process = require("@std/process")

local EXAMPLES = "examples"
local SCRATCH = ".lute"
local STALE = 3600
local ROOTS = { "README.md", ".agents/skills/play/SKILL.md" }
local TREE = "docs"
local GENERATED: { [string]: boolean } = { ["docs/api-signatures.md"] = true }
local GATE = "tools/gate.luau"
local LANGUAGES = { "luau", "sh", "console", "json", "text" }
local UNRUN: { [string]: string } = {
	["animator-track-host"] = "docs/api.md",
	["consumer-manifest"] = "README.md",
	["hit-pause-host"] = "docs/api.md",
	["world-prompts-proximity-host"] = "docs/api.md",
}

local documents: { string } = {}
local function gather(directory: string)
	for _, entry in fs.listDirectory(directory) do
		local path = directory .. "/" .. entry.name
		if entry.type == "dir" then
			gather(path)
		elseif entry.type == "file" and string.sub(entry.name, -3) == ".md" and not GENERATED[path] then
			table.insert(documents, path)
		end
	end
end
gather(TREE)
table.sort(documents)
table.move(ROOTS, 1, #ROOTS, #documents + 1, documents)

local report = Snippets.check({
	documents = documents,
	examples = EXAMPLES,
	snippets = "snippets",
	unrun = UNRUN,
	nonce = ("%d-%d"):format(process.pid(), os.time()),
	languages = LANGUAGES,
	gate = GATE,
	root = "",
}, Snippets.host(EXAMPLES, SCRATCH, STALE))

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
