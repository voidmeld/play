--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Lobby = require("./roster-lobby")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type State = Accounts.State
type Player = { UserId: number }
type Options = { data: unknown, code: string? }
type Sent = { channel: string, player: Player, payload: unknown }
type Teleported = { placeId: number, player: Player, options: Options }
type Ports = Lobby.Ports<Player, State, Options>
type Handlers = {
	projection: ((boolean, Player, unknown) -> unknown)?,
	selection: Lobby.Handler<Player>?,
	departure: Lobby.Handler<Player>?,
	creation: Lobby.Handler<Player>?,
	deletion: Lobby.Handler<Player>?,
	added: ((Player) -> ())?,
	removing: ((Player) -> ())?,
	failed: ((Player, number, Options) -> ())?,
}
type Overrides = {
	receipt: ((Player, Lobby.Receipt?) -> boolean)?,
	admit: ((Lobby.AdmissionRequest<State>) -> Lobby.Admitted)?,
	unload: ((Lobby.Context) -> boolean)?,
	teleport: ((number, Player, Options) -> unknown)?,
	submit: ((number, unknown) -> unknown)?,
	choose: ((Lobby.CreationRequest) -> (Lobby.Choice?, string?))?,
	paused: (() -> boolean)?,
	travelPaused: (() -> boolean)?,
	reservation: Lobby.Reservation?,
	deletionOutcome: unknown?,
	send: ((string, Player, unknown) -> ())?,
	unbound: boolean?,
	sessionRelease: (() -> boolean)?,
	onLoad: (() -> ())?,
	serveDeletion: ((Lobby.Handler<Player>) -> Lobby.Subscription)?,
}

local UNIVERSE = 101
local SOURCE_PLACE = 202
local HARBOR = "door.harbor"
local HARBOR_PLACE = 303
local FIRST = "character.a"
local SECOND = "character.b"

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
local roster = Roster.create(Accounts.policy)

local function policyFor(): Routing.Policy
	local refusals: { Routing.RefusalRow } = {}
	for _, id in routing.REASON_IDS do
		table.insert(refusals, { id = id, recoverable = true, retryable = true, holdsAtDoor = true, line = id })
	end
	local policy = routing.projectPolicy({
		binding = {
			channel = "main",
			universeId = UNIVERSE,
			sourcePlaceId = SOURCE_PLACE,
			places = { { destinationId = HARBOR, placeId = HARBOR_PLACE } },
		},
		budget = { targetSeconds = 30, maxAttemptsPerSession = 3 },
		handoff = { freshnessSeconds = 60 },
		refusals = refusals,
		destinations = {
			{
				id = HARBOR,
				zoneId = "harbor",
				realm = "Red",
				isStarter = true,
				requiresUnlock = false,
				unlockId = "",
				minLevel = 1,
			},
		},
		unroutedChannels = {},
	})
	return assert(policy)
end

local function unbound(): Routing.Policy
	local bound = policyFor()
	return {
		binding = {
			channel = bound.binding.channel,
			universeId = bound.binding.universeId,
			sourcePlaceId = bound.binding.sourcePlaceId,
			places = {},
		},
		budget = bound.budget,
		handoff = bound.handoff,
		refusals = bound.refusals,
		destinations = bound.destinations,
		placeByDestinationId = {},
	}
end

local function owns(account: State, characterId: unknown): boolean
	for _, card in account.roster.characters do
		if card.characterId == characterId then
			return true
		end
	end
	return false
end

local selection: Lobby.Selection<State> = {
	initial = function(): unknown
		return { phase = "unloaded" }
	end,
	load = function(_state: unknown, account: State, userId: number): unknown
		if account.userId ~= userId or account.activeCreation ~= false then
			return { phase = "refused", reason = "account_unsettled" }
		end
		local ids: { string } = {}
		for _, card in account.roster.characters do
			table.insert(ids, card.characterId)
		end
		return { phase = "ready", projection = { revision = account.revision, characters = ids } }
	end,
	select = function(_state: unknown, account: State, userId: number, intent: unknown): unknown
		local fields = Value.raw(intent)
		if fields == nil or fields.accountRevision ~= account.revision then
			return { phase = "refused", reason = "revision_stale" }
		end
		if not owns(account, fields.characterId) then
			return { phase = "refused", reason = "character_unowned" }
		end
		return {
			phase = "selected",
			selection = { userId = userId, accountRevision = account.revision, characterId = fields.characterId },
		}
	end,
	revalidate = function(state: unknown, account: State, _userId: number, projected: unknown): Lobby.Selected?
		local fields = Value.raw(state)
		local chosen = if fields ~= nil then Value.raw(fields.selection) else nil
		local profile = Value.raw(projected)
		if chosen == nil or profile == nil or chosen.characterId ~= profile.characterId then
			return nil
		end
		for _, card in account.roster.characters do
			if card.characterId == profile.characterId then
				return { characterId = card.characterId, realmId = card.realmId, level = 1 }
			end
		end
		return nil
	end,
}

local function lobby(overrides: Overrides?)
	local values: Overrides = overrides or {}
	local world = Accounts.new()
	local now = 1000
	local handlers: Handlers = {}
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
	local function admit(request: Lobby.AdmissionRequest<State>): Lobby.Admitted
		if values.admit ~= nil then
			return values.admit(request)
		end
		if leases[request.characterId] then
			return { ok = false, reason = "lease_held" }
		end
		leases[request.characterId] = true
		table.insert(trace, "lease:" .. request.characterId)
		return {
			ok = true,
			lease = {
				characterId = request.characterId,
				sessionId = request.sessionId,
				acquisitionId = request.acquisitionId,
				revision = 1,
			},
			context = {
				userId = request.userId,
				characterId = request.characterId,
				key = "profile/" .. request.characterId,
				sessionId = request.sessionId,
				acquisitionId = request.acquisitionId,
				leaseRevision = 1,
			},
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
			getPlayers = function(): { Player }
				return {}
			end,
			connectAdded = function(callback: (Player) -> ()): Lobby.Subscription
				handlers.added = callback
				return function() end
			end,
			connectRemoving = function(callback: (Player) -> ()): Lobby.Subscription
				handlers.removing = callback
				return function() end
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
		selection = selection,
		admission = {
			admit = admit,
			leaseHeldSeconds = function(): number?
				return 42
			end,
		},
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
				if values.unload ~= nil and not values.unload(context) then
					return false
				end
				loaded[context.characterId] = nil
				table.insert(trace, "profile_unload:" .. context.characterId)
				return true
			end,
			project = function(profile: unknown, userId: number, characterId: string): unknown
				local fields = Value.raw(profile)
				return if fields ~= nil
						and fields.userId == userId
						and fields.characterId == characterId
					then { characterId = characterId }
					else nil
			end,
			lockedByAnotherSession = function(): boolean
				return false
			end,
		},
		sessions = {
			bind = function(player: Player, context: Lobby.Context): (boolean, string?)
				sessions[player] = context
				table.insert(trace, "session_bind")
				return true, nil
			end,
			release = function(player: Player): boolean
				if values.sessionRelease ~= nil and not values.sessionRelease() then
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
			if values.receipt ~= nil and not values.receipt(player, receipt) then
				return false
			end
			receipts[player] = receipt
			table.insert(trace, if receipt ~= nil then "receipt" else "receipt_clear")
			return true
		end,
		profileVersion = 7,
		wire = {
			decodeProjection = function(payload: unknown): Lobby.ProjectionRequest?
				local raw = Value.raw(payload)
				return if raw ~= nil and type(raw.requestId) == "string" then { requestId = raw.requestId } else nil
			end,
			projected = function(requestId: string, projection: unknown): unknown
				return { kind = "projected", requestId = requestId, projection = projection }
			end,
			projectionRefused = function(requestId: string, reason: string): unknown
				return { kind = "refused", requestId = requestId, reason = reason }
			end,
			decodeSelection = function(payload: unknown): Lobby.SelectionRequest?
				local raw = Value.raw(payload)
				if
					raw == nil
					or type(raw.requestId) ~= "string"
					or type(raw.characterId) ~= "string"
					or type(raw.accountRevision) ~= "number"
				then
					return nil
				end
				return {
					requestId = raw.requestId,
					characterId = raw.characterId,
					accountRevision = raw.accountRevision,
				}
			end,
			selectionAccepted = function(requestId: string, characterId: string): unknown
				return { kind = "accepted", requestId = requestId, characterId = characterId }
			end,
			selectionRefused = function(requestId: string, reason: string, retry: number?): unknown
				return { kind = "refused", requestId = requestId, reason = reason, retry = retry }
			end,
			decodeDeparture = function(payload: unknown): Lobby.DepartureRequest?
				local raw = Value.raw(payload)
				if raw == nil or type(raw.requestId) ~= "string" or type(raw.destinationId) ~= "string" then
					return nil
				end
				return { requestId = raw.requestId, destinationId = raw.destinationId }
			end,
			departureAccepted = function(requestId: string, destinationId: string): unknown
				return { kind = "departed", requestId = requestId, destinationId = destinationId }
			end,
			departureRefused = function(requestId: string, reason: string): unknown
				return { kind = "refused", requestId = requestId, reason = reason }
			end,
		},
		creation = {
			decode = function(payload: unknown): Lobby.CreationRequest?
				local raw = Value.raw(payload)
				if raw == nil or type(raw.requestId) ~= "string" or type(raw.displayName) ~= "string" then
					return nil
				end
				return {
					requestId = raw.requestId,
					displayName = raw.displayName,
					realmId = if type(raw.realmId) == "string" then raw.realmId else "red",
					peopleId = "first",
					classId = "fighter",
					appearancePresetId = "preset.first",
				}
			end,
			choose = function(request: Lobby.CreationRequest): (Lobby.Choice?, string?)
				if values.choose ~= nil then
					return values.choose(request)
				end
				return {
					realmId = request.realmId,
					peopleId = request.peopleId,
					classId = request.classId,
					appearancePresetId = request.appearancePresetId,
				},
					nil
			end,
			submit = function(userId: number, request: unknown): unknown
				if values.submit ~= nil then
					return values.submit(userId, request)
				end
				local fields = assert(Value.raw(request))
				local characterId = "character." .. string.lower(tostring(fields.name))
				world.commit(userId, characterId, tostring(fields.name), tostring(fields.realmId))
				return { ok = true, selection = { characterId = characterId } }
			end,
			accepted = function(requestId: string, characterId: string, projection: unknown): unknown
				return { kind = "created", requestId = requestId, characterId = characterId, projection = projection }
			end,
			refused = function(requestId: string, reason: string): unknown
				return { kind = "refused", requestId = requestId, reason = reason }
			end,
			paused = values.paused,
			created = function(_player: Player, choice: Lobby.Choice)
				table.insert(created, choice.realmId)
			end,
		},
		deletion = {
			decode = function(payload: unknown): Lobby.DeletionRequest?
				local raw = Value.raw(payload)
				if raw == nil or type(raw.requestId) ~= "string" or type(raw.kind) ~= "string" then
					return nil
				end
				return {
					requestId = raw.requestId,
					kind = raw.kind,
					characterId = if type(raw.characterId) == "string" then raw.characterId else nil,
				}
			end,
			recent = function(): { unknown }?
				return { { characterId = "character.gone" } }
			end,
			delete = function(): unknown
				return values.deletionOutcome or { ok = true }
			end,
			restore = function(): unknown
				return values.deletionOutcome or { ok = true }
			end,
			published = function(requestId: string, projection: unknown, rows: { unknown }): unknown
				return { kind = "published", requestId = requestId, projection = projection, rows = #rows }
			end,
			refused = function(requestId: string, reason: string): unknown
				return { kind = "refused", requestId = requestId, reason = reason }
			end,
		},
		destinations = {
			choose = function(
				_selected: Lobby.Selected,
				_card: Lobby.Card?,
				_profile: unknown,
				requested: string
			): string?
				return if requested == HARBOR then requested else nil
			end,
			resolve = function(selected: Lobby.Selected, _card: Lobby.Card?, destinationId: string): unknown
				return {
					destination = { id = destinationId, zoneId = "harbor", realm = "Red" },
					characterId = selected.characterId,
					realmId = selected.realmId,
				}
			end,
		},
		routing = routing,
		policy = if values.unbound then unbound() else policyFor(),
		handoff = function(subject: unknown): Lobby.Carrier?
			local fields = assert(Value.raw(subject))
			local userId, characterId, routeId = fields.userId, fields.characterId, fields.routeId
			local fence, placeId, expiresAt = fields.fence, fields.destinationPlaceId, fields.expiresAtUnix
			if
				type(userId) ~= "number"
				or type(characterId) ~= "string"
				or type(routeId) ~= "string"
				or type(fence) ~= "number"
				or type(placeId) ~= "number"
				or type(expiresAt) ~= "number"
			then
				return nil
			end
			return table.freeze({
				userId = userId,
				characterId = characterId,
				routeId = routeId,
				fence = fence,
				destinationPlaceId = placeId,
				expiresAtUnix = expiresAt,
			})
		end,
		reservation = values.reservation,
		travelPaused = values.travelPaused,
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
				if values.teleport ~= nil then
					return values.teleport(placeId, player, options)
				end
				table.insert(teleports, { placeId = placeId, player = player, options = options })
				return true
			end,
			connectFailed = function(callback: (Player, number, Options) -> ()): Lobby.Subscription
				handlers.failed = callback
				return function() end
			end,
		},
		serve = {
			projection = function(handler: (boolean, Player, unknown) -> unknown): () -> ()
				handlers.projection = handler
				return function()
					handlers.projection = nil
				end
			end,
			selection = function(handler: Lobby.Handler<Player>): Lobby.Subscription
				handlers.selection = handler
				return function() end
			end,
			departure = function(handler: Lobby.Handler<Player>): Lobby.Subscription
				handlers.departure = handler
				return function() end
			end,
			creation = function(handler: Lobby.Handler<Player>): Lobby.Subscription
				handlers.creation = handler
				return function() end
			end,
			deletion = values.serveDeletion or function(handler: Lobby.Handler<Player>): Lobby.Subscription
				handlers.deletion = handler
				return function() end
			end,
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
		registerClose = function(): () -> boolean
			return function(): boolean
				return true
			end
		end,
		dispose = function(): boolean
			disposed += 1
			return true
		end,
		report = function(status: string): unknown
			table.insert(reports, status)
			return nil
		end,
	}
	local scene = {
		world = world,
		ports = ports,
		handlers = handlers,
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
	return scene
end

type Scene = typeof(lobby())

local function last(scene: Scene, channel: string): Value.Raw
	for index = #scene.sent, 1, -1 do
		local row = scene.sent[index]
		if row.channel == channel then
			return assert(Value.raw(row.payload))
		end
	end
	error("nothing sent on " .. channel)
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

local function select(scene: Scene, player: Player, characterId: string, allowed: boolean?): Value.Raw
	assert(scene.handlers.selection)(allowed ~= false, player, {
		requestId = "select",
		characterId = characterId,
		accountRevision = revision(scene, player.UserId),
	})
	return last(scene, "selection")
end

local function depart(scene: Scene, player: Player, destinationId: string?): Value.Raw
	assert(scene.handlers.departure)(true, player, { requestId = "depart", destinationId = destinationId or HARBOR })
	return last(scene, "departure")
end

local function admitted(characters: { string }?): (Scene, Player)
	local scene = lobby()
	for index, characterId in characters or { FIRST } do
		scene.world.commit(101, characterId, "Example " .. tostring(index))
	end
	local player = join(scene, 101)
	project(scene, player)
	local accepted = select(scene, player, FIRST)
	assert(accepted.kind == "accepted", "expected selection acceptance")
	return scene, player
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roster lobby", function()
		it("names the first unmet selection precondition so a client can explain a refused pick", function()
			local entry = { userId = 1 }
			expect(Lobby.refusal({ present = true, allowed = true })):toBe("selection_no_identity")
			expect(Lobby.refusal({ userId = 1, allowed = true })):toBe("selection_not_present")
			expect(Lobby.refusal({ userId = 1, present = true })):toBe("selection_rate_limited")
			expect(Lobby.refusal({ userId = 1, present = true, allowed = true })):toBe("selection_no_entry")
			expect(Lobby.refusal({ userId = 2, present = true, allowed = true, entry = entry })):toBe(
				"selection_identity_mismatch"
			)
			local function with(status: Lobby.EntryStatus): string?
				return Lobby.refusal({ userId = 1, present = true, allowed = true, entry = status })
			end
			expect(with({ userId = 1, cancelled = true })):toBe("selection_cancelled")
			expect(with({ userId = 1, departureState = "teleporting" })):toBe("selection_departure_pending")
			expect(with({ userId = 1, departureState = "releasing" })):toBe("selection_departure_pending")
			expect(with({ userId = 1, admitted = true })):toBe("selection_already_admitted")
			expect(with({ userId = 1, token = "pending" })):toBe("selection_request_pending")
			expect(with({ userId = 1, creating = true })):toBe("selection_creation_open")
			expect(with({ userId = 1 })):toBeNil()
		end)

		it("starts, opens a visit for each arriving player and releases every holding when stopped", function()
			local scene, player = admitted()
			expect(scene.outcome.phase):toBe("started")
			expect(scene.reports[1]):toBe("started")
			expect(scene.visits[1]):toBe("started:101")
			expect(scene.direct[player] ~= nil):toBe(true)
			expect(assert(scene.outcome.stop)()):toBe("released")
			expect(scene.reports[#scene.reports]):toBe("released")
			expect(scene.disposed()):toBe(1)
			expect(scene.leases[FIRST]):toBeNil()
			expect(scene.receipts[player]):toBeNil()
			expect(assert(scene.outcome.stop)()):toBe("released")
			expect(scene.disposed()):toBe(1)
		end)

		it("refuses to start without a bound destination place and leaves nothing wired", function()
			local scene = lobby({ unbound = true })
			expect(scene.outcome.phase):toBe("startup_refused")
			expect(scene.outcome.reason):toBe("routing")
			expect(scene.outcome.stop):toBeNil()
			expect(scene.handlers.selection):toBeNil()
			expect(#scene.reports):toBe(0)
		end)

		it("disposes and rethrows when a serve port fails while wiring", function()
			local refusing: Overrides = {
				serveDeletion = function(_handler: Lobby.Handler<Player>): Lobby.Subscription
					error("serve unavailable", 0)
				end,
			}
			local ok, failure = pcall(lobby, refusing)
			expect(ok):toBe(false)
			expect(failure):toBe("serve unavailable")
		end)

		it("projects the roster and admits a pick in lease, profile, session, receipt order", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			expect(scene.marks[player]):toBe("awaiting_selection")
			local projected = project(scene, player)
			expect(projected.kind):toBe("projected")
			local accepted = select(scene, player, FIRST)
			expect(accepted.kind):toBe("accepted")
			expect(accepted.characterId):toBe(FIRST)
			expect(scene.trace):toEqual({ "lease:" .. FIRST, "profile_load:" .. FIRST, "session_bind", "receipt" })
			expect(scene.receipts[player]):toEqual({ userId = 101, characterId = FIRST, profileVersion = 7 })
			expect(scene.marks[player]):toBe("admitted")
		end)

		it("refuses a pick before projection, past the rate limit and while a pick is admitted", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			expect(select(scene, player, FIRST).reason):toBe("selection_no_entry")
			project(scene, player)
			expect(select(scene, player, FIRST, false).reason):toBe("selection_rate_limited")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(scene.refusals[1]):toBe("selection_refused:selection_no_entry")
		end)

		it("maps stale, unowned and held picks to their wire reasons with a retry hint for a held lease", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			scene.world.commit(202, SECOND, "Example Two")
			local player = join(scene, 101)
			project(scene, player)
			assert(scene.handlers.selection)(true, player, {
				requestId = "select",
				characterId = FIRST,
				accountRevision = revision(scene, 101) + 1,
			})
			expect(last(scene, "selection").reason):toBe("stale_revision")
			expect(select(scene, player, SECOND).reason):toBe("character_unowned")
			scene.leases[FIRST] = true
			local held = select(scene, player, FIRST)
			expect(held.reason):toBe("selection_lease_held")
			expect(held.retry):toBe(42)
		end)

		it("releases a partial admission and returns the visit to the roster when the receipt fails", function()
			local fail = true
			local scene = lobby({
				receipt = function(_player: Player, receipt: Lobby.Receipt?): boolean
					return receipt == nil or not fail
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			local refused = select(scene, player, FIRST)
			expect(refused.reason):toBe("unavailable")
			expect(scene.leases[FIRST]):toBeNil()
			expect(scene.sessions[player]):toBeNil()
			expect(scene.marks[player]):toBe("awaiting_selection")
			fail = false
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("releases receipt, session, profile and lease in order when an admitted player leaves", function()
			local scene, player = admitted()
			table.clear(scene.trace)
			scene.present[player] = nil
			assert(scene.handlers.removing)(player)
			expect(scene.trace):toEqual({
				"receipt_clear",
				"session_release",
				"profile_unload:" .. FIRST,
				"release_lease:" .. FIRST,
			})
			expect(scene.marks[player]):toBe("released")
			expect(scene.visits[#scene.visits]):toBe("ended:101")
		end)

		it("keeps the lease when the profile save fails so another server cannot take a stale profile", function()
			local saving = false
			local scene = lobby({
				unload = function(): boolean
					return saving
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			scene.present[player] = nil
			assert(scene.handlers.removing)(player)
			expect(scene.marks[player]):toBe("cleanup_refused")
			expect(scene.leases[FIRST]):toBe(true)
		end)

		it("re-welcomes an admitted pick by releasing it before another selection", function()
			local scene, player = admitted({ FIRST, SECOND })
			project(scene, player)
			local accepted = select(scene, player, SECOND)
			expect(accepted.kind):toBe("accepted")
			expect(scene.leases[FIRST]):toBeNil()
			expect(scene.leases[SECOND]):toBe(true)
		end)

		it("routes a departure, releases every holding before the teleport and carries the route", function()
			local scene, player = admitted()
			table.clear(scene.trace)
			local departed = depart(scene, player)
			expect(departed.kind):toBe("departed")
			expect(departed.destinationId):toBe(HARBOR)
			expect(scene.trace):toEqual({
				"receipt_clear",
				"session_release",
				"profile_unload:" .. FIRST,
				"release_lease:" .. FIRST,
			})
			local teleported = scene.teleports[1]
			expect(teleported.placeId):toBe(HARBOR_PLACE)
			local carrier = assert(Value.raw(teleported.options.data))
			expect(carrier.characterId):toBe(FIRST)
			expect(carrier.routeId):toBe("101:1000:1")
			expect(scene.marks[player]):toBe("departing")
		end)

		it("refuses a departure that is unwelcome, paused or routed to an unknown door", function()
			local paused = false
			local scene = lobby({
				travelPaused = function(): boolean
					return paused
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			expect(depart(scene, player).reason):toBe("departure_refused")
			select(scene, player, FIRST)
			paused = true
			expect(depart(scene, player).reason):toBe("travel_paused")
			paused = false
			expect(depart(scene, player, "door.vault").reason):toBe("handoff_refused")
			expect(scene.leases[FIRST]):toBe(true)
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("returns a character to the roster when the teleport throws or later fails", function()
			local throws = true
			local scene = lobby({
				teleport = function(): unknown
					if throws then
						error("teleport refused", 0)
					end
					return true
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			expect(depart(scene, player).reason):toBe("released_recoverable")
			expect(scene.marks[player]):toBe("awaiting_selection")
			throws = false
			select(scene, player, FIRST)
			expect(depart(scene, player).kind):toBe("departed")
			assert(scene.handlers.failed)(player, HARBOR_PLACE, { data = { routeId = "other" }, code = nil })
			expect(scene.marks[player]):toBe("departing")
		end)

		it("recovers from a reported teleport failure only for the carrier it issued", function()
			local scene, player = admitted()
			depart(scene, player)
			local issued = scene.teleports[1].options
			local failed = assert(scene.handlers.failed)
			failed(player, HARBOR_PLACE + 1, issued)
			expect(scene.marks[player]):toBe("departing")
			failed(player, HARBOR_PLACE, issued)
			expect(last(scene, "departure").reason):toBe("released_recoverable")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("reserves a server for a reserved destination and cancels the reservation on recovery", function()
			local cancelled: { string } = {}
			local reserved: { Value.Raw } = {}
			local throws = true
			local scene = lobby({
				reservation = {
					applies = function(destinationId: string): boolean
						return destinationId == HARBOR
					end,
					party = function(userId: number): Lobby.Party?
						return { partyId = "party." .. tostring(userId), members = { userId } }
					end,
					reserve = function(request: unknown): unknown
						table.insert(reserved, assert(Value.raw(request)))
						return { ok = true, accessCode = "code.1" }
					end,
					cancel = function(carrier: Lobby.Carrier): unknown
						table.insert(cancelled, carrier.routeId)
						return { ok = true }
					end,
					matchmakingType = "standard",
				},
				teleport = function(): unknown
					if throws then
						error("teleport refused", 0)
					end
					return true
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			expect(depart(scene, player).reason):toBe("released_recoverable")
			expect(reserved[1].partyId):toBe("party.101")
			expect(reserved[1].matchmakingType):toBe("standard")
			expect(cancelled):toEqual({ "101:1000:1" })
		end)

		it("holds the character at the door when a reservation is full or already present", function()
			local reason = "capacity_unavailable"
			local scene = lobby({
				reservation = {
					applies = function(): boolean
						return true
					end,
					party = function(userId: number): Lobby.Party?
						return { partyId = "solo", members = { userId } }
					end,
					reserve = function(): unknown
						return { ok = false, reason = reason }
					end,
					cancel = function(): unknown
						return { ok = true }
					end,
				},
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			expect(depart(scene, player).reason):toBe("capacity_unavailable")
			reason = "already_present"
			expect(depart(scene, player).reason):toBe("handoff_pending")
			reason = "other"
			expect(depart(scene, player).reason):toBe("handoff_refused")
			expect(scene.leases[FIRST]):toBe(true)
		end)

		it("creates a character, reports the choice and publishes the new roster", function()
			local scene = lobby()
			local player = join(scene, 101)
			project(scene, player)
			assert(scene.handlers.creation)(true, player, { requestId = "create", displayName = "Example" })
			local created = last(scene, "creation")
			expect(created.kind):toBe("created")
			expect(created.characterId):toBe("character.example")
			expect(scene.created):toEqual({ "red" })
			expect(select(scene, player, "character.example").kind):toBe("accepted")
		end)

		it("maps unchosen, full, refused and paused creations to wire reasons", function()
			local paused = false
			local failure: string? = nil
			local scene = lobby({
				paused = function(): boolean
					return paused
				end,
				choose = function(request: Lobby.CreationRequest): (Lobby.Choice?, string?)
					if request.displayName == "Unoffered" then
						return nil, "class_unoffered"
					end
					return {
						realmId = request.realmId,
						peopleId = request.peopleId,
						classId = request.classId,
						appearancePresetId = request.appearancePresetId,
					},
						nil
				end,
				submit = function(): unknown
					return { ok = false, error = failure }
				end,
			})
			for index = 1, roster.REALM_LIMIT do
				scene.world.commit(101, "character.full" .. string.char(96 + index), "Full " .. string.char(64 + index))
			end
			local player = join(scene, 101)
			project(scene, player)
			local function create(name: string, realmId: string?): unknown
				assert(scene.handlers.creation)(
					true,
					player,
					{ requestId = "create", displayName = name, realmId = realmId }
				)
				return last(scene, "creation").reason
			end
			expect(create("Unoffered")):toBe("class_unoffered")
			expect(create("Crowded")):toBe("roster_full")
			failure = "name_taken"
			expect(create("Taken", "green")):toBe("name_taken")
			failure = "roster_conflict"
			expect(create("Conflict", "green")):toBe("roster_full")
			failure = "unlisted"
			expect(create("Other", "green")):toBe("create_refused")
			paused = true
			expect(create("Paused", "green")):toBe("unavailable")
			expect(scene.refusals[#scene.refusals]):toBe("create_refused:unavailable")
		end)

		it("resumes an interrupted creation before projecting and refuses while creation is paused", function()
			local resumed: { Value.Raw } = {}
			local paused = true
			local scene = lobby({
				paused = function(): boolean
					return paused
				end,
				submit = function(_userId: number, request: unknown): unknown
					table.insert(resumed, assert(Value.raw(request)))
					return { ok = false, error = "name_taken" }
				end,
			})
			scene.world.begin(101, FIRST, "Example One")
			local player = join(scene, 101)
			expect(project(scene, player).reason):toBe("selection_unreadable")
			expect(#resumed):toBe(0)
			paused = false
			local projected = project(scene, player)
			expect(projected.reason):toBe("selection_unreadable")
			expect(resumed[1].name):toBe("Example One")
			expect(resumed[1].realmId):toBe("red")
			expect(scene.refusals[#scene.refusals]):toBe("projection_refused:selection_unreadable")
		end)

		it("publishes the recently deleted list and refuses unowned or failed deletions", function()
			local scene = lobby({ deletionOutcome = { ok = false, error = "tombstone_expired" } })
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			local function delete(kind: string, characterId: string?): Value.Raw
				assert(scene.handlers.deletion)(true, player, {
					requestId = "delete",
					kind = kind,
					characterId = characterId,
				})
				return last(scene, "deletion")
			end
			expect(delete("list").reason):toBe("unavailable")
			project(scene, player)
			local listed = delete("list")
			expect(listed.kind):toBe("published")
			expect(listed.rows):toBe(1)
			expect(delete("delete", SECOND).reason):toBe("character_unowned")
			expect(delete("restore", SECOND).reason):toBe("tombstone_expired")
			expect(delete("purge", FIRST).reason):toBe("invalid_request")
		end)

		it("releases an admitted character before deleting and republishes the roster", function()
			local scene, player = admitted()
			assert(scene.handlers.deletion)(
				true,
				player,
				{ requestId = "delete", kind = "delete", characterId = FIRST }
			)
			expect(last(scene, "deletion").kind):toBe("published")
			expect(scene.leases[FIRST]):toBeNil()
			expect(scene.marks[player]):toBe("awaiting_selection")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("lets the next pick succeed after a pick refused for a held lease", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			scene.world.commit(101, SECOND, "Example Two")
			local player = join(scene, 101)
			project(scene, player)
			scene.leases[FIRST] = true
			expect(select(scene, player, FIRST).reason):toBe("selection_lease_held")
			expect(select(scene, player, SECOND).kind):toBe("accepted")
		end)

		it("accepts a retry sent from inside the refusal of a failed receipt", function()
			local failures = 1
			local retried = false
			local scene: Scene
			scene = lobby({
				receipt = function(_player: Player, receipt: Lobby.Receipt?): boolean
					if receipt ~= nil and failures > 0 then
						failures -= 1
						return false
					end
					return true
				end,
				send = function(channel: string, player: Player, payload: unknown)
					local fields = Value.raw(payload)
					if channel == "selection" and fields ~= nil and fields.kind == "refused" and not retried then
						retried = true
						expect(scene.marks[player]):toBe("awaiting_selection")
						expect(scene.leases[FIRST]):toBeNil()
						select(scene, player, FIRST)
					end
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			expect(retried):toBe(true)
			expect(scene.marks[player]):toBe("admitted")
			expect(assert(scene.receipts[player]).characterId):toBe(FIRST)
		end)

		it("keeps an admitted pick when a later pick is past the rate limit", function()
			local scene, player = admitted({ FIRST, SECOND })
			expect(select(scene, player, SECOND, false).reason):toBe("selection_rate_limited")
			expect(scene.leases[FIRST]):toBe(true)
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("accepts a repeated pick of the held character without releasing it", function()
			local scene, player = admitted()
			table.clear(scene.trace)
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(scene.trace):toEqual({})
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("reacquires a repeated pick after a refused departure or a changed roster", function()
			local scene, player = admitted()
			expect(depart(scene, player, "door.vault").reason):toBe("handoff_refused")
			table.clear(scene.trace)
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(table.find(scene.trace, "lease:" .. FIRST) ~= nil):toBe(true)
			scene.world.commit(101, SECOND, "Example Two")
			table.clear(scene.trace)
			project(scene, player)
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(table.find(scene.trace, "lease:" .. FIRST) ~= nil):toBe(true)
		end)

		it("reopens a cancelled pick once its failed release settles", function()
			local releasable, publishing = false, false
			local scene = lobby({
				receipt = function(_player: Player, receipt: Lobby.Receipt?): boolean
					return receipt == nil or publishing
				end,
				sessionRelease = function(): boolean
					return releasable
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			expect(select(scene, player, FIRST).reason):toBe("unavailable")
			releasable, publishing = true, true
			expect(project(scene, player).kind):toBe("projected")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("refuses a second pick while a cancelled pick is still releasing", function()
			local nested: string? = nil
			local scene: Scene
			local player: Player
			local releases = 0
			scene = lobby({
				receipt = function(_player: Player, receipt: Lobby.Receipt?): boolean
					return receipt == nil
				end,
				sessionRelease = function(): boolean
					releases += 1
					if releases <= 2 then
						local seen = releases
						if nested == nil or seen == 2 then
							assert(scene.handlers.selection)(true, player, {
								requestId = "nested",
								characterId = FIRST,
								accountRevision = revision(scene, 101),
							})
							local reason = last(scene, "selection").reason
							nested = if type(reason) == "string" then reason else nil
						end
					end
					return false
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			expect(nested):toBe("selection_request_pending")
			expect(releases):toBe(1)
			select(scene, player, FIRST)
			expect(nested):toBe("selection_request_pending")
			expect(releases):toBe(2)
			expect(scene.leases[FIRST]):toBe(true)
		end)

		it("names why a departure was unwelcome to the refusal hook", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			depart(scene, player)
			project(scene, player)
			depart(scene, player)
			select(scene, player, FIRST)
			assert(scene.handlers.departure)(false, player, { requestId = "depart", destinationId = HARBOR })
			expect(scene.refusals):toEqual({
				"departure_refused:departure_refused:departure_unwelcome:no_entry",
				"departure_refused:departure_refused:departure_unwelcome:not_admitted",
				"departure_refused:departure_refused:departure_unwelcome:rate_limited",
			})
		end)

		it("keeps a failed receipt cancelled while its session cannot release, until stop releases it", function()
			local releasable = false
			local scene = lobby({
				receipt = function(_player: Player, receipt: Lobby.Receipt?): boolean
					return receipt == nil
				end,
				sessionRelease = function(): boolean
					return releasable
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			expect(select(scene, player, FIRST).reason):toBe("unavailable")
			expect(scene.marks[player]):toBe("cleanup_refused")
			expect(scene.leases[FIRST]):toBe(true)
			expect(select(scene, player, FIRST).reason):toBe("profile_still_leaving")
			expect(scene.marks[player]):toBe("cleanup_refused")
			expect(scene.leases[FIRST]):toBe(true)
			releasable = true
			expect(assert(scene.outcome.stop)()):toBe("released")
			expect(scene.leases[FIRST]):toBeNil()
		end)

		it("never revives a visit removed or stopped while its receipt was being published", function()
			for _, stopping in { false, true } do
				local scene: Scene
				scene = lobby({
					receipt = function(player: Player, receipt: Lobby.Receipt?): boolean
						if receipt == nil then
							return true
						end
						if stopping then
							assert(scene.outcome.stop)()
						else
							scene.present[player] = nil
							assert(scene.handlers.removing)(player)
						end
						return false
					end,
				})
				scene.world.commit(101, FIRST, "Example One")
				local player = join(scene, 101)
				project(scene, player)
				assert(scene.handlers.selection)(true, player, {
					requestId = "select",
					characterId = FIRST,
					accountRevision = revision(scene, 101),
				})
				expect(scene.marks[player]):toBe("released")
				expect(scene.leases[FIRST]):toBeNil()
				for _, row in scene.sent do
					expect(assert(Value.raw(row.payload)).kind == "accepted"):toBe(false)
				end
			end
		end)

		it("keeps the lease when a departure cannot save and admits again once saving recovers", function()
			local saving = true
			local scene = lobby({
				unload = function(): boolean
					return saving
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			saving = false
			expect(depart(scene, player).reason):toBe("handoff_refused")
			expect(#scene.teleports):toBe(0)
			expect(scene.leases[FIRST]):toBe(true)
			expect(project(scene, player).kind):toBe("projected")
			expect(select(scene, player, FIRST).reason):toBe("profile_still_leaving")
			saving = true
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(depart(scene, player).kind):toBe("departed")
			expect(scene.leases[FIRST]):toBeNil()
		end)

		it("abandons a departure whose player vanished mid-flight and lets the next attempt depart", function()
			local vanishing: { Player } = {}
			local scene: Scene
			scene = lobby({
				onLoad = function()
					local leaving = table.remove(vanishing)
					if leaving ~= nil then
						scene.present[leaving] = nil
					end
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			select(scene, player, FIRST)
			local sent = #scene.sent
			table.insert(vanishing, player)
			assert(scene.handlers.departure)(true, player, { requestId = "depart", destinationId = HARBOR })
			expect(#scene.sent):toBe(sent)
			expect(scene.marks[player]):toBe("admitted")
			expect(scene.leases[FIRST]):toBe(true)
			scene.present[player] = true
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("holds a pick while a departure is in flight and frees it once the carrier expires", function()
			local scene, player = admitted()
			depart(scene, player)
			expect(select(scene, player, FIRST).reason):toBe("selection_departure_pending")
			scene.advance(60)
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("reprojects the roster without releasing an admitted pick", function()
			local scene, player = admitted()
			expect(project(scene, player).kind):toBe("projected")
			expect(scene.leases[FIRST]):toBe(true)
			expect(scene.marks[player]):toBe("admitted")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("refuses another account's character and another player's delete intent", function()
			local scene, owner = admitted()
			scene.world.commit(202, SECOND, "Example Two")
			local intruder = join(scene, 202)
			project(scene, intruder)
			expect(select(scene, intruder, FIRST).reason):toBe("character_unowned")
			assert(scene.handlers.deletion)(
				true,
				intruder,
				{ requestId = "delete", kind = "delete", characterId = FIRST }
			)
			expect(last(scene, "deletion").reason):toBe("character_unowned")
			expect(scene.leases[FIRST]):toBe(true)
			expect(scene.marks[owner]):toBe("admitted")
		end)

		it("swallows a failed send without counting it as delivered", function()
			local scene = lobby({
				send = function(channel: string)
					if channel == "selection" then
						error("client gone", 0)
					end
				end,
			})
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			project(scene, player)
			assert(scene.handlers.selection)(true, player, {
				requestId = "select",
				characterId = FIRST,
				accountRevision = revision(scene, 101),
			})
			expect(scene.leases[FIRST]):toBeNil()
			expect(scene.receipts[player]):toBeNil()
			expect(scene.marks[player]):toBe("awaiting_selection")
		end)

		it("drives selection and departure through direct channels for automated launches", function()
			local scene = lobby()
			scene.world.commit(101, FIRST, "Example One")
			local player = join(scene, 101)
			local channels = assert(scene.direct[player])
			expect(channels.present()):toBe(true)
			expect(Value.raw(channels.projection({ requestId = "project" })) ~= nil):toBe(true)
			local picked = channels.selection({
				requestId = "select",
				characterId = FIRST,
				accountRevision = revision(scene, 101),
			})
			expect(picked):toBe(true)
			expect(channels.departure({ requestId = "depart", destinationId = HARBOR })):toBe(true)
			scene.present[player] = nil
			expect(channels.present()):toBe(false)
		end)
	end)
end
