--!strict

local fs = require("@std/fs")
local process = require("@std/process")

local USAGE =
	"usage: lute run tools/gate.luau [--only producer]... [--tier name]... [--case id]... [--file spec]... [--name text] [--rerun] [--explain id] [--list]"
local DIRECTORY = ".lute/tmp/play-gate"
local flags: { string } = { table.unpack(process.args, 2) }

if #flags == 0 then
	local status = process.run({ "git", "status", "--porcelain" })
	if not status.ok or string.match(status.stdout, "%S") ~= nil then
		print(
			"gate: full candidate requires a clean committed HEAD; use focused checks while editing, then commit before the full gate"
		)
		process.exit(1)
	end
end

local locked = require("../pkg.lock").devDependencies
if
	not fs.exists(".lpm/" .. locked.verify)
	or not fs.exists(".lpm/" .. locked.compose)
	or not fs.exists(".lpm/" .. locked.facet)
then
	local installed = process.run({ "lute", "pkg", "install", "--vendor", "--locked" })
	if not installed.ok then
		error(installed.stdout .. installed.stderr, 0)
	end
end

local Gate = require("@verify/src/gate")
local Lute = require("@verify/src/lute")
local Packages = require("./lib/packages")
local Repository = require("@verify/src/checks/repository")

local luauFiles = Repository.selected({
	untracked = true,
	suffixes = { ".luau" },
	exclude = { ["pkg.lock.luau"] = true },
})
local specs = require("./test-manifest")
assert(#specs > 0, "test corpus is empty")

local analyze: { string } = {
	"luau-lsp",
	"analyze",
	"--platform=standard",
	"--flag:LuauSolverV2=true",
	"--ignore=**/.lute/**",
	"--ignore=**/.lpm/**",
}
local format: { string } = { "stylua", "--check" }
table.move(luauFiles, 1, #luauFiles, #analyze + 1, analyze)
table.move(luauFiles, 1, #luauFiles, #format + 1, format)

local function command(id: string, argv: { string }): Gate.ProducerDraft
	return { id = id, kind = "command", argv = argv, tier = "fast" }
end

local function script(id: string, path: string): Gate.ProducerDraft
	return command(id, { "lute", "run", path })
end

local producers: { Gate.ProducerDraft } = {
	script("links", "tools/check-links.luau"),
	{
		id = "war-benchmark",
		kind = "benchmark",
		benchmark = require("./war-benchmark"),
		tier = "profile",
		why = "measured-only synthetic 200-player war tick module costs",
	},
	script("type-policy", "tools/check-no-any.luau"),
	command("types", analyze),
	script("test-manifest", "tools/check-test-manifest.luau"),
	script("spec-style", "tools/check-spec-style.luau"),
	script("boundary", "tools/check-boundary.luau"),
	script("game-canon", "tools/check-game-canon.luau"),
	script("provenance", "tools/check-provenance.luau"),
	script("leakage", "tools/check-leakage.luau"),
	script("public-surface", "tools/check-public-surface.luau"),
	script("api-reference", "tools/generate-api.luau"),
	script("examples", "tools/run-examples.luau"),
	script("snippets", "tools/check-snippets.luau"),
	{
		id = "specs",
		kind = "tests",
		worker = "tools/worker.luau",
		locators = specs,
		why = "the specifications of the Play systems and fake hosts",
		deadlineSeconds = 1800,
		tier = "fast",
	},
	script("comments", "tools/check-code-comments.luau"),
	command("format", format),
	script("agentic", "tools/check-agentic.luau"),
	script("bloat", "tools/check-bloat.luau"),
	script("lint", "tools/run-lint.luau"),
	command("verify-check", {
		"lute",
		"run",
		Packages.directory("verify") .. "/tools/verify-check.luau",
		"--ruleset",
		"generic",
		"src",
		"tools",
	}),
	{
		id = "clean-clone",
		kind = "command",
		argv = { "lute", "run", "tools/check-clean-clone.luau" },
		exclusive = true,
		tier = "slow",
		deadlineSeconds = 1800,
		why = "a fresh clone of HEAD passes the fast gate without working-tree state",
	},
}
local exitCode = Lute.gate.cli({
	id = "play-gate",
	producers = producers,
	policy = {
		commandDeadlineSeconds = 900,
		deadlineSeconds = 3600,
		deferrals = if process.env.CI == "true"
			then { ["clean-clone"] = "CI already runs the gate in a fresh checkout of HEAD" }
			else nil,
	},
}, flags, { usage = USAGE, options = { directory = DIRECTORY } })
if exitCode ~= 0 then
	process.exit(exitCode)
end
