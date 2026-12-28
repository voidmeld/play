--!strict
--!native

local Value = require("./value")

export type Kind =
	"missing"
	| "unknown"
	| "type"
	| "empty"
	| "bounds"
	| "choice"
	| "pattern"
	| "duplicate"
	| "reference"
	| "rule"
export type Problem = { read kind: Kind, read path: string, read detail: string }
export type Report = { read ok: boolean, read problems: { Problem } }
export type Known = { read [string]: { read [string]: boolean } }
export type Context = { read problems: { Problem }, read known: Known }
export type Schema = {
	read optional: boolean,
	read check: (value: unknown, path: string, context: Context) -> (),
}
export type Text = { read max: number?, read pattern: string?, read allowEmpty: boolean? }
export type Number = { read min: number?, read above: number?, read max: number?, read whole: boolean? }
export type List = {
	read min: number?,
	read max: number?,
	read unique: boolean?,
	read uniqueBy: { string }?,
}
export type Map = { read key: Schema?, read min: number?, read max: number? }
export type Rule = (row: Value.Raw, report: (field: string, detail: string) -> ()) -> ()
export type Record = { read open: boolean?, read rule: Rule? }
export type Catalog = { read row: Schema, read key: string? }

local MAX_LENGTH = 1000000

local function add(context: Context, kind: Kind, path: string, detail: string)
	table.insert(context.problems, table.freeze({ kind = kind, path = path, detail = detail }))
end

local function field(path: string, name: string): string
	return if path == "" then name else path .. "." .. name
end

local function define(check: (unknown, string, Context) -> ()): Schema
	return table.freeze({
		optional = false,
		check = function(value: unknown, path: string, context: Context)
			if value == nil then
				add(context, "missing", path, "a value is required")
			else
				check(value, path, context)
			end
		end,
	})
end

local function wrongType(context: Context, path: string, expected: string, value: unknown)
	local actual = if Value.hasMetatable(value) then "table with a metatable" else type(value)
	add(context, "type", path, ("expected %s, got %s"):format(expected, actual))
end

local function limit(value: number?, name: string)
	assert(value == nil or Value.whole(value, 0, MAX_LENGTH) ~= nil, "invalid schema " .. name)
end

local function size(context: Context, path: string, count: number, min: number?, max: number?)
	if min ~= nil and count < min then
		add(context, if count == 0 then "empty" else "bounds", path, ("needs at least %d entries"):format(min))
	elseif max ~= nil and count > max then
		add(context, "bounds", path, ("allows at most %d entries"):format(max))
	end
end

local function text(options: Text?): Schema
	local rules: Text = if options ~= nil then table.freeze(table.clone(options)) else {}
	limit(rules.max, "text length")
	return define(function(value: unknown, path: string, context: Context)
		if type(value) ~= "string" then
			wrongType(context, path, "string", value)
		elseif value == "" then
			if rules.allowEmpty ~= true then
				add(context, "empty", path, "text must not be empty")
			end
		elseif rules.max ~= nil and #value > rules.max then
			add(context, "bounds", path, ("text is longer than %d bytes"):format(rules.max))
		elseif rules.pattern ~= nil and string.match(value, rules.pattern) == nil then
			add(context, "pattern", path, "text does not match " .. rules.pattern)
		end
	end)
end

local function number(options: Number?): Schema
	local rules: Number = if options ~= nil then table.freeze(table.clone(options)) else {}
	local function bound(value: number?)
		assert(value == nil or Value.finite(value), "invalid schema number bound")
	end
	bound(rules.min)
	bound(rules.above)
	bound(rules.max)
	return define(function(value: unknown, path: string, context: Context)
		if type(value) ~= "number" then
			wrongType(context, path, "number", value)
		elseif not Value.finite(value) then
			add(context, "bounds", path, "number must be finite")
		elseif rules.whole == true and value ~= math.floor(value) then
			add(context, "type", path, "number must be whole")
		elseif rules.min ~= nil and value < rules.min then
			add(context, "bounds", path, ("number must be at least %g"):format(rules.min))
		elseif rules.above ~= nil and value <= rules.above then
			add(context, "bounds", path, ("number must be above %g"):format(rules.above))
		elseif rules.max ~= nil and value > rules.max then
			add(context, "bounds", path, ("number must be at most %g"):format(rules.max))
		end
	end)
end

local function flag(): Schema
	return define(function(value: unknown, path: string, context: Context)
		if type(value) ~= "boolean" then
			wrongType(context, path, "boolean", value)
		end
	end)
end

local function choice(values: { string }): Schema
	assert(#values > 0, "a schema choice needs a value")
	local allowed: { [string]: boolean } = {}
	for _, value in values do
		allowed[value] = true
	end
	local listed = table.concat(values, ", ")
	return define(function(value: unknown, path: string, context: Context)
		if type(value) ~= "string" then
			wrongType(context, path, "string", value)
		elseif allowed[value] ~= true then
			add(context, "choice", path, ("%q is not one of %s"):format(value, listed))
		end
	end)
end

local function reference(catalog: string): Schema
	assert(catalog ~= "", "a schema reference needs a catalog")
	return define(function(value: unknown, path: string, context: Context)
		if type(value) ~= "string" then
			wrongType(context, path, "string", value)
			return
		end
		local ids = context.known[catalog]
		if ids == nil or ids[value] ~= true then
			add(context, "reference", path, ("%q is not in %s"):format(value, catalog))
		end
	end)
end

local function optional(schema: Schema): Schema
	return table.freeze({
		optional = true,
		check = function(value: unknown, path: string, context: Context)
			if value ~= nil then
				schema.check(value, path, context)
			end
		end,
	})
end

local function identityOf(value: unknown, fields: { string }?): string?
	if fields == nil then
		return if type(value) == "table" then nil else type(value) .. ":" .. tostring(value)
	end
	local row = Value.raw(value)
	if row == nil then
		return nil
	end
	local parts: { string } = {}
	for _, name in fields do
		local part = row[name]
		if part == nil or type(part) == "table" then
			return nil
		end
		local shown = tostring(part)
		table.insert(parts, ("%s:%d:%s"):format(type(part), #shown, shown))
	end
	return table.concat(parts, "|")
end

local function list(item: Schema, options: List?): Schema
	local rules: List = if options ~= nil then table.freeze(table.clone(options)) else {}
	limit(rules.min, "list minimum")
	limit(rules.max, "list maximum")
	local uniqueBy: { string }? = nil
	if rules.uniqueBy ~= nil then
		assert(#rules.uniqueBy > 0, "a schema uniqueBy needs a field")
		uniqueBy = table.clone(rules.uniqueBy)
	end
	return define(function(value: unknown, path: string, context: Context)
		local entries = Value.dense(value, MAX_LENGTH)
		if entries == nil then
			wrongType(context, path, "dense list", value)
			return
		end
		size(context, path, #entries, rules.min, rules.max)
		local seen: { [string]: number } = {}
		for index, entry in entries do
			local at = ("%s[%d]"):format(path, index)
			item.check(entry, at, context)
			if rules.unique == true or uniqueBy ~= nil then
				local identity = identityOf(entry, uniqueBy)
				local first = if identity ~= nil then seen[identity] else nil
				if first ~= nil then
					add(context, "duplicate", at, ("repeats entry %d"):format(first))
				elseif identity ~= nil then
					seen[identity] = index
				end
			end
		end
	end)
end

local function map(item: Schema, options: Map?): Schema
	local rules: Map = if options ~= nil then table.freeze(table.clone(options)) else {}
	limit(rules.min, "map minimum")
	limit(rules.max, "map maximum")
	local keySchema = rules.key or text()
	return define(function(value: unknown, path: string, context: Context)
		local entries = if Value.hasMetatable(value) then nil else Value.raw(value)
		if entries == nil then
			wrongType(context, path, "map", value)
			return
		end
		local names: { string } = {}
		for key in entries do
			if type(key) ~= "string" then
				add(context, "type", path, "map keys must be strings, got " .. type(key))
			else
				table.insert(names, key)
			end
		end
		table.sort(names)
		size(context, path, #names, rules.min, rules.max)
		for _, name in names do
			local at = field(path, name)
			keySchema.check(name, at, context)
			item.check(entries[name], at, context)
		end
	end)
end

local function record(fields: { [string]: Schema }, options: Record?): Schema
	local owned = table.freeze(table.clone(fields))
	local open = options ~= nil and options.open == true
	local rule = if options ~= nil then options.rule else nil
	local names: { string } = {}
	for name in owned do
		table.insert(names, name)
	end
	table.sort(names)
	return define(function(value: unknown, path: string, context: Context)
		local row = if Value.hasMetatable(value) then nil else Value.raw(value)
		if row == nil then
			wrongType(context, path, "record", value)
			return
		end
		local before = #context.problems
		for _, name in names do
			owned[name].check(row[name], field(path, name), context)
		end
		if not open then
			local extra: { string } = {}
			for key in row do
				if type(key) ~= "string" or owned[key] == nil then
					table.insert(extra, tostring(key))
				end
			end
			table.sort(extra)
			for _, name in extra do
				add(context, "unknown", field(path, name), "the schema does not declare this field")
			end
		end
		if rule ~= nil and #context.problems == before then
			rule(row, function(name: string, detail: string)
				add(context, "rule", field(path, name), detail)
			end)
		end
	end)
end

local function finish(context: Context): Report
	return table.freeze({ ok = #context.problems == 0, problems = table.freeze(context.problems) })
end

local function validate(schema: Schema, value: unknown, known: Known?): Report
	local context: Context = { problems = {}, known = known or {} }
	schema.check(value, "", context)
	return finish(context)
end

local function validateCatalogs(
	catalogs: { read [string]: Catalog },
	content: { read [string]: unknown },
	external: Known?
): Report
	local known: { [string]: { read [string]: boolean } } = {}
	if external ~= nil then
		for name, ids in external do
			known[name] = ids
		end
	end
	local context: Context = { problems = {}, known = known }
	local names: { string } = {}
	for name, catalog in catalogs do
		table.insert(names, name)
		assert(known[name] == nil, "external ids repeat the catalog " .. name)
		local ids: { [string]: boolean } = {}
		for _, entry in Value.dense(content[name], MAX_LENGTH) or {} do
			local row = Value.raw(entry)
			local id = if row ~= nil then row[catalog.key or "id"] else nil
			if type(id) == "string" then
				ids[id] = true
			end
		end
		known[name] = ids
	end
	table.sort(names)
	local undeclared: { string } = {}
	for name in content do
		if catalogs[name] == nil then
			table.insert(undeclared, name)
		end
	end
	table.sort(undeclared)
	for _, name in undeclared do
		add(context, "unknown", name, "no catalog declares this content")
	end
	for _, name in names do
		local catalog = catalogs[name]
		list(catalog.row, { uniqueBy = { catalog.key or "id" } }).check(content[name], name, context)
	end
	return finish(context)
end

local function describe(report: Report): string
	local lines: { string } = {}
	for _, problem in report.problems do
		local path = if problem.path == "" then "(root)" else problem.path
		table.insert(lines, ("%s: %s: %s"):format(path, problem.kind, problem.detail))
	end
	return table.concat(lines, "\n")
end

export type API = {
	read text: typeof(text),
	read number: typeof(number),
	read flag: typeof(flag),
	read choice: typeof(choice),
	read reference: typeof(reference),
	read optional: typeof(optional),
	read list: typeof(list),
	read map: typeof(map),
	read record: typeof(record),
	read validate: typeof(validate),
	read validateCatalogs: typeof(validateCatalogs),
	read describe: typeof(describe),
}
local api: API = {
	text = text,
	number = number,
	flag = flag,
	choice = choice,
	reference = reference,
	optional = optional,
	list = list,
	map = map,
	record = record,
	validate = validate,
	validateCatalogs = validateCatalogs,
	describe = describe,
}
return table.freeze(api)
