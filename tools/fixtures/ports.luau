--!strict

local function always<T>(value: T): (...unknown) -> T
	return function(...: unknown): T
		return value
	end
end

local function none(...: unknown): nil
	return nil
end

local function serial(prefix: string): () -> string
	local count = 0
	return function(): string
		count += 1
		return prefix .. count
	end
end

return table.freeze({ always = always, none = none, serial = serial })
