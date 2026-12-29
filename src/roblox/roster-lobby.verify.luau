--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Fixture = require("../../tools/fixtures/lobby")
local Lobby = require("./roster-lobby")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local Spec = require("../../tools/fixtures/spec")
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
	added: ((Player) -> ())?,
	removing: ((Player) -> ())?,
	failed: ((Player, number, Options) -> ())?,
}
type Settings = {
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

local HARBOR = "door.harbor"
local HARBOR_PLACE = 303
local FIRST = "character.a"
local SECOND = "character.b"
local RELEASED = { "receipt_clear", "session_release", "profile_unload:" .. FIRST, "release_lease:" .. FIRST }

local roster = Roster.create(Accounts.policy)

local function unbound(): Routing.Policy
	local bound = Fixture.policy(HARBOR, "harbor")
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

local function refused(requestId: string, reason: string): unknown
	return { kind = "refused", requestId = requestId, reason = reason }
end

local function unsubscribe() end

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
				if values.saves == false then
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
		wire = {
			decodeProjection = function(payload: unknown): Lobby.ProjectionRequest?
				local raw = Value.raw(payload)
				return if raw ~= nil and type(raw.requestId) == "string" then { requestId = raw.requestId } else nil
			end,
			projected = function(requestId: string, projection: unknown): unknown
				return { kind = "projected", requestId = requestId, projection = projection }
			end,
			projectionRefused = refused,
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
			departureRefused = refused,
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
			refused = refused,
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
			refused = refused,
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
		routing = Fixture.routing,
		policy = if values.unbound then unbound() else Fixture.policy(HARBOR, "harbor"),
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

local function intent(scene: Scene, player: Player, characterId: string)
	return { requestId = "select", characterId = characterId, accountRevision = revision(scene, player.UserId) }
end

local function select(scene: Scene, player: Player, characterId: string, allowed: boolean?): Value.Raw
	scene.requests.selection(allowed ~= false, player, intent(scene, player, characterId))
	return last(scene, "selection")
end

local function depart(scene: Scene, player: Player, destinationId: string?, allowed: boolean?): Value.Raw
	local request = { requestId = "depart", destinationId = destinationId or HARBOR }
	scene.requests.departure(allowed ~= false, player, request)
	return last(scene, "departure")
end

local function delete(scene: Scene, player: Player, kind: string, characterId: string?): Value.Raw
	scene.requests.deletion(true, player, { requestId = "delete", kind = kind, characterId = characterId })
	return last(scene, "deletion")
end

local function create(scene: Scene, player: Player, displayName: string, realmId: string?): Value.Raw
	local request = { requestId = "create", displayName = displayName, realmId = realmId }
	scene.requests.creation(true, player, request)
	return last(scene, "creation")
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
			return destinationId == HARBOR
		end,
		party = function(userId: number): Lobby.Party?
			return { partyId = "party." .. tostring(userId), members = { userId } }
		end,
		reserve = reserve,
		cancel = cancel,
		matchmakingType = matchmakingType,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roster lobby", function()
		it("names the first unmet selection precondition so a client can explain a refused pick", function()
			local entry = { userId = 1 }
			local rows: { { snapshot: Lobby.Snapshot, reason: string } } = {
				{ snapshot = { present = true, allowed = true }, reason = "selection_no_identity" },
				{ snapshot = { userId = 1, allowed = true }, reason = "selection_not_present" },
				{ snapshot = { userId = 1, present = true }, reason = "selection_rate_limited" },
				{ snapshot = { userId = 1, present = true, allowed = true }, reason = "selection_no_entry" },
				{
					snapshot = { userId = 2, present = true, allowed = true, entry = entry },
					reason = "selection_identity_mismatch",
				},
			}
			for _, row in rows do
				expect(Lobby.refusal(row.snapshot)):toBe(row.reason)
			end
			local function with(status: Lobby.EntryStatus): string?
				return Lobby.refusal({ userId = 1, present = true, allowed = true, entry = status })
			end
			expect(with({ userId = 1, cancelled = true })):toBe("selection_cancelled")
			expect(with({ userId = 1, departureState = "teleporting" })):toBe("selection_departure_pending")
			expect(with({ userId = 1, departureState = "releasing" })):toBe("selection_departure_pending")
			expect(with({ userId = 1, admitted = true })):toBe("selection_already_admitted")
			expect(with({ userId = 1, token = "pending" })):toBe("selection_request_pending")
			Spec.is(with({ userId = 1, creating = true }), "selection_creation_open", with(entry), nil)
		end)

		it("starts, opens a visit for each arriving player and releases every holding when stopped", function()
			local scene, player = admitted()
			Spec.is(scene.outcome.phase, "started", scene.reports[1], "started", scene.visits[1], "started:101")
			Spec.is(scene.direct[player] ~= nil, true, assert(scene.outcome.stop)(), "released")
			Spec.is(scene.reports[#scene.reports], "released", scene.disposed(), 1)
			Spec.is(scene.leases[FIRST], nil, scene.receipts[player], nil)
			Spec.is(assert(scene.outcome.stop)(), "released", scene.disposed(), 1)
		end)

		it("refuses to start without a bound destination place and leaves nothing wired", function()
			local scene = lobby({ unbound = true })
			expect(scene.outcome):toEqual({ phase = "startup_refused", reason = "routing" })
			Spec.is(scene.requests.selection, nil, #scene.reports, 0)
		end)

		it("disposes and rethrows when a serve port fails while wiring", function()
			local refusing: Settings = {
				serveDeletion = function(_handler: Lobby.Handler<Player>): Lobby.Subscription
					error("serve unavailable", 0)
				end,
			}
			local ok, failure = pcall(lobby, refusing)
			Spec.is(ok, false, failure, "serve unavailable")
		end)

		it("projects the roster and admits a pick in lease, profile, session, receipt order", function()
			local scene, player = arrived()
			Spec.is(scene.marks[player], "awaiting_selection", project(scene, player).kind, "projected")
			local accepted = select(scene, player, FIRST)
			Spec.is(accepted.kind, "accepted", accepted.characterId, FIRST)
			expect(scene.trace):toEqual({ "lease:" .. FIRST, "profile_load:" .. FIRST, "session_bind", "receipt" })
			expect(scene.receipts[player]):toEqual({ userId = 101, characterId = FIRST, profileVersion = 7 })
			expect(scene.marks[player]):toBe("admitted")
		end)

		it("refuses a pick before projection, past the rate limit and while a pick is admitted", function()
			local scene, player = arrived()
			expect(select(scene, player, FIRST).reason):toBe("selection_no_entry")
			project(scene, player)
			expect(select(scene, player, FIRST, false).reason):toBe("selection_rate_limited")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
			expect(scene.refusals[1]):toBe("selection_refused:selection_no_entry")
		end)

		it("maps stale, unowned and held picks to their wire reasons with a retry hint for a held lease", function()
			local scene, player = projected()
			scene.world.commit(202, SECOND, "Example Two")
			local stale = intent(scene, player, FIRST)
			stale.accountRevision += 1
			scene.requests.selection(true, player, stale)
			expect(last(scene, "selection").reason):toBe("stale_revision")
			expect(select(scene, player, SECOND).reason):toBe("character_unowned")
			scene.leases[FIRST] = true
			local held = select(scene, player, FIRST)
			Spec.is(held.reason, "selection_lease_held", held.retry, 42)
		end)

		it("releases a partial admission and returns the visit to the roster when the receipt fails", function()
			local scene, player = projected({ publishes = false })
			expect(select(scene, player, FIRST).reason):toBe("unavailable")
			Spec.is(scene.leases[FIRST], nil, scene.sessions[player], nil)
			expect(scene.marks[player]):toBe("awaiting_selection")
			scene.settings.publishes = true
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("releases receipt, session, profile and lease in order when an admitted player leaves", function()
			local scene, player = admitted()
			table.clear(scene.trace)
			leave(scene, player)
			expect(scene.trace):toEqual(RELEASED)
			Spec.is(scene.marks[player], "released", scene.visits[#scene.visits], "ended:101")
		end)

		it("keeps the lease when the profile save fails so another server cannot take a stale profile", function()
			local scene, player = admitted({ saves = false })
			leave(scene, player)
			Spec.is(scene.marks[player], "cleanup_refused", scene.leases[FIRST], true)
		end)

		it("re-welcomes an admitted pick by releasing it before another selection", function()
			local scene, player = admitted()
			scene.world.commit(101, SECOND, "Example Two")
			project(scene, player)
			expect(select(scene, player, SECOND).kind):toBe("accepted")
			Spec.is(scene.leases[FIRST], nil, scene.leases[SECOND], true)
		end)

		it("routes a departure, releases every holding before the teleport and carries the route", function()
			local scene, player = admitted()
			table.clear(scene.trace)
			local departed = depart(scene, player)
			Spec.is(departed.kind, "departed", departed.destinationId, HARBOR)
			expect(scene.trace):toEqual(RELEASED)
			local teleported = scene.teleports[1]
			expect(teleported.placeId):toBe(HARBOR_PLACE)
			local carrier = assert(Value.raw(teleported.options.data))
			Spec.is(carrier.characterId, FIRST, carrier.routeId, "101:1000:1")
			expect(scene.marks[player]):toBe("departing")
		end)

		it("refuses a departure that is unwelcome, paused or routed to an unknown door", function()
			local scene, player = projected({ travelPaused = false })
			expect(depart(scene, player).reason):toBe("departure_refused")
			select(scene, player, FIRST)
			scene.settings.travelPaused = true
			expect(depart(scene, player).reason):toBe("travel_paused")
			scene.settings.travelPaused = false
			Spec.is(depart(scene, player, "door.vault").reason, "handoff_refused", scene.leases[FIRST], true)
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("returns a character to the roster when the teleport throws or later fails", function()
			local scene, player = admitted({ teleportFails = true })
			expect(depart(scene, player).reason):toBe("released_recoverable")
			expect(scene.marks[player]):toBe("awaiting_selection")
			scene.settings.teleportFails = false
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
			local function reserve(request: unknown): unknown
				table.insert(reserved, assert(Value.raw(request)))
				return { ok = true, accessCode = "code.1" }
			end
			local function cancel(carrier: Lobby.Carrier): unknown
				table.insert(cancelled, carrier.routeId)
				return { ok = true }
			end
			local scene, player =
				admitted({ reservation = reservation(reserve, cancel, "standard"), teleportFails = true })
			expect(depart(scene, player).reason):toBe("released_recoverable")
			Spec.is(reserved[1].partyId, "party.101", reserved[1].matchmakingType, "standard")
			expect(cancelled):toEqual({ "101:1000:1" })
		end)

		it("holds the character at the door when a reservation is full or already present", function()
			local reason = "capacity_unavailable"
			local function reserve(): unknown
				return { ok = false, reason = reason }
			end
			local scene, player = admitted({ reservation = reservation(reserve, Spec.always({ ok = true })) })
			expect(depart(scene, player).reason):toBe("capacity_unavailable")
			reason = "already_present"
			expect(depart(scene, player).reason):toBe("handoff_pending")
			reason = "other"
			Spec.is(depart(scene, player).reason, "handoff_refused", scene.leases[FIRST], true)
		end)

		it("creates a character, reports the choice and publishes the new roster", function()
			local scene = lobby()
			local player = join(scene, 101)
			project(scene, player)
			local created = create(scene, player, "Example")
			Spec.is(created.kind, "created", created.characterId, "character.example")
			expect(scene.created):toEqual({ "red" })
			expect(select(scene, player, "character.example").kind):toBe("accepted")
		end)

		it("maps unchosen, full, refused and paused creations to wire reasons", function()
			local scene = lobby({ paused = false, submitError = "unlisted" })
			for index = 1, roster.REALM_LIMIT do
				scene.world.commit(101, "character.full" .. string.char(96 + index), "Full " .. string.char(64 + index))
			end
			local player = join(scene, 101)
			project(scene, player)
			expect(create(scene, player, "Unoffered").reason):toBe("class_unoffered")
			expect(create(scene, player, "Crowded").reason):toBe("roster_full")
			scene.settings.submitError = "name_taken"
			expect(create(scene, player, "Taken", "green").reason):toBe("name_taken")
			scene.settings.submitError = "roster_conflict"
			expect(create(scene, player, "Conflict", "green").reason):toBe("roster_full")
			scene.settings.submitError = "unlisted"
			expect(create(scene, player, "Other", "green").reason):toBe("create_refused")
			scene.settings.paused = true
			expect(create(scene, player, "Paused", "green").reason):toBe("unavailable")
			expect(scene.refusals[#scene.refusals]):toBe("create_refused:unavailable")
		end)

		it("resumes an interrupted creation before projecting and refuses while creation is paused", function()
			local scene = lobby({ paused = true, submitError = "name_taken" })
			scene.world.begin(101, FIRST, "Example One")
			local player = join(scene, 101)
			Spec.is(project(scene, player).reason, "selection_unreadable", #scene.submitted, 0)
			scene.settings.paused = false
			expect(project(scene, player).reason):toBe("selection_unreadable")
			Spec.is(scene.submitted[1].name, "Example One", scene.submitted[1].realmId, "red")
			expect(scene.refusals[#scene.refusals]):toBe("projection_refused:selection_unreadable")
		end)

		it("publishes the recently deleted list and refuses unowned or failed deletions", function()
			local scene, player = arrived({ deletionOutcome = { ok = false, error = "tombstone_expired" } })
			expect(delete(scene, player, "list").reason):toBe("unavailable")
			project(scene, player)
			local listed = delete(scene, player, "list")
			Spec.is(listed.kind, "published", listed.rows, 1)
			expect(delete(scene, player, "delete", SECOND).reason):toBe("character_unowned")
			expect(delete(scene, player, "restore", SECOND).reason):toBe("tombstone_expired")
			expect(delete(scene, player, "purge", FIRST).reason):toBe("invalid_request")
		end)

		it("releases an admitted character before deleting and republishes the roster", function()
			local scene, player = admitted()
			expect(delete(scene, player, "delete", FIRST).kind):toBe("published")
			Spec.is(scene.leases[FIRST], nil, scene.marks[player], "awaiting_selection")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("lets the next pick succeed after a pick refused for a held lease", function()
			local scene, player = arrived()
			scene.world.commit(101, SECOND, "Example Two")
			project(scene, player)
			scene.leases[FIRST] = true
			expect(select(scene, player, FIRST).reason):toBe("selection_lease_held")
			expect(select(scene, player, SECOND).kind):toBe("accepted")
		end)

		it("accepts a retry sent from inside the refusal of a failed receipt", function()
			local retried = false
			local scene: Scene, player: Player
			scene, player = projected({
				publishes = false,
				send = function(channel: string, recipient: Player, payload: unknown)
					local fields = Value.raw(payload)
					if channel == "selection" and fields ~= nil and fields.kind == "refused" and not retried then
						retried = true
						scene.settings.publishes = true
						Spec.is(scene.marks[recipient], "awaiting_selection", scene.leases[FIRST], nil)
						select(scene, recipient, FIRST)
					end
				end,
			})
			select(scene, player, FIRST)
			Spec.is(retried, true, scene.marks[player], "admitted")
			expect(assert(scene.receipts[player]).characterId):toBe(FIRST)
		end)

		it("keeps an admitted pick when a later pick is past the rate limit", function()
			local scene, player = arrived()
			scene.world.commit(101, SECOND, "Example Two")
			project(scene, player)
			select(scene, player, FIRST)
			expect(select(scene, player, SECOND, false).reason):toBe("selection_rate_limited")
			Spec.is(scene.leases[FIRST], true, depart(scene, player).kind, "departed")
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
			local scene, player = projected({ publishes = false, releases = false })
			expect(select(scene, player, FIRST).reason):toBe("unavailable")
			scene.settings.publishes = true
			scene.settings.releases = true
			Spec.is(project(scene, player).kind, "projected", select(scene, player, FIRST).kind, "accepted")
			expect(depart(scene, player).kind):toBe("departed")
		end)

		it("refuses a second pick while a cancelled pick is still releasing", function()
			local scene, player = projected({ publishes = false, releases = false })
			local nested: { unknown } = {}
			local releases = 0
			scene.settings.onRelease = function()
				releases += 1
				if releases <= 2 then
					local request = intent(scene, player, FIRST)
					request.requestId = "nested"
					scene.requests.selection(true, player, request)
					table.insert(nested, last(scene, "selection").reason)
				end
			end
			for attempt = 1, 2 do
				select(scene, player, FIRST)
				Spec.is(nested[attempt], "selection_request_pending", releases, attempt)
			end
			expect(scene.leases[FIRST]):toBe(true)
		end)

		it("names why a departure was unwelcome to the refusal hook", function()
			local scene, player = arrived()
			depart(scene, player)
			project(scene, player)
			depart(scene, player)
			select(scene, player, FIRST)
			depart(scene, player, HARBOR, false)
			expect(scene.refusals):toEqual({
				"departure_refused:departure_refused:departure_unwelcome:no_entry",
				"departure_refused:departure_refused:departure_unwelcome:not_admitted",
				"departure_refused:departure_refused:departure_unwelcome:rate_limited",
			})
		end)

		it("keeps a failed receipt cancelled while its session cannot release, until stop releases it", function()
			local scene, player = projected({ publishes = false, releases = false })
			for _, reason in { "unavailable", "profile_still_leaving" } do
				expect(select(scene, player, FIRST).reason):toBe(reason)
				Spec.is(scene.marks[player], "cleanup_refused", scene.leases[FIRST], true)
			end
			scene.settings.releases = true
			Spec.is(assert(scene.outcome.stop)(), "released", scene.leases[FIRST], nil)
		end)

		it("never revives a visit removed or stopped while its receipt was being published", function()
			for _, stopping in { false, true } do
				local scene: Scene, player: Player
				scene, player = projected({
					receipt = function(recipient: Player, receipt: Lobby.Receipt?): boolean
						if receipt == nil then
							return true
						end
						if stopping then
							assert(scene.outcome.stop)()
						else
							leave(scene, recipient)
						end
						return false
					end,
				})
				scene.requests.selection(true, player, intent(scene, player, FIRST))
				Spec.is(scene.marks[player], "released", scene.leases[FIRST], nil)
				for _, row in scene.sent do
					expect(assert(Value.raw(row.payload)).kind == "accepted"):toBe(false)
				end
			end
		end)

		it("keeps the lease when a departure cannot save and admits again once saving recovers", function()
			local scene, player = admitted()
			scene.settings.saves = false
			expect(depart(scene, player).reason):toBe("handoff_refused")
			Spec.is(#scene.teleports, 0, scene.leases[FIRST], true)
			expect(project(scene, player).kind):toBe("projected")
			expect(select(scene, player, FIRST).reason):toBe("profile_still_leaving")
			scene.settings.saves = true
			Spec.is(select(scene, player, FIRST).kind, "accepted", depart(scene, player).kind, "departed")
			expect(scene.leases[FIRST]):toBeNil()
		end)

		it("abandons a departure whose player vanished mid-flight and lets the next attempt depart", function()
			local scene, player = admitted()
			local sent = #scene.sent
			scene.settings.onLoad = function()
				scene.present[player] = nil
			end
			scene.requests.departure(true, player, { requestId = "depart", destinationId = HARBOR })
			scene.settings.onLoad = nil
			Spec.is(#scene.sent, sent, scene.marks[player], "admitted", scene.leases[FIRST], true)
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
			Spec.is(scene.leases[FIRST], true, scene.marks[player], "admitted")
			expect(select(scene, player, FIRST).kind):toBe("accepted")
		end)

		it("refuses another account's character and another player's delete intent", function()
			local scene, owner = admitted()
			scene.world.commit(202, SECOND, "Example Two")
			local intruder = join(scene, 202)
			project(scene, intruder)
			expect(select(scene, intruder, FIRST).reason):toBe("character_unowned")
			expect(delete(scene, intruder, "delete", FIRST).reason):toBe("character_unowned")
			Spec.is(scene.leases[FIRST], true, scene.marks[owner], "admitted")
		end)

		it("swallows a failed send without counting it as delivered", function()
			local scene, player = projected({
				send = function(channel: string)
					if channel == "selection" then
						error("client gone", 0)
					end
				end,
			})
			scene.requests.selection(true, player, intent(scene, player, FIRST))
			Spec.is(scene.leases[FIRST], nil, scene.receipts[player], nil)
			expect(scene.marks[player]):toBe("awaiting_selection")
		end)

		it("drives selection and departure through direct channels for automated launches", function()
			local scene, player = arrived()
			local channels = assert(scene.direct[player])
			expect(channels.present()):toBe(true)
			expect(Value.raw(channels.projection({ requestId = "project" })) ~= nil):toBe(true)
			expect(channels.selection(intent(scene, player, FIRST))):toBe(true)
			expect(channels.departure({ requestId = "depart", destinationId = HARBOR })):toBe(true)
			scene.present[player] = nil
			expect(channels.present()):toBe(false)
		end)
	end)
end
