--!strict

local Book = require("../../core/market/book")
local Records = require("../social-records")

type Settled<State> = Records.Settled<State, Book.Receipt>
type Dependencies<K> = {
	read store: Records.Store,
	read keyFor: (string, K) -> string,
	read clock: () -> number,
}
type Core<K, State> = {
	read empty: (string, K) -> State?,
	read project: (unknown) -> State?,
	read apply: (State, unknown, number) -> Records.LedgerOutcome<State, Book.Receipt>,
	read invalid: string,
}

return function<K, State>(
	deps: Dependencies<K>,
	core: Core<K, State>
): ({
	read read: (string, K) -> Settled<State>,
	read apply: (string, K, unknown) -> Settled<State>,
}?, string?)
	if type(deps) ~= "table" or type(deps.keyFor) ~= "function" then
		return nil, "dependencies_invalid"
	end
	type Subject = { realmId: string, id: K }
	local ledger, reason = Records.ledger({
		store = deps.store,
		keyFor = function(subject: Subject): string
			return deps.keyFor(subject.realmId, subject.id)
		end,
		clock = deps.clock,
		core = {
			empty = function(subject: Subject): State?
				return core.empty(subject.realmId, subject.id)
			end,
			project = core.project,
			apply = core.apply,
			invalid = core.invalid,
		},
	})
	if ledger == nil then
		return nil, reason
	end
	return table.freeze({
		read = function(realmId: string, id: K): Settled<State>
			return ledger.read({ realmId = realmId, id = id })
		end,
		apply = function(realmId: string, id: K, command: unknown): Settled<State>
			return ledger.apply({ realmId = realmId, id = id }, command)
		end,
	}),
		nil
end
