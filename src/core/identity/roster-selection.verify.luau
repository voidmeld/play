--!strict

local Accounts = require("../../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Deletion = require("./deletion")
local Result = require("../../kernel/result")
local Roster = require("./roster")
local Selection = require("./roster-selection")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type State = Accounts.State

local USER = 101
local FIRST = "character.a"
local SECOND = "character.b"
local THIRD = "character.c"

local roster = Roster.create(Accounts.policy)
local deletion = Deletion.create(Accounts.policy)
local selection = Selection.create(Accounts.policy, Accounts.accounts)

local function withRoster(value: State, next: Roster.Roster): State
	local fields = assert(Value.raw(value))
	fields.roster = next
	return assert(Accounts.accounts.validate(fields))
end

local function seeded()
	local world = Accounts.new()
	world.commit(USER, SECOND, "Second Hero", "red")
	world.commit(USER, FIRST, "First Hero", "red")
	world.commit(USER, THIRD, "Third Hero", "green")
	local value = Result.unwrap(world.repository.loadAccount(USER))
	local played = roster.markPlayed(value.roster, FIRST, 50)
	played = roster.markPlayed(played, SECOND, 50)
	return world, withRoster(value, played)
end

local function account(): State
	local _, value = seeded()
	return value
end

local function ready(value: unknown): Selection.Ready
	local state = selection.load(selection.initial(), value, USER)
	assert(state.phase == "ready", "projection refused")
	return state
end

local function intent(revision: number, characterId: string): unknown
	local value: Selection.Intent = { kind = "select_character", accountRevision = revision, characterId = characterId }
	return table.freeze(value)
end

local function reason(state: Selection.State): string?
	return if state.phase == "refused" then state.reason else nil
end

local function unsettled(characterId: string): State
	local world = Accounts.new()
	local value = world.begin(USER, characterId, "Pending Hero")
	return value
end

local function grown(): (State, State)
	local world, value = seeded()
	world.commit(USER, "character.d", "Fourth Hero", "blue")
	return value, Result.unwrap(world.repository.loadAccount(USER))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roster selection projection", function()
		it("projects a frozen card list for every configured realm in roster order", function()
			local value = account()
			local projection = ready(value).projection
			expect(projection.schemaVersion):toBe(1)
			expect(projection.userId):toBe(USER)
			expect(projection.accountRevision):toBe(value.revision)
			expect(selection.REALMS):toEqual({ "blue", "green", "red" })
			expect(#projection.realms.red):toBe(2)
			expect(projection.realms.red[1].characterId):toBe(FIRST)
			expect(projection.realms.red[2].characterId):toBe(SECOND)
			expect(#projection.realms.green):toBe(1)
			expect(#projection.realms.blue):toBe(0)
			expect(table.isfrozen(projection)):toBe(true)
			expect(table.isfrozen(projection.realms.red[1])):toBe(true)
			local fields = 0
			for _ in assert(Value.raw(projection.realms.red[1])) do
				fields += 1
			end
			expect(fields):toBe(10)
		end)

		it("carries the first level and the never-departed value until a character leaves", function()
			local value = account()
			local card = ready(value).projection.realms.red[1]
			expect(card.level):toBe(roster.MIN_LEVEL)
			expect(card.lastDestinationId):toBe(roster.NEVER_DEPARTED)
			local moved = roster.markLevel(value.roster, FIRST, 7)
			moved = roster.markDeparted(moved, FIRST, "door.harbor")
			local departed = ready(withRoster(value, moved)).projection.realms.red
			expect(departed[1].level):toBe(7)
			expect(departed[1].lastDestinationId):toBe("door.harbor")
			expect(departed[2].lastDestinationId):toBe(false)
		end)

		it("refuses malformed, foreign, unsettled and deleting accounts", function()
			local hostile: { unknown } = { {}, (setmetatable({}, {})), { schemaVersion = 1, userId = USER } }
			for _, value in hostile do
				expect(selection.load(selection.initial(), value, USER).phase):toBe("refused")
			end
			local value = account()
			expect(reason(selection.load(selection.initial(), value, 102))):toBe("user_mismatch")
			expect(reason(selection.load(selection.initial(), value, 0))):toBe("user_invalid")
			expect(reason(selection.load(selection.initial(), unsettled("character.p"), USER))):toBe(
				"aggregate_unsettled"
			)
			local prepared = deletion.prepare(nil, {
				userId = USER,
				operationId = "delete.9",
				characterId = FIRST,
				displayName = "First Hero",
				requestedAtUnix = 90,
				fence = 30,
				leaseRevision = 1,
			})
			local deleting = assert(Accounts.accounts.transitionDeletion(value, prepared.state))
			expect(reason(selection.load(selection.initial(), deleting, USER))):toBe("aggregate_unsettled")
			local malformed = assert(Value.raw(value))
			local rows = assert(Value.raw(value.roster))
			rows.characters = { [2] = value.roster.characters[1] }
			malformed.roster = rows
			expect(reason(selection.load(selection.initial(), malformed, USER))):toBe("aggregate_invalid")
			expect(reason(selection.load(ready(value), value, USER))):toBe("load_order")
		end)
	end)

	describe("roster selection opening", function()
		it("opens on the most recently played character across every realm", function()
			local value = account()
			local opening = assert(selection.opening(ready(value)))
			expect(opening.kind):toBe("character")
			expect(opening.characterId):toBe(FIRST)
			expect(table.isfrozen(opening)):toBe(true)
			local moved = withRoster(value, roster.markPlayed(value.roster, THIRD, 99))
			expect(assert(selection.opening(ready(moved))).characterId):toBe(THIRD)
		end)

		it("opens an empty account on creation and reads only a ready state", function()
			local empty = assert(selection.opening(ready(Accounts.accounts.empty(USER))))
			expect(empty.kind):toBe("create")
			expect(empty.characterId):toBe(false)
			local value = account()
			expect(selection.opening(selection.initial())):toBeNil()
			expect(selection.opening(selection.select(ready(value), value, USER, intent(value.revision, FIRST)))):toBeNil()
			expect(selection.opening(nil)):toBeNil()
			expect(selection.opening({ phase = "ready" })):toBeNil()
		end)
	end)

	describe("roster selection state", function()
		it("selects only a currently owned character and replays the same pick", function()
			local value = account()
			local selected = selection.select(ready(value), value, USER, intent(value.revision, FIRST))
			expect(selected):toEqual({
				phase = "selected",
				selection = { userId = USER, accountRevision = value.revision, characterId = FIRST },
			})
			expect(selection.select(selected, value, USER, intent(value.revision, FIRST))):toBe(selected)
			expect(reason(selection.select(selected, value, USER, intent(value.revision, SECOND)))):toBe(
				"selection_terminal"
			)
			expect(reason(selection.select(selected, value, 102, intent(value.revision, FIRST)))):toBe("user_mismatch")
			expect(reason(selection.select(selected, value, USER, intent(value.revision - 1, FIRST)))):toBe(
				"intent_stale"
			)
			expect(reason(selection.select(selected, unsettled("character.p"), USER, intent(value.revision, FIRST)))):toBe(
				"aggregate_unsettled"
			)
			expect(reason(selection.select(selected, Accounts.accounts.empty(USER), USER, intent(0, FIRST)))):toBe(
				"character_unowned"
			)
			local partial = table.freeze({ phase = "selected", selection = table.freeze({ userId = USER }) })
			expect(reason(selection.select(partial, value, USER, intent(value.revision, FIRST)))):toBe("state_invalid")
		end)

		it("answers ownership only for a settled account of the exact user", function()
			local value = account()
			expect(selection.owned(value, USER, FIRST)):toBe(true)
			expect(selection.owned(value, USER, THIRD)):toBe(true)
			expect(selection.owned(value, USER, "character.z")):toBe(false)
			expect(selection.owned(value, 102, FIRST)):toBe(false)
			expect(selection.owned(value, 0, FIRST)):toBe(false)
			expect(selection.owned(unsettled("character.p"), USER, "character.p")):toBe(false)
			local hostileAccounts: { unknown } = { false, {}, (setmetatable({}, {})), { schemaVersion = 1 } }
			for _, hostile in hostileAccounts do
				local ok, result = pcall(selection.owned, hostile, USER, FIRST)
				expect(ok):toBe(true)
				expect(result):toBe(false)
			end
			local hostileIds: { unknown } = { "", string.rep("c", 65), 1, {}, false }
			for _, hostile in hostileIds do
				local ok, result = pcall(selection.owned, value, USER, hostile)
				expect(ok):toBe(true)
				expect(result):toBe(false)
			end
		end)

		it("refuses picks before projection, stale, foreign, malformed and expanded intents", function()
			local value, changed = grown()
			expect(reason(selection.select(selection.initial(), value, USER, {}))):toBe("selection_order")
			local state = ready(value)
			local hostile: { unknown } =
				{
					{},
					{ kind = "select_character", accountRevision = value.revision, characterId = FIRST },
					table.freeze({
						kind = "select_character",
						accountRevision = value.revision,
						characterId = FIRST,
						classId = "forged",
					}),
					(setmetatable(
						{ kind = "select_character", accountRevision = value.revision, characterId = FIRST },
						{}
					)),
				}
			for _, raw in hostile do
				expect(reason(selection.select(state, value, USER, raw))):toBe("intent_invalid")
			end
			expect(reason(selection.select(state, value, USER, intent(value.revision, "foreign")))):toBe(
				"character_unowned"
			)
			expect(reason(selection.select(state, changed, USER, intent(value.revision, FIRST)))):toBe("revision_stale")
			expect(reason(selection.select(state, value, USER, intent(value.revision - 1, FIRST)))):toBe("intent_stale")
		end)

		it("refuses a pick recorded for another user than the account it meets", function()
			local value = account()
			local forged = table.freeze({
				phase = "selected",
				selection = table.freeze({ userId = 999, accountRevision = value.revision, characterId = FIRST }),
			})
			expect(reason(selection.select(forged, value, USER, intent(value.revision, FIRST)))):toBe("user_mismatch")
		end)

		it("reads back only exact frozen states it could have produced", function()
			local value = account()
			local projection = ready(value).projection
			local cards = assert(Value.raw(projection.realms))
			cards.red = table.freeze({ projection.realms.green[1] })
			local misplaced = table.freeze({
				phase = "ready",
				projection = table.freeze({
					schemaVersion = 1,
					userId = USER,
					accountRevision = value.revision,
					realms = table.freeze(cards),
				}),
			})
			expect(reason(selection.select(misplaced, value, USER, intent(value.revision, FIRST)))):toBe(
				"state_invalid"
			)
			local copied = table.freeze({ phase = "ready", projection = projection })
			expect(selection.select(copied, value, USER, intent(value.revision, FIRST)).phase):toBe("selected")
			expect(reason(selection.select({ phase = "unloaded" }, value, USER, intent(0, FIRST)))):toBe(
				"state_invalid"
			)
		end)
	end)

	describe("roster selection departure revalidation", function()
		it("requires the exact frozen starter profile, revision, ownership, realm and user", function()
			local value, changed = grown()
			local selected = selection.select(ready(value), value, USER, intent(value.revision, THIRD))
			local profile = table.freeze({ characterId = THIRD, realmId = "green", level = 1 })
			local revalidated = assert(selection.revalidateSelected(selected, value, USER, profile))
			expect(revalidated.characterId):toBe(THIRD)
			expect(revalidated.realmId):toBe("green")
			expect(revalidated.level):toBe(1)
			expect(table.isfrozen(revalidated)):toBe(true)
			local forged = table.freeze({
				phase = "selected",
				selection = table.freeze({ userId = 999, accountRevision = value.revision, characterId = THIRD }),
			})
			expect(selection.revalidateSelected(forged, value, USER, profile)):toBeNil()
			expect(selection.revalidateSelected(selected, changed, USER, profile)):toBeNil()
			expect(selection.revalidateSelected(selected, value, 102, profile)):toBeNil()
			expect(selection.revalidateSelected(selected, Accounts.accounts.empty(USER), USER, profile)):toBeNil()
			expect(selection.revalidateSelected(selected, value, USER, {
				characterId = THIRD,
				realmId = "green",
				level = 1,
			})):toBeNil()
			local hostile: { unknown } = {
				false,
				table.freeze({ characterId = FIRST, realmId = "red", level = 1 }),
				table.freeze({ characterId = THIRD, realmId = "red", level = 1 }),
				table.freeze({ characterId = THIRD, realmId = "green", level = 0 }),
				table.freeze({ characterId = THIRD, realmId = "green", level = 1, extra = true }),
				(setmetatable({ characterId = THIRD, realmId = "green", level = 1 }, {})),
			}
			for _, raw in hostile do
				local ok, result = pcall(selection.revalidateSelected, selected, value, USER, raw)
				expect(ok):toBe(true)
				expect(result):toBeNil()
			end
		end)
	end)
end
