--!strict
--!native

return function(value: unknown, first: string, second: string): (unknown, unknown)
	if type(value) ~= "table" then
		return nil, nil
	end
	local left: unknown, right: unknown = nil, nil
	for key, entry in value do
		if key == first then
			left = entry
		elseif key == second then
			right = entry
		else
			return nil, nil
		end
	end
	return left, right
end
