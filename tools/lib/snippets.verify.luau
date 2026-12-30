--!strict

local Bdd = require("@verify/src/bdd")
local Destination = require("@verify/src/checks/markdown-destination")
local Snippets = require("./snippets")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

local FENCE, LANGUAGES, sequence = "```", { "luau", "sh", "console", "json", "text" }, 0
local SHOWN = "local total = 0\nfor index = 1, 3 do\n\ttotal += index\nend\nassert(total == 6)\n"
local BRANCHES =
	'local reached = {}\nif false then\n\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\nend\nlocal function unused()\n\ttable.insert(reached, "unused")\n\treturn #reached\nend\nlocal function used()\n\ttable.insert(reached, "used")\n\treturn #reached\nend\nassert(used() == 1)\nlocal settings = {\n\tlease = 30,\n\trenew = 10,\n\tretry = 2,\n}\nlocal sum = math.max(\n\tsettings.lease,\n\tsettings.renew,\n\tsettings.retry\n)\nassert(sum == 30 and unused ~= nil)\ndo\n\treturn\nend\ntable.insert(reached, "late")\nassert(#reached == 2)\n'
local CASES =
	'return function(suite)\n\tlocal describe, it, itSkip = suite.describe, suite.it, suite.itSkip\n\tdescribe("group title", function()\n\t\tit("opens a door once", function()\n\t\t\tit("hides inside a case", function() end)\n\t\tend)\n\t\tit(\n\t\t\t"keeps a \\"quoted\\" word in a title that the formatter moves to a line of its own",\n\t\t\tfunction() end\n\t\t)\n\t\titSkip("waits for later", "reason")\n\tend)\nend\n'

local function fence(language: string, body: string, marker: string?): string
	local m = marker or FENCE
	return m .. language .. "\n" .. body .. m .. "\n\n"
end

local function shell(commands: { string }): string
	return fence("sh", table.concat(commands, "\n") .. "\n")
end

local function fragment(intro: string, body: string): string
	return intro .. "\n\n" .. fence("luau", body)
end

local function linked(path: string, body: string): string
	return fragment(("From [%s](../examples/%s):"):format(path, path), body)
end

local function places(points: { Snippets.Point }?): { string }
	local out: { string } = {}
	for _, point in points or {} do
		table.insert(out, ("%d:%d"):format(point.line, point.column))
	end
	return out
end

local function tree(own: Bdd.Own, files: { [string]: string }): string
	sequence += 1
	local root = (".lute/tmp/snippets-spec-%d-%d"):format(process.pid(), sequence)
	fs.createDirectory(root .. "/examples/snippets", { makeParents = true })
	fs.createDirectory(root .. "/scratch", { makeParents = true })
	own(function()
		fs.removeDirectory(root, { recursive = true })
	end)
	for path, text in files do
		fs.createDirectory(root .. "/" .. Destination.dirname(path), { makeParents = true })
		fs.writeStringToFile(root .. "/" .. path, text)
	end
	return root
end

local function check(root: string, docs: { string }, unrun: { [string]: string }?): Snippets.Report
	local rooted: { string }, allowed: { [string]: string } = {}, {}
	for _, doc in docs do
		table.insert(rooted, root .. "/" .. doc)
	end
	for name, doc in unrun or {} do
		allowed[name] = root .. "/" .. doc
	end
	return Snippets.check({
		documents = rooted,
		examples = root .. "/examples",
		snippets = "snippets",
		unrun = allowed,
		nonce = "spec",
		languages = LANGUAGES,
		gate = "tools/gate.luau",
		root = root .. "/",
	}, Snippets.host(root .. "/examples", root .. "/scratch", 3600))
end

local function count(report: Snippets.Report, text: string): number
	local found = 0
	for _, finding in report.findings do
		if string.find(finding, text, 1, true) ~= nil then
			found += 1
		end
	end
	return found
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function hasFindings(report: Snippets.Report, expected: { string })
		expect(#report.findings):toBe(#expected)
		for _, text in expected do
			expect(count(report, text)):toBe(1)
		end
	end

	local function guide(
		own: Bdd.Own,
		md: string,
		extra: { [string]: string }?,
		unrun: { [string]: string }?
	): Snippets.Report
		local files: { [string]: string } = { ["docs/guide.md"] = md }
		for path, text in extra or {} do
			files[path] = text
		end
		return check(tree(own, files), { "docs/guide.md" }, unrun)
	end

	local function one(own: Bdd.Own, body: string, source: string?): Snippets.Report
		return guide(
			own,
			linked("snippets/shown.luau", body),
			{ ["examples/snippets/shown.luau"] = source or BRANCHES }
		)
	end

	describe("documented fragments", function()
		it("passes linked and unrun fragments, resolves nested links and ignores inner fences", function(own)
			local root = tree(own, {
				["shared.luau"] = "return 6\n",
				["docs/guide.md"] = linked("snippets/shown.luau", "for index = 1, 3 do\n\ttotal += index\nend\n")
					.. fragment(
						"The engine fragment `engine-host` is not run by the snippet check:",
						'local Players = game:GetService("Players")\n'
					)
					.. fence("text", fence("lua", "local a = 1\n"), "````"),
				["docs/examples/tour.md"] = fragment(
					"From [shown.luau](../../examples/snippets/shown.luau):",
					"assert(total == 6)\n"
				),
				["README.md"] = fragment("From [shown.luau](examples/snippets/shown.luau):", "local total = 0\n"),
				["examples/snippets/shown.luau"] = 'local shared = require("../../shared")\n'
					.. SHOWN
					.. "assert(shared == total)\n",
				["examples/snippets/shown.verify.luau"] = 'error("a specification is not a snippet")\n',
			})
			local report = check(
				root,
				{ "docs/guide.md", "docs/examples/tour.md", "README.md", "docs/absent.md" },
				{ ["engine-host"] = "docs/guide.md" }
			)
			hasFindings(report, { "docs/absent.md: this document does not exist" })
			expect(report.ran):toBe(1)
			expect(report.proven):toBe(3)
			expect(report.unrun):toBe(1)
			expect(#fs.listDirectory(root .. "/scratch")):toBe(0)
		end)

		it("rejects bad fence languages, empty, unlinked, unclosed and mislinked fences", function(own)
			local md = "T\n\n"
				.. fence("lua", "local broken = = 1\n")
				.. fence("Luau", "local a = 1\n")
				.. fence("luau copy", "local a = 1\n", "~~~")
				.. fence("", "plain\n")
				.. fence("toml", "a = 1\n")
				.. fence("", "plain\n", "~~~")
				.. fence("sh extra", "ls\n")
				.. fence("console", "lute run x\n")
				.. fence("json", "{}\n")
				.. fence("text", "plain\n")
				.. fence("sh", "ls\n")
			hasFindings(guide(own, md), {
				"guide.md:3: a `lua` fence is not checked; open it with ```luau and nothing else",
				"guide.md:7: a `Luau` fence is not checked",
				"guide.md:11: a `luau copy` fence is not checked",
				"guide.md:15: a fence with no language is not checked; open it with one of luau, sh, console, json, text and nothing else",
				"guide.md:19: a `toml` fence is not checked; open it with one of luau, sh, ",
				"guide.md:23: a fence with no language is not checked",
				"guide.md:27: a `sh extra` fence is not checked",
			})
			local structural = guide(
				own,
				linked("snippets/shown.luau", "")
					.. linked("snippets/shown.luau", "\n \n")
					.. fragment("This fragment has no source:", "local total = 0\n")
					.. linked("snippets/shown.luau", "local total = 0\n")
					.. fence("luau", "local total = 0\n")
					.. "Text\n\n"
					.. FENCE
					.. "luau\nlocal total = 0\n",
				{ ["examples/snippets/shown.luau"] = SHOWN }
			)
			expect(
				#structural.findings == 5
					and count(structural, "this luau fence is empty") == 2
					and count(structural, "this luau fragment names no file") == 2
					and count(structural, "this fence is never closed") == 1
			):toBe(true)
			local lines = guide(
				own,
				linked("snippets/shown.luau", "for index = 1, 3 do\nend\n")
					.. linked("snippets/shown.luau", "total += index\n")
					.. linked("snippets/shown.luau", "local total = 0\n\nassert(total == 6)\n")
					.. linked("snippets/absent.luau", "local total = 0\n")
					.. linked("snippets/shown.luau", "local total = 0\nfor index = 1, 3 do\n"),
				{ ["examples/snippets/shown.luau"] = SHOWN }
			)
			expect(
				#lines.findings == 4
					and count(lines, "this fragment is not a contiguous run of lines") == 3
					and count(lines, "examples/snippets/absent.luau does not exist") == 1
			):toBe(true)
			local links = guide(
				own,
				fragment(
					"From [a](../examples/snippets/shown.luau) and [b](../examples/snippets/other.luau):",
					"local total = 0\n"
				)
					.. linked("parts/case.verify.luau", "local total = 0\n")
					.. linked("parts/piece.luau", "local total = 0\n")
					.. fragment("From [deep](../examples/parts/deep/piece.luau):", "local total = 0\n")
					.. fragment(
						"From [shown.luau](../examples/snippets/shown.luau) and [the guide](../docs/guide.md#top):",
						"local total = 0\n"
					),
				{
					["examples/snippets/shown.luau"] = SHOWN,
					["examples/snippets/other.luau"] = SHOWN,
					["examples/parts/case.verify.luau"] = SHOWN,
					["examples/parts/piece.luau"] = SHOWN,
					["examples/parts/deep/piece.luau"] = SHOWN,
				}
			)
			hasFindings(links, {
				"guide.md:3: the line before this fragment links 2 example files",
				"case.verify.luau is a specification",
				"examples/parts/run.luau to run it",
				"deep/piece.luau is not ",
				"other.luau: no document shows this snippet",
			})
		end)
	end)

	describe("proof that a fragment ran", function()
		it("catches unreached code and proves live fragments, byte columns, examples and stale cleanup", function(own)
			local function checkDead(body: string, need: string, marks: number?)
				local report = one(own, body)
				hasFindings(report, { need })
				expect(report.proven == 0 and (marks == nil or report.marks == marks)):toBe(true)
			end
			checkDead(
				'\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\n',
				"never reached the end of line 3, line 4 of ",
				2
			)
			checkDead(
				'\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\nend\n',
				"never reached the end of line 3, line 4 of ",
				3
			)
			checkDead(
				'\ttable.insert(reached, "unused")\n\treturn #reached\nend\nlocal function used()\n\ttable.insert(reached, "used")\n\treturn #reached\nend\nassert(used() == 1)\n',
				"never reached the end of line 7, line 8 of ",
				5
			)
			checkDead('\ttable.insert(reached, "unused")\n', "this fragment did not run")
			checkDead(
				'\ttable.insert(reached, "unused")\n\treturn #reached\n',
				"never reached the end of line 7, line 8 of "
			)
			checkDead(
				'table.insert(reached, "late")\nassert(#reached == 2)\n',
				"never reached the end of line 29, line 30 of "
			)
			checkDead(
				"assert(sum == 30 and unused ~= nil)\ndo\n",
				"never reached the end of the statement that holds line 26 of ",
				2
			)
			local live = {
				'local reached = {}\nif false then\n\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\nend\nlocal function unused()\n',
				'\ttable.insert(reached, "used")\n\treturn #reached\n',
				"local settings = {\n\tlease = 30,\n",
				"local sum = math.max(\n\tsettings.lease,\n\tsettings.renew,\n",
			}
			for _, body in live do
				expect(one(own, body).findings):toEqual({})
			end
			local utf =
				'local function label()\n\tlocal mark = "é›" return mark\nend\nlocal first = "é›" local second = label()\nassert(first == second)\n'
			expect(one(own, '\tlocal mark = "é›" return mark\n', utf).marks):toBe(2)
			expect(one(own, 'local first = "é›" local second = label()\n', utf).findings):toEqual({})
			local uncalled = 'local function label()\n\tlocal mark = "é›" return mark\nend\nassert(label ~= nil)\n'
			local dead = one(own, '\tlocal mark = "é›" return mark\n', uncalled)
			hasFindings(dead, { "never reached the end of line 2, line 2 of " })
			expect(
				one(own, "assert(total == 6)\n\n", "local total = 6\nassert(total == 6)\n\nlocal after = total\n").findings
			):toEqual({})
			local many = guide(
				own,
				linked("snippets/shown.luau", '\ttable.insert(reached, "dead")\n')
					.. string.rep(linked("snippets/shown.luau", "local reached = {}\n"), 10),
				{ ["examples/snippets/shown.luau"] = BRANCHES }
			)
			hasFindings(many, { "guide.md:3: this fragment did not run" })
			expect(many.proven):toBe(10)
			local multi = guide(
				own,
				linked("tour/part.luau", '\tlocal greeting = "hello " .. name\n')
					.. linked("tour/part.luau", '\tlocal parting = "bye " .. name\n')
					.. linked("tour/run.luau", 'assert(Part.greet("you") == "hello you")\n'),
				{
					["examples/tour/run.luau"] = 'local Part = require("./part")\nassert(Part.greet("you") == "hello you")\n',
					["examples/tour/part.luau"] = 'local function greet(name: string): string\n\tlocal greeting = "hello " .. name\n\treturn greeting\nend\nlocal function leave(name: string): string\n\tlocal parting = "bye " .. name\n\treturn parting\nend\nreturn { greet = greet, leave = leave }\n',
				}
			)
			hasFindings(multi, { "tour/run.luau never reached the end of line 6 of " })
			expect(multi.proven):toBe(2)
			local brokenRoot = tree(own, {
				["docs/guide.md"] = linked("snippets/broken.luau", "local total = 0\n"),
				["examples/snippets/broken.luau"] = 'local total = 0\nerror("snippet-broke")\n',
				["examples/snippets/hidden.luau"] = "local total = 0\n",
				["examples/snippets/failing.luau"] = 'error("hidden-broke")\n',
			})
			hasFindings(check(brokenRoot, { "docs/guide.md" }), {
				"broken.luau: this file failed; run lute run ",
				"hidden-broke",
				"hidden.luau: no document shows this snippet",
				"failing.luau: no document shows this snippet",
			})
			expect(#fs.listDirectory(brokenRoot .. "/scratch")):toBe(0)
			local unparsed = one(own, "local total = 0\n", "local total = 0\nlocal broken = = 1\n")
			hasFindings(unparsed, { "the file does not parse", "shown.luau: this file failed" })
			local staleRoot = tree(own, {
				["scratch/snippet-check-1-snippets/old.luau"] = "return 1\n",
				["scratch/other/kept.luau"] = "return 1\n",
			})
			Snippets.host(staleRoot .. "/examples", staleRoot .. "/scratch", 3600)
			expect(#fs.listDirectory(staleRoot .. "/scratch")):toBe(2)
			Snippets.host(staleRoot .. "/examples", staleRoot .. "/scratch", -1)
			expect(#fs.listDirectory(staleRoot .. "/scratch")):toBe(1)
		end)
	end)

	describe("unrun fragments, gate commands and marker placement", function()
		local body = 'local Players = game:GetService("Players")\n'
		local door = "lute run tools/gate.luau --file src/door.verify.luau"

		it("enforces unrun naming, allow-list ownership, parseability and exclusivity with links", function(own)
			hasFindings(
				guide(
					own,
					fragment("This engine fragment is not run by the snippet check:", "local broken = = 1\n")
						.. fragment("The engine fragment `Engine_Host` is not run:", body)
						.. fragment("The engine fragment `engine--host` is not run:", body)
						.. fragment("The engine fragment `engine-host` is described here:", body)
				),
				{
					"says it is not run but gives no name",
					"name `Engine_Host` must be lower-case words joined by hyphens",
					"name `engine--host` must be lower-case words joined by hyphens",
					"this luau fragment names no file",
				}
			)
			local owned = check(
				tree(own, {
					["docs/guide.md"] = fragment("The engine fragment `engine-host` is not run:", body)
						.. fragment("The engine fragment `engine-host` is not run:", body)
						.. fragment("The engine fragment `engine-other` is not run:", body)
						.. fragment("The engine fragment `engine-moved` is not run:", body),
					["docs/other.md"] = "Nothing here.\n",
				}),
				{ "docs/guide.md", "docs/other.md" },
				{
					["engine-host"] = "docs/guide.md",
					["engine-moved"] = "docs/other.md",
					["engine-gone"] = "docs/other.md",
				}
			)
			hasFindings(owned, {
				"unrun fragment `engine-host` is already used at ",
				"unrun fragment `engine-other` is not on the allow-list",
				"unrun fragment `engine-moved` belongs to ",
				"allow-list expects the unrun fragment `engine-gone` here",
			})
			hasFindings(
				guide(
					own,
					fragment("The engine fragment `engine-host` is not run:", "local broken = = 1\n")
						.. fragment(
							"The engine fragment `engine-linked` from [shown.luau](../examples/snippets/shown.luau) is not run:",
							body
						),
					{ ["examples/snippets/shown.luau"] = SHOWN },
					{ ["engine-host"] = "docs/guide.md" }
				),
				{
					"unrun fragment `engine-host` does not parse as Luau",
					"the line before this fragment links ",
					"shown.luau: no document shows this snippet",
				}
			)
		end)

		it("resolves valid gate commands and rejects missing files, parse failures and unmatched titles", function(own)
			local ok = guide(
				own,
				shell({
					door,
					door .. ' --name "opens a door once"',
					door .. ' --name "keeps a \\"quoted\\" word"',
					door .. ' --file src/window.verify.luau --name "opens a window"',
					"lute run tools/gate.luau --tier fast",
					"lute run tools/other.luau --file src/absent.luau",
				})
					.. fence("console", "$ " .. door .. " --name 'a door'\nok\n")
					.. fence("text", "lute run tools/gate.luau --file src/absent.verify.luau\n"),
				{
					["src/door.verify.luau"] = CASES,
					["src/window.verify.luau"] = string.gsub(CASES, "opens a door once", "opens a window"),
				}
			)
			expect(ok.findings):toEqual({})
			expect(ok.commands):toBe(5)
			hasFindings(
				guide(
					own,
					shell({
						"lute run tools/gate.luau --file src/absent.verify.luau",
						'lute run tools/gate.luau --file src/broken.verify.luau --name "opens"',
						door .. ' --name "opens a window"',
						door .. ' --name "group title"',
						door .. ' --name "waits for later"',
						"ls",
						door .. ' --name "Opens a door once"',
						'lute run tools/gate.luau --name "opens a door once"',
						door .. ' --name "hides inside a case"',
					})
						.. fence("console", "$ " .. door .. ' --file src/gone.verify.luau --name "opens a door once"\n'),
					{ ["src/door.verify.luau"] = CASES, ["src/broken.verify.luau"] = "local broken = = 1\n" }
				),
				{
					"names src/absent.verify.luau, which does not exist",
					"names src/gone.verify.luau, which does not exist",
					"names src/broken.verify.luau, which does not parse",
					'title that contains "opens a window"; --name selects cases by their own title, not by a group',
					'title that contains "group title"',
					'title that contains "waits for later"',
					'title that contains "Opens a door once"',
					"selects cases with --name and no --file",
					'title that contains "hides inside',
				}
			)
		end)

		it("places markers for ended, enclosing and block-ending statements and instruments columns", function()
			local source =
				"local function pick(list: { number }): number\n\tfor _, value in list do\n\t\tif value > 1 then\n\t\t\tbreak\n\t\tend\n\tend\n\treturn math.max(\n\t\t1,\n\t\t2\n\t)\nend\nlocal picked = pick({\n\t1,\n\t2,\n})\n"
			local function checkPlan(first: number, last: number, want: { string })
				expect(places((Snippets.plan(source, first, last)))):toEqual(want)
			end
			checkPlan(11, 11, { "11:4" })
			checkPlan(12, 15, { "15:3" })
			checkPlan(3, 5, { "5:6" })
			checkPlan(1, 15, { "11:4", "15:3" })
			checkPlan(5, 6, { "6:5", "5:6" })
			checkPlan(13, 13, { "15:3" })
			checkPlan(12, 12, { "15:3" })
			checkPlan(2, 2, { "6:5" })
			checkPlan(2, 3, { "5:6" })
			checkPlan(4, 4, { "4:4" })
			checkPlan(8, 10, { "7:2" })
			checkPlan(10, 10, { "7:2" })
			checkPlan(4, 6, { "6:5", "5:6", "4:4" })
			local tail = assert((Snippets.plan(source, 13, 13)))
			expect(tail[1].tail and tail[1].shown == 13):toBe(true)
			expect(assert((Snippets.plan(source, 3, 5)))[1].tail):toBe(false)
			expect(places((Snippets.plan("if true then return end\n", 1, 1)))):toEqual({ "1:24" })
			expect(places((Snippets.plan("local function f()\n\tlocal a = 1 return a\nend\n", 2, 2)))):toEqual({
				"2:13",
				"2:14",
			})
			expect(places((Snippets.plan("run(function() step() end,\n\t2)\n", 1, 1)))):toEqual({ "1:22" })
			local points, outside = Snippets.plan(source, 40, 40)
			expect(points == nil and outside == "no statement holds line 40"):toBe(true)
			local broken, failure = Snippets.plan("local a = = 1\n", 1, 1)
			expect(broken == nil and string.find(failure or "", "the file does not parse", 1, true) == 1):toBe(true)
			expect(Snippets.instrument("a()\nif b then return end\n", {
				{ line = 1, column = 4, token = "one" },
				{ line = 2, column = 11, token = "two" },
				{ line = 2, column = 11, token = "again" },
				{ line = 2, column = 21, token = "three" },
			})):toBe('a() print("one"); \nif b then  print("again");  print("two"); return end print("three"); \n')
		end)
	end)
end
