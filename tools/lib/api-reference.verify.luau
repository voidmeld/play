--!strict

local Bdd = require("@verify/src/bdd")
local Reference = require("./api-reference")
local Verify = require("@verify/src/core")

local source = [[
export type State<T> = {
	values: { T },
}
export type Verdict =
	| "hold"
	| "leash"
local function hiddenImplementation(value: number): number
	return value + 1
end
local function build<T>(
	value: T
)
	local function read(): T
		return value
	end
	return table.freeze({ read = read })
end
local function named()
	local Operations = {}
	function Operations.reset(value: number): boolean
		return value > 0
	end
	return table.freeze(Operations)
end
return table.freeze({ create = build, named = named })
]]

local family = [[
local Allies = require("./social/allies")
local Kernel = require("../kernel/value")
local syntax = require("@std/syntax")
export type AlliesEntry = Allies.Entry
export type AlliesView<T> = Allies.View<T>
export type Raw = Kernel.Raw
export type Node = syntax.CstStat
export type Mixed = Allies.Entry & { read extra: number }
export type Own = { read value: number }
local LIMIT = 4
local function count(value: number): number
	return value
end
local api = { allies = Allies, limit = LIMIT, count = count, label = "family" }
return table.freeze(api)
]]

local passed = [[
local Internal = require("../internal/shape")
export type Raw = Internal.Raw
return Internal
]]

local shape = [[
local Shape = { LIMIT = 4, kept = true }
function Shape.whole(value: unknown): number?
	return nil
end
local function text(value: unknown): string?
	return nil
end
Shape.text = text
Shape.LIMIT = 8
return table.freeze(Shape)
]]

local function has(docs: string, text: string): boolean
	return string.find(docs, text, 1, true) ~= nil
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("API declarations", function()
		it(
			"compacts multiline types, unions and signatures while preserving generics and factory operations",
			function()
				local docs = Reference.renderSource(source, "fixture", "fixture.luau", { "named", "create" })
				expect(has(docs, "export type State<T> = { values: { T } }\n")):toBe(true)
				expect(has(docs, 'export type Verdict = "hold" | "leash"\n')):toBe(true)
				expect(has(docs, "create = function build<T>(value: T)\n")):toBe(true)
				expect(has(docs, "\tread = function read(): T\n")):toBe(true)
				expect(has(docs, "\treset = function Operations.reset(value: number): boolean\n")):toBe(true)
				expect((string.find(docs, "hiddenImplementation", 1, true))):toBeNil()
				expect(
					assert((string.find(docs, "create = function build", 1, true)))
						< assert((string.find(docs, "function named()", 1, true)))
				):toBe(true)
			end
		)

		it("normalizes line endings and changes when an exported declaration changes", function()
			local before = Reference.renderSource(source, "fixture", "fixture.luau", { "create" })
			expect(Reference.renderSource(string.gsub(source, "\n", "\r\n"), "fixture", "fixture.luau", { "create" })):toBe(
				before
			)
			expect(
				Reference.renderSource(
					string.gsub(source, "values: { T }", "values: { T? }", 1),
					"fixture",
					"fixture.luau",
					{ "create" }
				) == before
			):toBe(false)
		end)

		it("lists imported type aliases compactly and preserves entries and private import exclusion", function()
			local docs = Reference.renderSource(family, "core.social", "src/core/social/init.luau", {
				"allies",
				"limit",
				"count",
				"label",
			})
			expect(
				has(
					docs,
					"Aliases: `core.social.AlliesEntry` = `core.social.allies.Entry`, `core.social.AlliesView` = `core.social.allies.View<T>`, `core.social.Raw` = `kernel.value.Raw`, `core.social.Node` = `@std/syntax.CstStat`"
				)
			):toBe(true)
			expect(has(docs, "export type AlliesEntry")):toBe(false)
			expect(has(docs, "local Allies") or has(docs, "local Kernel")):toBe(false)
			for _, snippet in
				{
					"export type Mixed = Allies.Entry & { read extra: number }\n",
					"export type Own = { read value: number }\n",
					'allies = require("./social/allies")\n',
					"limit = 4\n",
					'label = "family"\n',
					"function count(value: number): number\n",
				}
			do
				expect(has(docs, snippet)):toBe(true)
			end
			local entries = Reference.entries(docs)
			for _, name in
				{ "AlliesEntry", "AlliesView", "Raw", "Node", "Mixed", "Own", "allies", "limit", "count", "label" }
			do
				expect(table.find(entries, "core.social." .. name) ~= nil):toBe(true)
			end
			expect(has(Reference.renderSource(source, "fixture", "fixture.luau", {}), "Aliases:")):toBe(false)
		end)

		it("lists a factory's operations once across generic, single-line and intersection result types", function()
			local typed = Reference.renderSource(
				[[
export type Base = { read keep: () -> number }
export type Rules<T> = Base & {
	read add: (value: T) -> T,
}
local function rules<T>(): Rules<T>
	local function add(value: T): T
		return value
	end
	local function keep(): number
		return 1
	end
	local function hidden(): number
		return 1
	end
	return { add = add, keep = keep, hidden = hidden }
end
return { rules = rules, renamed = rules }
]],
				"fixture",
				"fixture.luau",
				{ "rules", "renamed" }
			)
			expect(has(typed, "\tadd = function add") or has(typed, "\tkeep = function keep")):toBe(false)
			expect(has(typed, "\nfunction rules<T>(): Rules<T>\n\thidden = function hidden(): number\n")):toBe(true)
			expect(has(typed, "\nrenamed = function rules<T>(): Rules<T>\n")):toBe(true)
			expect(Reference.entries(typed)):toEqual({
				"fixture.Base",
				"fixture.Rules",
				"fixture.renamed",
				"fixture.rules",
			})
		end)

		it("reads members assigned after the table, pass-through modules and refuses unreadable exports", function()
			local own =
				Reference.renderSource(shape, "fixture", "src/fixture.luau", { "whole", "text", "LIMIT", "kept" })
			for _, snippet in
				{
					"function Shape.whole(value: unknown): number?",
					"\nfunction text(value: unknown): string?\n",
					"\nLIMIT = 8\n",
					"\nkept = true\n",
				}
			do
				expect(has(own, snippet)):toBe(true)
			end
			for _, file in { "src/core/internal/shape.luau", "src/core/internal/shape/init.luau" } do
				local docs = Reference.renderSource(
					passed,
					"core.social.shape",
					"src/core/social/shape.luau",
					{ "whole", "text", "LIMIT" },
					function(path: string): string?
						return if path == file then shape else nil
					end
				)
				expect(has(docs, "Aliases: `core.social.shape.Raw` = `core.internal.shape.Raw`")):toBe(true)
				expect(has(docs, "function Shape.whole(value: unknown): number?")):toBe(true)
				expect(has(docs, "function text(value: unknown): string?")):toBe(true)
				expect(has(docs, "LIMIT = 8")):toBe(true)
			end
			local ran, failure = pcall(Reference.renderSource, passed, "fixture", "src/fixture.luau", { "whole" }, nil)
			expect(ran):toBe(false)
			expect(
				has(tostring(failure), "src/fixture.luau exports whole in a form the signature generator cannot read")
			):toBe(true)
			local built, why =
				pcall(Reference.renderSource, "return make()\n", "fixture", "fixture.luau", { "hidden" }, nil)
			expect(built):toBe(false)
			expect(has(tostring(why), "fixture.luau exports hidden")):toBe(true)
		end)
	end)
end
