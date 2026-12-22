--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Lobby = require("@play/src/roblox/roster-lobby")
local Result = require("@play/src/kernel/result")
local Roster = require("@play/src/core/identity/roster")
local Routing = require("@play/src/core/identity/routing")
local Value = require("@play/src/kernel/value")

local FIXTURE_PLACE_303 = 303
local FIXTURE_UNIVERSE_101 = 101

type State = Accounts.State
type Player = { UserId: number }
type Options = { data: unknown }

local routing = Routing.create({
	realms = { red = "Red", green = "Green", blue = "Blue" },
	structuralId = function(value: unknown): string?
		return if type(value) == "string" and string.match(value, "^[a-z][a-z0-9_]*$") ~= nil then value else nil
	end,
	namespacedId = function(value: unknown): string?
		return if type(value) == "string" and string.match(value, "^[a-z]+%.[a-z]+$") ~= nil then value else nil
	end,
	idLimit = 64,
	refusalLineLimit = 64,
	unroutedStatusLimit = 8,
	unroutedReasonLimit = 32,
	unknownRequestId = "missing",
	invalidBinding = {
		id = "binding_invalid",
		recoverable = false,
		retryable = false,
		holdsAtDoor = true,
		line = "Choose another door",
	},
})
local refusals: { Routing.RefusalRow } = {}
for _, id in routing.REASON_IDS do
	table.insert(refusals, { id = id, recoverable = true, retryable = true, holdsAtDoor = true, line = id })
end
local policy = assert(routing.projectPolicy({
	binding = {
		channel = "main",
		universeId = FIXTURE_UNIVERSE_101,
		sourcePlaceId = 202,
		places = { { destinationId = "door.hall", placeId = FIXTURE_PLACE_303 } },
	},
	budget = { targetSeconds = 30, maxAttemptsPerSession = 3 },
	handoff = { freshnessSeconds = 60 },
	refusals = refusals,
	destinations = {
		{
			id = "door.hall",
			zoneId = "hall",
			realm = "Red",
			isStarter = true,
			requiresUnlock = false,
			unlockId = "",
			minLevel = 1,
		},
	},
	unroutedChannels = {},
}))

local world = Accounts.new()
world.commit(101, "character.a", "Example One")
local roster = Roster.create(Accounts.policy)
local present: { [Player]: boolean } = {}
local marks: { [Player]: string } = {}
local added: ((Player) -> ())? = nil
local project: ((boolean, Player, unknown) -> unknown)? = nil
local disposed = 0
local function none(...: unknown): nil
	return nil
end
local function yes(...: unknown): boolean
	return true
end
local function quiet(...: unknown) end
local function subscribe(...: unknown): () -> ()
	return function() end
end
local function reply(kind: string): (string, ...unknown) -> unknown
	return function(requestId: string, ...: unknown): unknown
		return { kind = kind, requestId = requestId, detail = (...) }
	end
end
local function portsFor(routes: Routing.Policy): Lobby.Ports<Player, State, Options>
	return {
		players = {
			userId = function(player: Player): number?
				return player.UserId
			end,
			present = function(player: Player): boolean
				return present[player] == true
			end,
			getPlayers = function(): { Player }
				return {}
			end,
			connectAdded = function(callback: (Player) -> ()): Lobby.Subscription
				added = callback
				return function() end
			end,
			connectRemoving = subscribe,
			mark = function(player: Player, status: string)
				marks[player] = status
			end,
		},
		accounts = {
			load = function(userId: number): Lobby.Loaded<State>
				local read = world.repository.loadAccount(userId)
				return if read.ok then { ok = true, value = read.value } else { ok = false, reason = read.reason }
			end,
			validate = roster.validate,
			releaseLease = function(...: unknown): Lobby.Released
				return { ok = true }
			end,
			accountLimit = roster.ACCOUNT_LIMIT,
			realmLimit = roster.REALM_LIMIT,
		},
		selection = {
			initial = function(): unknown
				return { phase = "unloaded" }
			end,
			load = function(_state: unknown, account: State, _userId: number): unknown
				local ids: { string } = {}
				for _, card in account.roster.characters do
					table.insert(ids, card.characterId)
				end
				return { phase = "ready", projection = { revision = account.revision, characters = ids } }
			end,
			select = none,
			revalidate = none,
		},
		admission = {
			admit = function(...: unknown): Lobby.Admitted
				return { ok = false, reason = "lease_unavailable" }
			end,
			leaseHeldSeconds = none,
		},
		profiles = { load = none, current = none, unload = yes, project = none, lockedByAnotherSession = yes },
		sessions = {
			bind = function(...: unknown): (boolean, string?)
				return false, "session_unavailable"
			end,
			release = yes,
			current = none,
		},
		receipt = yes,
		profileVersion = 1,
		wire = {
			decodeProjection = function(payload: unknown): Lobby.ProjectionRequest?
				local raw = Value.raw(payload)
				return if raw ~= nil and type(raw.requestId) == "string" then { requestId = raw.requestId } else nil
			end,
			projected = reply("projected"),
			projectionRefused = reply("refused"),
			decodeSelection = none,
			selectionAccepted = reply("accepted"),
			selectionRefused = reply("refused"),
			decodeDeparture = none,
			departureAccepted = reply("departed"),
			departureRefused = reply("refused"),
		},
		deletion = {
			decode = none,
			recent = none,
			delete = none,
			restore = none,
			published = reply("published"),
			refused = reply("refused"),
		},
		destinations = { choose = none, resolve = none },
		routing = routing,
		policy = routes,
		handoff = none,
		teleport = {
			createOptions = function(): (Options, (() -> ())?)
				return { data = nil }, nil
			end,
			carry = quiet,
			carried = none,
			teleport = none,
			connectFailed = subscribe,
		},
		serve = {
			projection = function(handler: (boolean, Player, unknown) -> unknown): () -> ()
				project = handler
				return function()
					project = nil
				end
			end,
			selection = subscribe,
			departure = subscribe,
			deletion = subscribe,
		},
		send = { selection = quiet, departure = quiet, deletion = quiet },
		sessionId = "lobby-session-1",
		operationId = function(userId: number, serial: number): string
			return "op." .. userId .. "." .. serial
		end,
		clock = function(): number
			return 1000
		end,
		registerClose = function(...: unknown): () -> boolean
			return yes
		end,
		dispose = function(): boolean
			disposed += 1
			return true
		end,
		report = none,
	}
end
local player: Player = { UserId = 101 }
present[player] = true

local lobby = Lobby.start(portsFor(policy))
assert(lobby.phase == "started" and lobby.stop ~= nil)
assert(added)(player)
local answer = assert(Value.raw(assert(project)(true, player, { requestId = "request-1" })))
assert(answer.kind == "projected" and marks[player] == "awaiting_selection")
local projection = assert(Value.raw(answer.detail))
assert(projection.revision == Result.unwrap(world.repository.loadAccount(101)).revision)
assert(lobby.stop() == "released")

local characters = assert(Value.raw(projection.characters))
assert(answer.requestId == "request-1" and characters[1] == "character.a" and #characters == 1)
assert(project == nil and disposed == 1 and marks[player] == "released")
assert(Lobby.refusal({ userId = 101, present = true, allowed = false }) == "selection_rate_limited")
assert(Lobby.refusal({ present = true, allowed = true }) == "selection_no_identity")
assert(Lobby.SELECTION_REASONS.revision_stale == "stale_revision" and Lobby.CREATION_REASONS.name_taken == "name_taken")
