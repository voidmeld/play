--!strict

local Bdd = require("@verify/src/bdd")
local Snippets = require("./snippets")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

local FENCE = "```"
local LINK = "From [%s](../examples/%s):"
local sequence = 0

local SHOWN = [[
local total = 0
for index = 1, 3 do
	total += index
end
assert(total == 6)
]]

local BRANCHES = [[
local reached = {}
if false then
	table.insert(reached, "dead")
	assert(#reached == 1)
end
local function unused()
	table.insert(reached, "unused")
	return #reached
end
local function used()
	table.insert(reached, "used")
	return #reached
end
assert(used() == 1)
local settings = {
	lease = 30,
	renew = 10,
	retry = 2,
}
local sum = math.max(
	settings.lease,
	settings.renew,
	settings.retry
)
assert(sum == 30 and unused ~= nil)
do
	return
end
table.insert(reached, "late")
assert(#reached == 2)
]]

local CASES = [[
return function(suite)
	local describe, it, itSkip = suite.describe, suite.it, suite.itSkip
	describe("group title", function()
		it("opens a door once", function()
			it("hides inside a case", function() end)
		end)
		it(
			"keeps a \"quoted\" word in a title that the formatter moves to a line of its own",
			function() end
		)
		itSkip("waits for later", "reason")
	end)
end
]]

local LANGUAGES = { "luau", "sh", "console", "json", "text" }

local function fragment(introduction: string, body: string): string
	return introduction .. "\n\n" .. FENCE .. "luau\n" .. body .. FENCE .. "\n\n"
end

local function linked(path: string, body: string): string
	return fragment(LINK:format(path, path), body)
end

local function shell(language: string, lines: string): string
	return "Run:\n\n" .. FENCE .. language .. "\n" .. lines .. FENCE .. "\n\n"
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
		fs.createDirectory(root .. "/" .. (string.match(path, "^(.*)/[^/]*$") or ""), { makeParents = true })
		fs.writeStringToFile(root .. "/" .. path, text)
	end
	return root
end

local function check(root: string, documents: { string }, unrun: { [string]: string }?): Snippets.Report
	local rooted: { string } = {}
	for _, document in documents do
		table.insert(rooted, root .. "/" .. document)
	end
	local allowed: { [string]: string } = {}
	for name, document in unrun or {} do
		allowed[name] = root .. "/" .. document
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

	local function one(own: Bdd.Own, body: string, source: string?): Snippets.Report
		local root = tree(own, {
			["docs/guide.md"] = linked("snippets/shown.luau", body),
			["examples/snippets/shown.luau"] = source or BRANCHES,
		})
		return check(root, { "docs/guide.md" })
	end

	describe("documented fragments", function()
		it("passes a linked fragment that runs and a listed fragment that is not run", function(own)
			local root = tree(own, {
				["shared.luau"] = "return 6\n",
				["docs/guide.md"] = linked("snippets/shown.luau", "for index = 1, 3 do\n\ttotal += index\nend\n")
					.. fragment(
						"The engine fragment `engine-host` is not run by the snippet check:",
						'local Players = game:GetService("Players")\n'
					),
				["examples/snippets/shown.luau"] = 'local shared = require("../../shared")\n'
					.. SHOWN
					.. "assert(shared == total)\n",
				["examples/snippets/shown.verify.luau"] = 'error("a specification is not a snippet")\n',
			})
			local report = check(root, { "docs/guide.md" }, { ["engine-host"] = "docs/guide.md" })
			expect(report.findings):toEqual({})
			expect(report.ran):toBe(1)
			expect(report.proven):toBe(1)
			expect(report.unrun):toBe(1)
			expect(#fs.listDirectory(root .. "/scratch")):toBe(0)
		end)

		it("resolves links from nested documents and reads every listed document", function(own)
			local root = tree(own, {
				["docs/examples/tour.md"] = fragment(
					"From [shown.luau](../../examples/snippets/shown.luau):",
					"assert(total == 6)\n"
				),
				["README.md"] = fragment("From [shown.luau](examples/snippets/shown.luau):", "local total = 0\n"),
				["examples/snippets/shown.luau"] = SHOWN,
			})
			local report = check(root, { "docs/examples/tour.md", "README.md", "docs/absent.md" })
			expect(report.proven):toBe(2)
			expect(#report.findings):toBe(1)
			expect(count(report, "docs/absent.md: this document does not exist")):toBe(1)
		end)

		it("rejects lua fences and other spellings of the language", function(own)
			local root = tree(own, {
				["docs/guide.md"] = "Text\n\n"
					.. FENCE
					.. "lua\nlocal broken = = 1\n"
					.. FENCE
					.. "\n\nText\n\n"
					.. FENCE
					.. "Luau\nlocal a = 1\n"
					.. FENCE
					.. "\n\nText\n\n~~~luau copy\nlocal a = 1\n~~~\n\nText\n\n"
					.. FENCE
					.. "console\nlute run x\n"
					.. FENCE
					.. "\n",
			})
			local report = check(root, { "docs/guide.md" })
			expect(#report.findings):toBe(3)
			expect(count(report, "guide.md:3: a `lua` fence is not checked; open it with ```luau and nothing else")):toBe(
				1
			)
			expect(count(report, "guide.md:9: a `Luau` fence is not checked")):toBe(1)
			expect(count(report, "guide.md:15: a `luau copy` fence is not checked")):toBe(1)
		end)

		it("requires a known language on every fence", function(own)
			local root = tree(own, {
				["docs/guide.md"] = "Text\n\n"
					.. FENCE
					.. "\nplain\n"
					.. FENCE
					.. "\n\n"
					.. FENCE
					.. "toml\na = 1\n"
					.. FENCE
					.. "\n\n~~~\nplain\n~~~\n\n"
					.. FENCE
					.. "sh extra\nls\n"
					.. FENCE
					.. "\n\n"
					.. FENCE
					.. "json\n{}\n"
					.. FENCE
					.. "\n\n"
					.. FENCE
					.. "text\nplain\n"
					.. FENCE
					.. "\n\n"
					.. FENCE
					.. "sh\nls\n"
					.. FENCE
					.. "\n",
			})
			local report = check(root, { "docs/guide.md" })
			expect(
				count(
					report,
					"guide.md:3: a fence with no language is not checked; open it with one of luau, sh, console, json, text and nothing else"
				)
			):toBe(1)
			expect(count(report, "guide.md:7: a `toml` fence is not checked; open it with one of luau, sh, ")):toBe(1)
			expect(count(report, "guide.md:11: a fence with no language is not checked")):toBe(1)
			expect(count(report, "guide.md:15: a `sh extra` fence is not checked")):toBe(1)
			expect(#report.findings):toBe(4)
		end)

		it("rejects an empty fence, an unlinked fence and a fence that never closes", function(own)
			local root = tree(own, {
				["docs/guide.md"] = linked("snippets/shown.luau", "")
					.. linked("snippets/shown.luau", "\n \n")
					.. fragment("This fragment has no source:", "local total = 0\n")
					.. linked("snippets/shown.luau", "local total = 0\n")
					.. FENCE
					.. "luau\nlocal total = 0\n"
					.. FENCE
					.. "\n\nText\n\n"
					.. FENCE
					.. "luau\nlocal total = 0\n",
				["examples/snippets/shown.luau"] = SHOWN,
			})
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "this luau fence is empty")):toBe(2)
			expect(count(report, "guide.md:15: this luau fragment names no file")):toBe(1)
			expect(count(report, "guide.md:25: this luau fragment names no file")):toBe(1)
			expect(count(report, "guide.md:31: this fence is never closed")):toBe(1)
			expect(#report.findings):toBe(5)
			expect(report.proven):toBe(1)
		end)

		it("skips fences inside a longer fence", function(own)
			local root = tree(own, {
				["docs/guide.md"] = FENCE
					.. "`text\n"
					.. FENCE
					.. "lua\nlocal a = 1\n"
					.. FENCE
					.. "\n"
					.. FENCE
					.. "`\n",
			})
			expect(check(root, { "docs/guide.md" }).findings):toEqual({})
		end)

		it("requires the fragment to be whole lines of the linked file in order", function(own)
			local root = tree(own, {
				["docs/guide.md"] = linked("snippets/shown.luau", "for index = 1, 3 do\nend\n")
					.. linked("snippets/shown.luau", "total += index\n")
					.. linked("snippets/shown.luau", "local total = 0\n\nassert(total == 6)\n")
					.. linked("snippets/absent.luau", "local total = 0\n")
					.. linked("snippets/shown.luau", "local total = 0\nfor index = 1, 3 do\n"),
				["examples/snippets/shown.luau"] = SHOWN,
			})
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "guide.md:3: this fragment is not a contiguous run of lines")):toBe(1)
			expect(count(report, "guide.md:10: this fragment is not a contiguous run of lines")):toBe(1)
			expect(count(report, "guide.md:16: this fragment is not a contiguous run of lines")):toBe(1)
			expect(count(report, "guide.md:24: ")):toBe(1)
			expect(count(report, "examples/snippets/absent.luau does not exist")):toBe(1)
			expect(#report.findings):toBe(4)
			expect(report.proven):toBe(1)
		end)

		it("refuses a line that links two example files, a specification or a folder with no run file", function(own)
			local root = tree(own, {
				["docs/guide.md"] = fragment(
					"From [a](../examples/snippets/shown.luau) and [b](../examples/snippets/other.luau):",
					"local total = 0\n"
				) .. linked("parts/case.verify.luau", "local total = 0\n") .. linked(
					"parts/piece.luau",
					"local total = 0\n"
				) .. fragment("From [deep](../examples/parts/deep/piece.luau):", "local total = 0\n") .. fragment(
					"From [shown.luau](../examples/snippets/shown.luau) and [the guide](../docs/guide.md#top):",
					"local total = 0\n"
				),
				["examples/snippets/shown.luau"] = SHOWN,
				["examples/snippets/other.luau"] = SHOWN,
				["examples/parts/case.verify.luau"] = SHOWN,
				["examples/parts/piece.luau"] = SHOWN,
				["examples/parts/deep/piece.luau"] = SHOWN,
			})
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "guide.md:3: the line before this fragment links 2 example files")):toBe(1)
			expect(count(report, "case.verify.luau is a specification")):toBe(1)
			expect(count(report, "examples/parts/run.luau to run it")):toBe(1)
			expect(count(report, "deep/piece.luau is not ")):toBe(1)
			expect(count(report, "other.luau: no document shows this snippet")):toBe(1)
			expect(#report.findings):toBe(5)
			expect(report.proven):toBe(1)
		end)
	end)

	describe("proof that a fragment ran", function()
		it("fails a fragment inside a branch that never runs", function(own)
			local report = one(own, '\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\n')
			expect(count(report, "guide.md:3: this fragment did not run")):toBe(1)
			expect(count(report, "never reached the end of line 3, line 4 of ")):toBe(1)
			expect(#report.findings):toBe(1)
			expect(report.proven):toBe(0)
			expect(report.marks):toBe(2)
		end)

		it("fails a fragment whose last statement runs after statements that never do", function(own)
			local closing = one(own, '\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\nend\n')
			expect(count(closing, "guide.md:3: this fragment did not run")):toBe(1)
			expect(count(closing, "never reached the end of line 3, line 4 of ")):toBe(1)
			expect(#closing.findings):toBe(1)
			expect(closing.proven):toBe(0)
			expect(closing.marks):toBe(3)
			local across = one(
				own,
				'\ttable.insert(reached, "unused")\n\treturn #reached\nend\nlocal function used()\n'
					.. '\ttable.insert(reached, "used")\n\treturn #reached\nend\nassert(used() == 1)\n'
			)
			expect(count(across, "never reached the end of line 7, line 8 of ")):toBe(1)
			expect(#across.findings):toBe(1)
			expect(across.marks):toBe(5)
		end)

		it(
			"marks every statement that ends in a fragment and not the statements inside one it shows whole",
			function(own)
				local report = one(
					own,
					'local reached = {}\nif false then\n\ttable.insert(reached, "dead")\n\tassert(#reached == 1)\nend\n'
						.. "local function unused()\n"
				)
				expect(report.findings):toEqual({})
				expect(report.proven):toBe(1)
				expect(report.marks):toBe(3)
			end
		)

		it("marks statements that share a line and counts columns in bytes", function(own)
			local source = 'local function label()\n\tlocal mark = "é›" return mark\nend\n'
				.. 'local first = "é›" local second = label()\nassert(first == second)\n'
			local body = one(own, '\tlocal mark = "é›" return mark\n', source)
			expect(body.findings):toEqual({})
			expect(body.marks):toBe(2)
			local line = one(own, 'local first = "é›" local second = label()\n', source)
			expect(line.findings):toEqual({})
			expect(line.marks):toBe(2)
			local idle = one(
				own,
				'\tlocal mark = "é›" return mark\n',
				'local function label()\n\tlocal mark = "é›" return mark\nend\nassert(label ~= nil)\n'
			)
			expect(count(idle, "never reached the end of line 2, line 2 of ")):toBe(1)
		end)

		it("tells the marker of one statement from a marker whose number starts with it", function(own)
			local guide = linked("snippets/shown.luau", '\ttable.insert(reached, "dead")\n')
			for _ = 1, 10 do
				guide ..= linked("snippets/shown.luau", "local reached = {}\n")
			end
			local root = tree(own, { ["docs/guide.md"] = guide, ["examples/snippets/shown.luau"] = BRANCHES })
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "guide.md:3: this fragment did not run")):toBe(1)
			expect(#report.findings):toBe(1)
			expect(report.proven):toBe(10)
			expect(report.marks):toBe(11)
		end)

		it("fails a fragment inside a function that is never called and passes one that is", function(own)
			local dead = one(own, '\ttable.insert(reached, "unused")\n')
			expect(count(dead, "this fragment did not run")):toBe(1)
			local returned = one(own, '\ttable.insert(reached, "unused")\n\treturn #reached\n')
			expect(count(returned, "never reached the end of line 7, line 8 of ")):toBe(1)
			local live = one(own, '\ttable.insert(reached, "used")\n\treturn #reached\n')
			expect(live.findings):toEqual({})
			expect(live.proven):toBe(1)
		end)

		it("fails a fragment after an early return", function(own)
			local report = one(own, 'table.insert(reached, "late")\nassert(#reached == 2)\n')
			expect(count(report, "this fragment did not run")):toBe(1)
			expect(count(report, "never reached the end of line 29, line 30 of ")):toBe(1)
			expect(#report.findings):toBe(1)
		end)

		it("proves a fragment that ends inside a table constructor or a call", function(own)
			local constructor = one(own, "local settings = {\n\tlease = 30,\n")
			expect(constructor.findings):toEqual({})
			expect(constructor.proven):toBe(1)
			local call = one(own, "local sum = math.max(\n\tsettings.lease,\n\tsettings.renew,\n")
			expect(call.findings):toEqual({})
			expect(call.proven):toBe(1)
			local header = one(own, "assert(sum == 30 and unused ~= nil)\ndo\n")
			expect(count(header, "never reached the end of the statement that holds line 26 of ")):toBe(1)
			expect(header.marks):toBe(2)
		end)

		it("proves each fragment of one file on its own", function(own)
			local root = tree(own, {
				["docs/guide.md"] = linked("snippets/shown.luau", "assert(used() == 1)\n")
					.. linked("snippets/shown.luau", '\ttable.insert(reached, "dead")\n')
					.. linked("snippets/shown.luau", "local reached = {}\n"),
				["examples/snippets/shown.luau"] = BRANCHES,
			})
			local report = check(root, { "docs/guide.md" })
			expect(report.ran):toBe(1)
			expect(report.proven):toBe(2)
			expect(#report.findings):toBe(1)
			expect(count(report, "guide.md:9: this fragment did not run")):toBe(1)
		end)

		it("takes the last line that is not blank as the end of a fragment", function(own)
			local report =
				one(own, "assert(total == 6)\n\n", "local total = 6\nassert(total == 6)\n\nlocal after = total\n")
			expect(report.findings):toEqual({})
			expect(report.proven):toBe(1)
		end)

		it("runs a module of an example through its run file", function(own)
			local root = tree(own, {
				["docs/guide.md"] = linked("tour/part.luau", '\tlocal greeting = "hello " .. name\n')
					.. linked("tour/part.luau", '\tlocal parting = "bye " .. name\n')
					.. linked("tour/run.luau", 'assert(Part.greet("you") == "hello you")\n'),
				["examples/tour/run.luau"] = 'local Part = require("./part")\nassert(Part.greet("you") == "hello you")\n',
				["examples/tour/part.luau"] = "local function greet(name: string): string\n"
					.. '\tlocal greeting = "hello " .. name\n'
					.. "\treturn greeting\nend\n"
					.. "local function leave(name: string): string\n"
					.. '\tlocal parting = "bye " .. name\n'
					.. "\treturn parting\nend\n"
					.. "return { greet = greet, leave = leave }\n",
			})
			local report = check(root, { "docs/guide.md" })
			expect(report.ran):toBe(1)
			expect(report.proven):toBe(2)
			expect(#report.findings):toBe(1)
			expect(count(report, "guide.md:9: this fragment did not run")):toBe(1)
			expect(count(report, "tour/run.luau never reached the end of line 6 of ")):toBe(1)
			expect(#fs.listDirectory(root .. "/scratch")):toBe(0)
		end)

		it("reports a snippet that fails or that no document shows, and leaves no copy", function(own)
			local root = tree(own, {
				["docs/guide.md"] = linked("snippets/broken.luau", "local total = 0\n"),
				["examples/snippets/broken.luau"] = 'local total = 0\nerror("snippet-broke")\n',
				["examples/snippets/hidden.luau"] = "local total = 0\n",
				["examples/snippets/failing.luau"] = 'error("hidden-broke")\n',
			})
			local report = check(root, { "docs/guide.md" })
			expect(report.ran):toBe(3)
			expect(report.proven):toBe(0)
			expect(count(report, "broken.luau: this file failed; run lute run ")):toBe(1)
			expect(count(report, "snippet-broke")):toBe(1)
			expect(count(report, "examples/snippets/broken.luau:2")):toBe(1)
			expect(count(report, "hidden-broke")):toBe(1)
			expect(count(report, "hidden.luau: no document shows this snippet")):toBe(1)
			expect(count(report, "failing.luau: no document shows this snippet")):toBe(1)
			expect(#report.findings):toBe(4)
			expect(#fs.listDirectory(root .. "/scratch")):toBe(0)
		end)

		it("removes a stale copy that a stopped run left and keeps a recent one", function(own)
			local root = tree(own, {
				["scratch/snippet-check-1-snippets/old.luau"] = "return 1\n",
				["scratch/other/kept.luau"] = "return 1\n",
			})
			Snippets.host(root .. "/examples", root .. "/scratch", 3600)
			expect(#fs.listDirectory(root .. "/scratch")):toBe(2)
			Snippets.host(root .. "/examples", root .. "/scratch", -1)
			local left = fs.listDirectory(root .. "/scratch")
			expect(#left):toBe(1)
			expect(left[1].name):toBe("other")
		end)

		it("reports a linked file that does not parse", function(own)
			local report = one(own, "local total = 0\n", "local total = 0\nlocal broken = = 1\n")
			expect(count(report, "no marker fits lines 1 to 1 of ")):toBe(1)
			expect(count(report, "the file does not parse")):toBe(1)
			expect(count(report, "shown.luau: this file failed")):toBe(1)
			expect(#report.findings):toBe(2)
		end)
	end)

	describe("fragments that are not run", function()
		local body = 'local Players = game:GetService("Players")\n'
		local function unrun(introduction: string, text: string?): string
			return fragment(introduction, text or body)
		end

		it("requires a name after the words", function(own)
			local root = tree(own, {
				["docs/guide.md"] = unrun(
					"This engine fragment is not run by the snippet check:",
					"local broken = = 1\n"
				) .. unrun("The engine fragment `Engine_Host` is not run:") .. unrun(
					"The engine fragment `engine--host` is not run:"
				) .. unrun("The engine fragment `engine-host` is described here:"),
			})
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "guide.md:3: the line before this fragment says it is not run but gives no name")):toBe(
				1
			)
			expect(count(report, "the fragment name `Engine_Host` must be lower-case words joined by hyphens")):toBe(1)
			expect(count(report, "the fragment name `engine--host` must be lower-case words joined by hyphens")):toBe(1)
			expect(count(report, "guide.md:21: this luau fragment names no file")):toBe(1)
			expect(#report.findings):toBe(4)
			expect(report.unrun):toBe(0)
		end)

		it("holds every name to the allow-list, one document and one use", function(own)
			local root = tree(own, {
				["docs/guide.md"] = unrun("The engine fragment `engine-host` is not run:")
					.. unrun("The engine fragment `engine-host` is not run:")
					.. unrun("The engine fragment `engine-other` is not run:")
					.. unrun("The engine fragment `engine-moved` is not run:"),
				["docs/other.md"] = "Nothing here.\n",
			})
			local report = check(root, { "docs/guide.md", "docs/other.md" }, {
				["engine-host"] = "docs/guide.md",
				["engine-moved"] = "docs/other.md",
				["engine-gone"] = "docs/other.md",
			})
			expect(count(report, "guide.md:9: the unrun fragment `engine-host` is already used at ")):toBe(1)
			expect(count(report, "guide.md:15: the unrun fragment `engine-other` is not on the allow-list")):toBe(1)
			expect(count(report, "guide.md:21: the unrun fragment `engine-moved` belongs to ")):toBe(1)
			expect(count(report, "docs/other.md: the allow-list expects the unrun fragment `engine-gone` here")):toBe(1)
			expect(#report.findings):toBe(4)
			expect(report.unrun):toBe(4)
		end)

		it("parses a listed fragment and refuses a line that also links a file", function(own)
			local root = tree(own, {
				["docs/guide.md"] = unrun("The engine fragment `engine-host` is not run:", "local broken = = 1\n")
					.. unrun(
						"The engine fragment `engine-linked` from [shown.luau](../examples/snippets/shown.luau) is not run:"
					),
				["examples/snippets/shown.luau"] = SHOWN,
			})
			local report = check(root, { "docs/guide.md" }, { ["engine-host"] = "docs/guide.md" })
			expect(count(report, "guide.md:3: the unrun fragment `engine-host` does not parse as Luau")):toBe(1)
			expect(count(report, "guide.md:9: the line before this fragment links ")):toBe(1)
			expect(count(report, "shown.luau: no document shows this snippet")):toBe(1)
			expect(#report.findings):toBe(3)
		end)
	end)

	describe("documented gate commands", function()
		local door = "lute run tools/gate.luau --file src/door.verify.luau"

		it("passes a command whose specification exists and holds a case with that title", function(own)
			local root = tree(own, {
				["docs/guide.md"] = shell("sh", door .. "\n")
					.. shell("sh", door .. ' --name "opens a door once"\n')
					.. shell("console", "$ " .. door .. " --name 'a door'\nok\n")
					.. shell("sh", door .. ' --name "keeps a \\"quoted\\" word"\n')
					.. shell("sh", door .. ' --file src/window.verify.luau --name "opens a window"\n')
					.. shell(
						"sh",
						"lute run tools/gate.luau --tier fast\nlute run tools/other.luau --file src/absent.luau\n"
					)
					.. shell("text", "lute run tools/gate.luau --file src/absent.verify.luau\n"),
				["src/door.verify.luau"] = CASES,
				["src/window.verify.luau"] = string.gsub(CASES, "opens a door once", "opens a window"),
			})
			local report = check(root, { "docs/guide.md" })
			expect(report.findings):toEqual({})
			expect(report.commands):toBe(5)
		end)

		it("fails a command that names a missing specification", function(own)
			local root = tree(own, {
				["docs/guide.md"] = shell("sh", "lute run tools/gate.luau --file src/absent.verify.luau\n")
					.. shell("console", "$ " .. door .. ' --file src/gone.verify.luau --name "opens a door once"\n')
					.. shell("sh", 'lute run tools/gate.luau --file src/broken.verify.luau --name "opens"\n'),
				["src/door.verify.luau"] = CASES,
				["src/broken.verify.luau"] = "local broken = = 1\n",
			})
			local report = check(root, { "docs/guide.md" })
			expect(count(report, "guide.md:4: this command names src/absent.verify.luau, which does not exist")):toBe(1)
			expect(count(report, "guide.md:10: this command names src/gone.verify.luau, which does not exist")):toBe(1)
			expect(count(report, "guide.md:16: this command names src/broken.verify.luau, which does not parse")):toBe(
				1
			)
			expect(#report.findings):toBe(3)
			expect(report.commands):toBe(3)
		end)

		it("fails a command whose title no case of the specification holds", function(own)
			local root = tree(own, {
				["docs/guide.md"] = shell("sh", door .. ' --name "opens a window"\n')
					.. shell("sh", door .. ' --name "group title"\n')
					.. shell("sh", door .. ' --name "waits for later"\n')
					.. shell("sh", "ls\n" .. door .. ' --name "Opens a door once"\n')
					.. shell("sh", 'lute run tools/gate.luau --name "opens a door once"\n')
					.. shell("sh", door .. ' --name "hides inside a case"\n'),
				["src/door.verify.luau"] = CASES,
			})
			local report = check(root, { "docs/guide.md" })
			expect(
				count(
					report,
					'guide.md:4: no case of src/door.verify.luau has a title that contains "opens a window"; --name selects cases by their own title, not by a group'
				)
			):toBe(1)
			expect(
				count(report, 'guide.md:10: no case of src/door.verify.luau has a title that contains "group title"')
			):toBe(1)
			expect(
				count(
					report,
					'guide.md:16: no case of src/door.verify.luau has a title that contains "waits for later"'
				)
			):toBe(1)
			expect(
				count(
					report,
					'guide.md:23: no case of src/door.verify.luau has a title that contains "Opens a door once"'
				)
			):toBe(1)
			expect(count(report, "guide.md:29: this command selects cases with --name and no --file")):toBe(1)
			expect(
				count(report, 'guide.md:35: no case of src/door.verify.luau has a title that contains "hides inside')
			):toBe(1)
			expect(#report.findings):toBe(6)
		end)
	end)

	describe("marker placement", function()
		local source = table.concat({
			"local function pick(list: { number }): number",
			"\tfor _, value in list do",
			"\t\tif value > 1 then",
			"\t\t\tbreak",
			"\t\tend",
			"\tend",
			"\treturn math.max(",
			"\t\t1,",
			"\t\t2",
			"\t)",
			"end",
			"local picked = pick({",
			"\t1,",
			"\t2,",
			"})",
			"",
		}, "\n")

		it("marks the end of every statement that ends in the shown lines", function()
			expect(places((Snippets.plan(source, 11, 11)))):toEqual({ "11:4" })
			expect(places((Snippets.plan(source, 12, 15)))):toEqual({ "15:3" })
			expect(places((Snippets.plan(source, 3, 5)))):toEqual({ "5:6" })
			expect(places((Snippets.plan(source, 1, 15)))):toEqual({ "11:4", "15:3" })
			expect(places((Snippets.plan(source, 5, 6)))):toEqual({ "6:5", "5:6" })
		end)

		it("marks the statement that holds a last line which ends none", function()
			local points = assert((Snippets.plan(source, 13, 13)))
			expect(places(points)):toEqual({ "15:3" })
			expect(points[1].tail):toBe(true)
			expect(points[1].shown):toBe(13)
			expect(places((Snippets.plan(source, 12, 12)))):toEqual({ "15:3" })
			expect(places((Snippets.plan(source, 2, 2)))):toEqual({ "6:5" })
			expect(places((Snippets.plan(source, 2, 3)))):toEqual({ "5:6" })
			local closed = assert((Snippets.plan(source, 3, 5)))
			expect(closed[1].tail):toBe(false)
			expect(closed[1].shown):toBe(5)
		end)

		it("marks a statement that must end its block before it", function()
			expect(places((Snippets.plan(source, 4, 4)))):toEqual({ "4:4" })
			expect(places((Snippets.plan(source, 8, 10)))):toEqual({ "7:2" })
			expect(places((Snippets.plan(source, 10, 10)))):toEqual({ "7:2" })
			expect(places((Snippets.plan(source, 4, 6)))):toEqual({ "6:5", "5:6", "4:4" })
			expect(places((Snippets.plan("if true then return end\n", 1, 1)))):toEqual({ "1:24" })
			expect(places((Snippets.plan("local function f()\n\tlocal a = 1 return a\nend\n", 2, 2)))):toEqual({
				"2:13",
				"2:14",
			})
			expect(places((Snippets.plan("run(function() step() end,\n\t2)\n", 1, 1)))):toEqual({ "1:22" })
		end)

		it("refuses a line outside every statement and a file that does not parse", function()
			local points, outside = Snippets.plan(source, 40, 40)
			expect(points):toBeNil()
			expect(outside):toBe("no statement holds line 40")
			local broken, failure = Snippets.plan("local a = = 1\n", 1, 1)
			expect(broken):toBeNil()
			expect((string.find(failure or "", "the file does not parse", 1, true))):toBe(1)
		end)

		it("adds every marker at its column and keeps every line on its line", function()
			local marked = Snippets.instrument("a()\nif b then return end\n", {
				{ line = 1, column = 4, token = "one" },
				{ line = 2, column = 11, token = "two" },
				{ line = 2, column = 11, token = "again" },
				{ line = 2, column = 21, token = "three" },
			})
			expect(marked):toBe(
				'a() print("one"); \n' .. 'if b then  print("again");  print("two"); return end print("three"); \n'
			)
		end)
	end)
end
