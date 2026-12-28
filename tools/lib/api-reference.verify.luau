--!strict

local Bdd = require("@verify/src/bdd")
local Reference = require("./api-reference")
local Verify = require("@verify/src/core")

local source = [[
export type State<T> = {
    values: { T },
}
local function hiddenImplementation(value: number): number
    return value + 1
end
local function build<T>(value: T)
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
		it("preserves generics, multiline types, exported aliases and factory operations", function()
			local docs = Reference.renderSource(source, "fixture", "fixture.luau", { "named", "create" })
			expect(string.find(docs, "export type State<T> = {\n    values: { T },\n}", 1, true) ~= nil):toBe(true)
			expect(string.find(docs, "function build<T>(value: T)", 1, true) ~= nil):toBe(true)
			expect(string.find(docs, "read = function read(): T", 1, true) ~= nil):toBe(true)
			expect(string.find(docs, "reset = function Operations.reset(value: number): boolean", 1, true) ~= nil):toBe(
				true
			)
			expect((string.find(docs, "hiddenImplementation", 1, true))):toBeNil()
			local createAt = assert((string.find(docs, "create = function build", 1, true)))
			local namedAt = assert((string.find(docs, "function named()", 1, true)))
			expect(createAt < namedAt):toBe(true)
		end)
		it("normalizes line endings and changes when an exported declaration changes", function()
			local before = Reference.renderSource(source, "fixture", "fixture.luau", { "create" })
			local windows =
				Reference.renderSource(string.gsub(source, "\n", "\r\n"), "fixture", "fixture.luau", { "create" })
			expect(windows):toBe(before)
			local changed = Reference.renderSource(
				string.gsub(source, "values: { T }", "values: { T? }", 1),
				"fixture",
				"fixture.luau",
				{ "create" }
			)
			expect(changed == before):toBe(false)
		end)
		it("lists a type that another module declares on one line and keeps a block for every other type", function()
			local docs = Reference.renderSource(family, "core.social", "src/core/social/init.luau", {})
			expect(has(docs, "- `core.social.AlliesEntry` = `core.social.allies.Entry`\n")):toBe(true)
			expect(has(docs, "- `core.social.AlliesView` = `core.social.allies.View<T>`\n")):toBe(true)
			expect(has(docs, "- `core.social.Raw` = `kernel.value.Raw`\n")):toBe(true)
			expect(has(docs, "- `core.social.Node` = `@std/syntax.CstStat`\n")):toBe(true)
			expect(table.find(Reference.entries(docs), "core.social.AlliesEntry") ~= nil):toBe(true)
			expect(has(docs, "export type AlliesEntry")):toBe(false)
			expect(
				has(
					docs,
					"```luau\nexport type Mixed = Allies.Entry & { read extra: number }\nexport type Own = { read value: number }\n```"
				)
			):toBe(true)
			local listAt = assert((string.find(docs, "- `core.social.AlliesEntry`", 1, true)))
			local blockAt = assert((string.find(docs, "export type Mixed", 1, true)))
			expect(listAt < blockAt):toBe(true)
			local plain = Reference.renderSource(source, "fixture", "fixture.luau", {})
			expect(has(plain, "declared in another module")):toBe(false)
		end)
		it("lists a factory's operations once: under it, or in its declared result type", function()
			local typed = Reference.renderSource(
				[[
export type Rules = {
	read add: (value: number) -> number,
}
local function rules(): Rules
	local function add(value: number): number
		return value
	end
	local function hidden(): number
		return 1
	end
	return { add = add, hidden = hidden }
end
return { rules = rules, renamed = rules }
]],
				"fixture",
				"fixture.luau",
				{ "rules", "renamed" }
			)
			expect(has(typed, "\tadd = function add")):toBe(false)
			expect(has(typed, "\nfunction rules(): Rules\n\thidden = function hidden(): number\n")):toBe(true)
			expect(has(typed, "\nrenamed = function rules(): Rules\n")):toBe(true)
			expect(Reference.entries(typed)):toEqual({ "fixture.Rules", "fixture.renamed", "fixture.rules" })
		end)
		it("leaves private imports out", function()
			local docs = Reference.renderSource(family, "core.social", "src/core/social/init.luau", {})
			expect(has(docs, "local Allies")):toBe(false)
			expect(has(docs, "local Kernel")):toBe(false)
			expect(has(docs, "require(")):toBe(false)
		end)
		it("prints the declaration of an exported value that is not a function", function()
			local docs = Reference.renderSource(
				family,
				"core.social",
				"src/core/social/init.luau",
				{ "allies", "limit", "count", "label" }
			)
			expect(has(docs, '\nallies = require("./social/allies")\n')):toBe(true)
			expect(has(docs, "\nlimit = 4\n")):toBe(true)
			expect(has(docs, '\nlabel = "family"\n')):toBe(true)
			expect(has(docs, "\nfunction count(value: number): number\n")):toBe(true)
			local entries = Reference.entries(docs)
			for _, name in { "allies", "limit", "count", "label" } do
				expect(table.find(entries, "core.social." .. name) ~= nil):toBe(true)
			end
			expect(has(docs, "see its declaration")):toBe(false)
		end)
		it("reads members assigned after the table and a module that returns another module", function()
			local own =
				Reference.renderSource(shape, "fixture", "src/fixture.luau", { "whole", "text", "LIMIT", "kept" })
			expect(has(own, "function Shape.whole(value: unknown): number?")):toBe(true)
			expect(has(own, "\nfunction text(value: unknown): string?\n")):toBe(true)
			expect(has(own, "\nLIMIT = 8\n")):toBe(true)
			expect(has(own, "\nkept = true\n")):toBe(true)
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
				expect(has(docs, "- `core.social.shape.Raw` = `core.internal.shape.Raw`\n")):toBe(true)
				expect(has(docs, "function Shape.whole(value: unknown): number?")):toBe(true)
				expect(has(docs, "function text(value: unknown): string?")):toBe(true)
				expect(has(docs, "LIMIT = 8")):toBe(true)
			end
		end)
		it("refuses an export whose declaration it cannot read", function()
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
