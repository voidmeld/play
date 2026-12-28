--!strict

local function set(...: string): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for _, name in { ... } do
		out[name] = true
	end
	return out
end

return table.freeze({ set = set })
