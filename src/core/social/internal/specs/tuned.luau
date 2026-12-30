--!strict

return function<T>(settings: T & {}, patch: { [string]: unknown }): T
	local tuned = table.clone(settings)
	for key, value in patch do
		rawset(tuned, key, value)
	end
	return tuned
end
