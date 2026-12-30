--!strict
--!native

type Released<S> = { store: S, sessionId: string, acquisitionId: string, revision: number }

local REMEMBERED = 1024

return function<S>()
	local recent: { [string]: Released<S> } = {}
	local earlier: { [string]: Released<S> } = {}
	local remembered = 0

	local function remember(store: S, key: string, sessionId: string, acquisitionId: string, revision: number)
		if recent[key] == nil then
			if remembered >= REMEMBERED then
				earlier, recent, remembered = recent, {}, 0
			end
			remembered += 1
		end
		recent[key] = { store = store, sessionId = sessionId, acquisitionId = acquisitionId, revision = revision }
	end

	local function holds(store: S, key: string, sessionId: string, acquisitionId: string, revision: number): boolean
		local released = recent[key] or earlier[key]
		return released ~= nil
			and released.store == store
			and released.sessionId == sessionId
			and released.acquisitionId == acquisitionId
			and released.revision == revision
	end

	return remember, holds
end
