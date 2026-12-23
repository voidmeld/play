--!strict
--!native

export type Sender<P> = {
	read send: (conversation: P, index: number) -> boolean,
	read refused: () -> (),
}

local Choice = {}

function Choice.once<P>(fire: (P, number) -> ()): Sender<P>
	local open: P? = nil
	local sent: { [number]: boolean } = {}
	return table.freeze({
		send = function(conversation: P, index: number): boolean
			if conversation ~= open then
				open = conversation
				table.clear(sent)
			end
			if sent[index] then
				return false
			end
			sent[index] = true
			fire(conversation, index)
			return true
		end,
		refused = function()
			table.clear(sent)
		end,
	})
end

return table.freeze(Choice)
