--!strict

export type Release = () -> ()
export type Link = { read reason: string, read open: () -> Release? }

local Links = {}

function Links.release(held: Release?): boolean
	return held ~= nil and (pcall(held))
end

function Links.link<T>(reason: string, connect: (T) -> Release?, handler: T): Link
	return {
		reason = reason,
		open = function(): Release?
			return connect(handler)
		end,
	}
end

function Links.open(links: { Link }): { Release } | string
	local held: { Release } = {}
	for index, link in links do
		local opened, release = pcall(link.open)
		if not opened or type(release) ~= "function" then
			for prior = index - 1, 1, -1 do
				Links.release(held[prior])
			end
			return link.reason
		end
		held[index] = release
	end
	return held
end

function Links.marker(emit: (string, string?) -> ()): (string, string?) -> ()
	local marked: { [string]: boolean } = {}
	return function(phase: string, detail: string?)
		if not marked[phase] and pcall(emit, phase, detail) then
			marked[phase] = true
		end
	end
end

return table.freeze(Links)
