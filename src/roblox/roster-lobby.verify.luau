--!strict

local Bdd = require("@verify/src/bdd")
local Lobby = require("./roster-lobby")
local Scenes = require("./internal/specs/lobby-scene")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Player = Scenes.Player
type Scene = Scenes.Scene
type Settings = Scenes.Settings

local HARBOR = "door.harbor"
local HARBOR_PLACE = 303
local FIRST = "character.a"
local SECOND = "character.b"
local RELEASED = { "receipt_clear", "session_release", "profile_unload:" .. FIRST, "release_lease:" .. FIRST }

local arrived, projected, admitted = Scenes.arrived, Scenes.projected, Scenes.admitted
local join, leave, last, project = Scenes.join, Scenes.leave, Scenes.last, Scenes.project
local intent, select, depart = Scenes.intent, Scenes.select, Scenes.depart
local create, delete, reservation = Scenes.create, Scenes.delete, Scenes.reservation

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
			local scene = Scenes.start({ unbound = true })
			expect(scene.outcome):toEqual({ phase = "startup_refused", reason = "routing" })
			Spec.is(scene.requests.selection, nil, #scene.reports, 0)
		end)

		it("disposes and rethrows when a serve port fails while wiring", function()
			local refusing: Settings = {
				serveDeletion = function(_handler: Lobby.Handler<Player>): Lobby.Subscription
					error("serve unavailable", 0)
				end,
			}
			local ok, failure = pcall(Scenes.start, refusing)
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
			local scene = Scenes.start()
			local player = join(scene, 101)
			project(scene, player)
			local created = create(scene, player, "Example")
			Spec.is(created.kind, "created", created.characterId, "character.example")
			expect(scene.created):toEqual({ "red" })
			expect(select(scene, player, "character.example").kind):toBe("accepted")
		end)

		it("maps unchosen, full, refused and paused creations to wire reasons", function()
			local scene = Scenes.start({ paused = false, submitError = "unlisted" })
			for index = 1, Scenes.roster.REALM_LIMIT do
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
			local scene = Scenes.start({ paused = true, submitError = "name_taken" })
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
