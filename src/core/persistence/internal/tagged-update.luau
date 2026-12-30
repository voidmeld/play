--!strict
--!native

export type RawKeyInfo = {
	read GetUserIds: (RawKeyInfo) -> { number },
	read GetMetadata: (RawKeyInfo) -> { [string]: unknown },
}
export type RawTransform = (unknown, RawKeyInfo?) -> (unknown, ...unknown)

local function tagsOf(info: RawKeyInfo): ({ number }?, { [string]: unknown }?)
	local listed, userIds = pcall(function(): { number }
		return info:GetUserIds()
	end)
	local described, metadata = pcall(function(): { [string]: unknown }
		return info:GetMetadata()
	end)
	return if listed then userIds else nil, if described then metadata else nil
end

local function transform(
	key: string,
	edit: (unknown) -> unknown,
	userIdsOf: ((key: string, value: unknown) -> { number }?)?
): RawTransform
	return function(current: unknown, info: RawKeyInfo?): (unknown, ...unknown)
		local nextValue = edit(current)
		if nextValue == nil then
			return nil
		end
		local userIds: { number }?, metadata: { [string]: unknown }? = nil, nil
		if info ~= nil then
			userIds, metadata = tagsOf(info)
		end
		userIds = (if userIdsOf ~= nil then userIdsOf(key, nextValue) else nil) or userIds
		if userIds == nil and metadata == nil then
			return nextValue
		end
		return nextValue, userIds, metadata
	end
end

return table.freeze({ transform = transform })
