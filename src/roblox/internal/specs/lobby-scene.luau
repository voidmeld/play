--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local Fixture = require("../../../../tools/fixtures/lobby")
local Lobby = require("../../roster-lobby")
local Result = require("../../../kernel/result")
local Roster = require("../../../core/identity/roster")
local Routing = require("../../../core/identity/routing")
local Spec = require("../../../../tools/fixtures/spec")
local Value = require("../../../kernel/value")
local Wire = require("./lobby-wire")

type State = Accounts.State
export type Player = { UserId: number }
type Options = { data: unknown, code: string? }
type Sent = { channel: string, player: Player, payload: unknown }
type Teleported = { placeId: number, player: Player, options: Options }
type Ports = Lobby.Ports<Player, State, Options>
type Handlers = {
	projection: ((boolean, Player, unknown) -> unknown)?,
	added: ((Player) -> ())?,
	removing: ((Player) -> ())?,
	failed: ((Player, number, Options) -> ())?,
}
export type Settings = {
	receipt: ((Player, Lobby.Receipt?) -> boolean)?,
	publishes: boolean?,
	saves: boolean?,
	releases: boolean?,
	teleportFails: boolean?,
	submitError: string?,
	paused: boolean?,
	travelPaused: boolean?,
	reservation: Lobby.Reservation?,
	deletionOutcome: unknown?,
	send: ((string, Player, unknown) -> ())?,
	unbound: boolean?,
	onLoad: (() -> ())?,
	onRelease: (() -> ())?,
	serveDeletion: ((Lobby.Handler<Player>) -> Lobby.Subscription)?,
}

local FIRST = "character.a"

local roster = Roster.create(Accounts.policy)

local function unbound(): Routing.Policy
	local bound = Fixture.policy(Wire.HARBOR, "harbor")
	local channel, universeId, sourcePlaceId =
		bound.binding.channel, bound.binding.universeId, bound.binding.sourcePlaceId
	return {
		binding = { channel = channel, universeId = universeId, sourcePlaceId = sourcePlaceId, places = {} },
		budget = bound.budget,
		handoff = bound.handoff,
		refusals = bound.refusals,
		destinations = bound.destinations,
		placeByDestinationId = {},
	}
end

local function unsubscribe() end

local function lobby(settings: Settings?)
	local values: Settings = settings or {}
	local world = Accounts.new()
	local now = 1000
	local handlers: Handlers = {}
	local requests: { [string]: Lobby.Handler<Player> } = {}
	local submitted: { Value.Raw } = {}
	local sent: { Sent } = {}
	local reports: { string } = {}
	local marks: { [Player]: string } = {}
	local present: { [Player]: boolean } = {}
	local receipts: { [Player]: Lobby.Receipt? } = {}
	local sessions: { [Player]: Lobby.Context } = {}
	local loaded: { [string]: boolean } = {}
	local leases: { [string]: boolean } = {}
	local trace: { string } = {}
	local teleports: { Teleported } = {}
	local refusals: { string } = {}
	local created: { string } = {}
	local visits: { string } = {}
	local direct: { [Player]: Lobby.Channels } = {}
	local disposed = 0
	local function send(channel: string): (Player, unknown) -> ()
		return function(player: Player, payload: unknown)
			if values.send ~= nil then
				values.send(channel, player, payload)
			end
			table.insert(sent, { channel = channel, player = player, payload = payload })
		end
	end
	local function served(channel: string): (Lobby.Handler<Player>) -> Lobby.Subscription
		return function(handler: Lobby.Handler<Player>): Lobby.Subscription
			requests[channel] = handler
			return unsubscribe
		end
	end
	local function admit(request: Lobby.AdmissionRequest<State>): Lobby.Admitted
		if leases[request.characterId] then
			return { ok = false, reason = "lease_held" }
		end
		local userId, characterId = request.userId, request.characterId
		local sessionId, acquisitionId = request.sessionId, request.acquisitionId
		leases[characterId] = true
		table.insert(trace, "lease:" .. characterId)
		return {
			ok = true,
			lease = { characterId = characterId, sessionId = sessionId, acquisitionId = acquisitionId, revision = 1 },
			context = Spec.context(userId, characterId, acquisitionId, 1, sessionId),
		}
	end
	local ports: Ports = {
		players = {
			userId = function(player: Player): number?
				return player.UserId
			end,
			present = function(player: Player): boolean
				return present[player] == true
			end,
			getPlayers = Spec.always({}),
			connectAdded = function(callback: (Player) -> ()): Lobby.Subscription
				handlers.added = callback
				return unsubscribe
			end,
			connectRemoving = function(callback: (Player) -> ()): Lobby.Subscription
				handlers.removing = callback
				return unsubscribe
			end,
			mark = function(player: Player, status: string)
				marks[player] = status
			end,
		},
		accounts = {
			load = function(userId: number): Lobby.Loaded<State>
				if values.onLoad ~= nil then
					values.onLoad()
				end
				local read = world.repository.loadAccount(userId)
				return if read.ok then { ok = true, value = read.value } else { ok = false, reason = read.reason }
			end,
			validate = roster.validate,
			releaseLease = function(_userId: number, characterId: string): Lobby.Released
				leases[characterId] = nil
				table.insert(trace, "release_lease:" .. characterId)
				return { ok = true }
			end,
			accountLimit = roster.ACCOUNT_LIMIT,
			realmLimit = roster.REALM_LIMIT,
		},
		selection = Wire.selection,
		admission = { admit = admit, leaseHeldSeconds = Spec.always(42) },
		profiles = {
			load = function(context: Lobby.Context): unknown
				loaded[context.characterId] = true
				table.insert(trace, "profile_load:" .. context.characterId)
				return true
			end,
			current = function(context: Lobby.Context): unknown
				return if loaded[context.characterId]
					then { userId = context.userId, characterId = context.characterId }
					else nil
			end,
			unload = function(context: Lobby.Context): boolean
				if values.saves == false then
					return false
				end
				loaded[context.characterId] = nil
				table.insert(trace, "profile_unload:" .. context.characterId)
				return true
			end,
			project = function(profile: unknown, userId: number, characterId: string): unknown
				local fields = assert(Value.raw(profile))
				local held = fields.userId == userId and fields.characterId == characterId
				return if held then { characterId = characterId } else nil
			end,
			lockedByAnotherSession = Spec.always(false),
		},
		sessions = {
			bind = function(player: Player, context: Lobby.Context): (boolean, string?)
				sessions[player] = context
				table.insert(trace, "session_bind")
				return true, nil
			end,
			release = function(player: Player): boolean
				if values.onRelease ~= nil then
					values.onRelease()
				end
				if values.releases == false then
					return false
				end
				sessions[player] = nil
				table.insert(trace, "session_release")
				return true
			end,
			current = function(player: Player): Lobby.Context?
				return sessions[player]
			end,
		},
		receipt = function(player: Player, receipt: Lobby.Receipt?): boolean
			if receipt ~= nil and values.publishes == false then
				return false
			end
			if values.receipt ~= nil and not values.receipt(player, receipt) then
				return false
			end
			receipts[player] = receipt
			table.insert(trace, if receipt ~= nil then "receipt" else "receipt_clear")
			return true
		end,
		profileVersion = 7,
		wire = Wire.wire,
		creation = {
			decode = Wire.decodeCreation,
			choose = Wire.chooseCreation,
			submit = function(userId: number, request: unknown): unknown
				local fields = assert(Value.raw(request))
				table.insert(submitted, fields)
				if values.submitError ~= nil then
					return { ok = false, error = values.submitError }
				end
				local characterId = "character." .. string.lower(tostring(fields.name))
				world.commit(userId, characterId, tostring(fields.name), tostring(fields.realmId))
				return { ok = true, selection = { characterId = characterId } }
			end,
			accepted = function(requestId: string, characterId: string, projection: unknown): unknown
				return { kind = "created", requestId = requestId, characterId = characterId, projection = projection }
			end,
			refused = Wire.refused,
			paused = if values.paused == nil
				then nil
				else function(): boolean
					return values.paused == true
				end,
			created = function(_player: Player, choice: Lobby.Choice)
				table.insert(created, choice.realmId)
			end,
		},
		deletion = {
			decode = Wire.decodeDeletion,
			recent = function(): { unknown }?
				return { { characterId = "character.gone" } }
			end,
			delete = Spec.always(values.deletionOutcome or { ok = true }),
			restore = Spec.always(values.deletionOutcome or { ok = true }),
			published = function(requestId: string, projection: unknown, rows: { unknown }): unknown
				return { kind = "published", requestId = requestId, projection = projection, rows = #rows }
			end,
			refused = Wire.refused,
		},
		destinations = Wire.destinations,
		routing = Fixture.routing,
		policy = if values.unbound then unbound() else Fixture.policy(Wire.HARBOR, "harbor"),
		handoff = Wire.handoff,
		reservation = values.reservation,
		travelPaused = if values.travelPaused == nil
			then nil
			else function(): boolean
				return values.travelPaused == true
			end,
		teleport = {
			createOptions = function(): (Options, (() -> ())?)
				return { data = nil, code = nil }, nil
			end,
			carry = function(options: Options, carrier: Lobby.Carrier, code: string?)
				options.data = carrier
				options.code = code
			end,
			carried = function(options: Options): unknown
				return options.data
			end,
			teleport = function(placeId: number, player: Player, options: Options): unknown
				if values.teleportFails then
					error("teleport refused", 0)
				end
				table.insert(teleports, { placeId = placeId, player = player, options = options })
				return true
			end,
			connectFailed = function(callback: (Player, number, Options) -> ()): Lobby.Subscription
				handlers.failed = callback
				return unsubscribe
			end,
		},
		serve = {
			projection = function(handler: (boolean, Player, unknown) -> unknown): () -> ()
				handlers.projection = handler
				return function()
					handlers.projection = nil
				end
			end,
			selection = served("selection"),
			departure = served("departure"),
			creation = served("creation"),
			deletion = values.serveDeletion or served("deletion"),
		},
		send = {
			selection = send("selection"),
			departure = send("departure"),
			creation = send("creation"),
			deletion = send("deletion"),
		},
		hooks = {
			visitStarted = function(player: Player)
				table.insert(visits, "started:" .. tostring(player.UserId))
			end,
			visitEnded = function(player: Player)
				table.insert(visits, "ended:" .. tostring(player.UserId))
			end,
			direct = function(player: Player, channels: Lobby.Channels)
				direct[player] = channels
			end,
			refusal = function(_userId: number, stage: string, detail: string?)
				local unwelcome = detail ~= nil and string.find(detail, "^departure_unwelcome") ~= nil
				table.insert(refusals, if unwelcome then stage .. ":" .. tostring(detail) else stage)
			end,
		},
		sessionId = "lobby.session",
		operationId = function(userId: number, serial: number): string
			return "op." .. tostring(userId) .. "." .. tostring(serial)
		end,
		clock = function(): number
			return now
		end,
		registerClose = Spec.always(Spec.always(true)),
		dispose = function(): boolean
			disposed += 1
			return true
		end,
		report = function(status: string): unknown
			table.insert(reports, status)
			return nil
		end,
	}
	return {
		settings = values,
		world = world,
		handlers = handlers,
		requests = requests,
		submitted = submitted,
		sent = sent,
		reports = reports,
		marks = marks,
		present = present,
		receipts = receipts,
		sessions = sessions,
		leases = leases,
		trace = trace,
		teleports = teleports,
		refusals = refusals,
		created = created,
		visits = visits,
		direct = direct,
		disposed = function(): number
			return disposed
		end,
		advance = function(seconds: number)
			now += seconds
		end,
		outcome = Lobby.start(ports),
	}
end

export type Scene = typeof(lobby())

local function last(scene: Scene, channel: string): Value.Raw
	for index = #scene.sent, 1, -1 do
		local row = scene.sent[index]
		if row.channel == channel then
			return assert(Value.raw(row.payload))
		end
	end
	error("nothing sent on " .. channel)
end

local function ask(scene: Scene, channel: string, player: Player, request: unknown, allowed: boolean?): Value.Raw
	scene.requests[channel](allowed ~= false, player, request)
	return last(scene, channel)
end

local function join(scene: Scene, userId: number): Player
	local player: Player = { UserId = userId }
	scene.present[player] = true
	assert(scene.handlers.added)(player)
	return player
end

local function project(scene: Scene, player: Player): Value.Raw
	return assert(Value.raw(assert(scene.handlers.projection)(true, player, { requestId = "project" })))
end

local function revision(scene: Scene, userId: number): number
	return Result.unwrap(scene.world.repository.loadAccount(userId)).revision
end

local function intent(scene: Scene, player: Player, characterId: string)
	return { requestId = "select", characterId = characterId, accountRevision = revision(scene, player.UserId) }
end

local function select(scene: Scene, player: Player, characterId: string, allowed: boolean?): Value.Raw
	return ask(scene, "selection", player, intent(scene, player, characterId), allowed)
end

local function depart(scene: Scene, player: Player, destinationId: string?, allowed: boolean?): Value.Raw
	local request = { requestId = "depart", destinationId = destinationId or Wire.HARBOR }
	return ask(scene, "departure", player, request, allowed)
end

local function delete(scene: Scene, player: Player, kind: string, characterId: string?): Value.Raw
	return ask(scene, "deletion", player, { requestId = "delete", kind = kind, characterId = characterId })
end

local function create(scene: Scene, player: Player, displayName: string, realmId: string?): Value.Raw
	return ask(scene, "creation", player, { requestId = "create", displayName = displayName, realmId = realmId })
end

local function leave(scene: Scene, player: Player)
	scene.present[player] = nil
	assert(scene.handlers.removing)(player)
end

local function arrived(settings: Settings?): (Scene, Player)
	local scene = lobby(settings)
	scene.world.commit(101, FIRST, "Example One")
	return scene, join(scene, 101)
end

local function projected(settings: Settings?): (Scene, Player)
	local scene, player = arrived(settings)
	project(scene, player)
	return scene, player
end

local function admitted(settings: Settings?): (Scene, Player)
	local scene, player = projected(settings)
	assert(select(scene, player, FIRST).kind == "accepted", "expected selection acceptance")
	return scene, player
end

local function reservation(
	reserve: (unknown) -> unknown,
	cancel: (Lobby.Carrier) -> unknown,
	matchmakingType: string?
): Lobby.Reservation
	return {
		applies = function(destinationId: string): boolean
			return destinationId == Wire.HARBOR
		end,
		party = function(userId: number): Lobby.Party?
			return { partyId = "party." .. tostring(userId), members = { userId } }
		end,
		reserve = reserve,
		cancel = cancel,
		matchmakingType = matchmakingType,
	}
end

return table.freeze({
	start = lobby,
	last = last,
	join = join,
	project = project,
	intent = intent,
	select = select,
	depart = depart,
	delete = delete,
	create = create,
	leave = leave,
	arrived = arrived,
	projected = projected,
	admitted = admitted,
	reservation = reservation,
	roster = roster,
})
