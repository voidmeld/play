--!strict

local Bdd = require("@verify/src/bdd")
local Catalog = require("../core/events/catalog")
local Counter = require("../core/quest/counter")
local CueMixer = require("./cue-mixer")
local EquipmentQueue = require("./equipment-queue")
local Exchange = require("../core/trade/exchange")
local Index = require("../core/quest/index")
local InputProfile = require("./input-profile")
local Levels = require("../core/progression/levels")
local Lifecycle = require("../core/quest/lifecycle")
local Mailbox = require("../core/mail/mailbox")
local MovementIntake = require("./movement-intake")
local Nameplates = require("./nameplates")
local NpcMotion = require("./npc-motion")
local Objectives = require("../core/quest/objectives")
local Recipes = require("../core/craft/recipes")
local RemoteAdmission = require("./remote-admission")
local Schedule = require("../core/events/schedule")
local ScreenLabels = require("./screen-labels")
local Stacks = require("../core/inventory/stacks")
local Thumbstick = require("./thumbstick")
local Vault = require("../core/bank/vault")
local Verify = require("@verify/src/core")
local Watch = require("../core/events/watch")

type Profile = { coin: number, inventory: { [string]: number } }
type Point = MovementIntake.Point

local modules: { [string]: unknown } = {
	["core/actors"] = require("../core/actors"),
	["core/actors/aggro"] = require("../core/actors/aggro"),
	["core/actors/circuit"] = require("../core/actors/circuit"),
	["core/actors/engagement"] = require("../core/actors/engagement"),
	["core/actors/group"] = require("../core/actors/group"),
	["core/actors/leash"] = require("../core/actors/leash"),
	["core/actors/respawn"] = require("../core/actors/respawn"),
	["core/actors/route"] = require("../core/actors/route"),
	["core/bank"] = require("../core/bank"),
	["core/bank/vault"] = require("../core/bank/vault"),
	["core/cast"] = require("../core/cast"),
	["core/cast/queue"] = require("../core/cast/queue"),
	["core/character"] = require("../core/character"),
	["core/character/respawn-host"] = require("../core/character/respawn-host"),
	["core/chat"] = require("../core/chat"),
	["core/chat/channels"] = require("../core/chat/channels"),
	["core/chat/phrases"] = require("../core/chat/phrases"),
	["core/combat"] = require("../core/combat"),
	["core/combat/contact"] = require("../core/combat/contact"),
	["core/combat/hits"] = require("../core/combat/hits"),
	["core/control"] = require("../core/control"),
	["core/control/diminishing"] = require("../core/control/diminishing"),
	["core/craft"] = require("../core/craft"),
	["core/craft/recipes"] = require("../core/craft/recipes"),
	["core/death"] = require("../core/death"),
	["core/death/debt"] = require("../core/death/debt"),
	["core/death/places"] = require("../core/death/places"),
	["core/death/release"] = require("../core/death/release"),
	["core/death/revive"] = require("../core/death/revive"),
	["core/dialogue"] = require("../core/dialogue"),
	["core/dialogue/choice"] = require("../core/dialogue/choice"),
	["core/dialogue/conversation"] = require("../core/dialogue/conversation"),
	["core/dialogue/session"] = require("../core/dialogue/session"),
	["core/effects"] = require("../core/effects"),
	["core/effects/timed"] = require("../core/effects/timed"),
	["core/events"] = require("../core/events"),
	["core/events/catalog"] = require("../core/events/catalog"),
	["core/events/schedule"] = require("../core/events/schedule"),
	["core/events/watch"] = require("../core/events/watch"),
	["core/identity"] = require("../core/identity"),
	["core/identity/account"] = require("../core/identity/account"),
	["core/identity/account-lease"] = require("../core/identity/account-lease"),
	["core/identity/character-lease"] = require("../core/identity/character-lease"),
	["core/identity/character-lease-store"] = require("../core/identity/character-lease-store"),
	["core/identity/creation"] = require("../core/identity/creation"),
	["core/identity/creation-record"] = require("../core/identity/creation-record"),
	["core/identity/deletion"] = require("../core/identity/deletion"),
	["core/identity/name-claims"] = require("../core/identity/name-claims"),
	["core/identity/name-record"] = require("../core/identity/name-record"),
	["core/identity/policy"] = require("../core/identity/policy"),
	["core/identity/retirement"] = require("../core/identity/retirement"),
	["core/identity/roster"] = require("../core/identity/roster"),
	["core/identity/roster-selection"] = require("../core/identity/roster-selection"),
	["core/identity/routing"] = require("../core/identity/routing"),
	["core/internal/chronicle-read"] = require("../core/internal/chronicle-read"),
	["core/internal/fellowship-read"] = require("../core/internal/fellowship-read"),
	["core/internal/season-read"] = require("../core/internal/season-read"),
	["core/internal/shape"] = require("../core/internal/shape"),
	["core/inventory"] = require("../core/inventory"),
	["core/inventory/cargo"] = require("../core/inventory/cargo"),
	["core/inventory/equipment"] = require("../core/inventory/equipment"),
	["core/inventory/stacks"] = require("../core/inventory/stacks"),
	["core/loot"] = require("../core/loot"),
	["core/loot/decision"] = require("../core/loot/decision"),
	["core/loot/roll"] = require("../core/loot/roll"),
	["core/mail"] = require("../core/mail"),
	["core/mail/mailbox"] = require("../core/mail/mailbox"),
	["core/map"] = require("../core/map"),
	["core/map/coordinates"] = require("../core/map/coordinates"),
	["core/map/exploration"] = require("../core/map/exploration"),
	["core/map/geometry"] = require("../core/map/geometry"),
	["core/map/grid-path"] = require("../core/map/grid-path"),
	["core/map/polyline"] = require("../core/map/polyline"),
	["core/map/renderer"] = require("../core/map/renderer"),
	["core/map/updates"] = require("../core/map/updates"),
	["core/map/viewport"] = require("../core/map/viewport"),
	["core/market"] = require("../core/market"),
	["core/market/book"] = require("../core/market/book"),
	["core/market/conservation"] = require("../core/market/conservation"),
	["core/market/goods"] = require("../core/market/goods"),
	["core/market/wallet"] = require("../core/market/wallet"),
	["core/match"] = require("../core/match"),
	["core/match/inbox"] = require("../core/match/inbox"),
	["core/match/invitations"] = require("../core/match/invitations"),
	["core/match/leaderboard"] = require("../core/match/leaderboard"),
	["core/match/lobby"] = require("../core/match/lobby"),
	["core/match/pairing"] = require("../core/match/pairing"),
	["core/match/port"] = require("../core/match/port"),
	["core/match/rating"] = require("../core/match/rating"),
	["core/match/search"] = require("../core/match/search"),
	["core/match/turns"] = require("../core/match/turns"),
	["core/motion"] = require("../core/motion"),
	["core/motion/action"] = require("../core/motion/action"),
	["core/motion/locomotion"] = require("../core/motion/locomotion"),
	["core/motion/pose"] = require("../core/motion/pose"),
	["core/net"] = require("../core/net"),
	["core/net/messages"] = require("../core/net/messages"),
	["core/net/payload"] = require("../core/net/payload"),
	["core/net/rate-limit"] = require("../core/net/rate-limit"),
	["core/orders"] = require("../core/orders"),
	["core/orders/patron"] = require("../core/orders/patron"),
	["core/orders/work"] = require("../core/orders/work"),
	["core/persistence"] = require("../core/persistence"),
	["core/persistence/indexed-write"] = require("../core/persistence/indexed-write"),
	["core/persistence/profile-layout"] = require("../core/persistence/profile-layout"),
	["core/persistence/profile-session"] = require("../core/persistence/profile-session"),
	["core/persistence/projected-write"] = require("../core/persistence/projected-write"),
	["core/persistence/record-store"] = require("../core/persistence/record-store"),
	["core/persistence/session-lock"] = require("../core/persistence/session-lock"),
	["core/persistence/store-host"] = require("../core/persistence/store-host"),
	["core/professions"] = require("../core/professions"),
	["core/professions/crafting"] = require("../core/professions/crafting"),
	["core/professions/fishing"] = require("../core/professions/fishing"),
	["core/professions/gathering"] = require("../core/professions/gathering"),
	["core/professions/harvest"] = require("../core/professions/harvest"),
	["core/professions/milestones"] = require("../core/professions/milestones"),
	["core/professions/progression"] = require("../core/professions/progression"),
	["core/professions/session"] = require("../core/professions/session"),
	["core/professions/skills"] = require("../core/professions/skills"),
	["core/professions/tokens"] = require("../core/professions/tokens"),
	["core/professions/types"] = require("../core/professions/types"),
	["core/progression"] = require("../core/progression"),
	["core/progression/achievements"] = require("../core/progression/achievements"),
	["core/progression/actionbar"] = require("../core/progression/actionbar"),
	["core/progression/consumables"] = require("../core/progression/consumables"),
	["core/progression/fingerprinted-transactions"] = require("../core/progression/fingerprinted-transactions"),
	["core/progression/grants"] = require("../core/progression/grants"),
	["core/progression/hearth"] = require("../core/progression/hearth"),
	["core/progression/hearth-host"] = require("../core/progression/hearth-host"),
	["core/progression/levels"] = require("../core/progression/levels"),
	["core/progression/recovery"] = require("../core/progression/recovery"),
	["core/progression/reputation"] = require("../core/progression/reputation"),
	["core/progression/season"] = require("../core/progression/season"),
	["core/progression/settlement"] = require("../core/progression/settlement"),
	["core/progression/standing-credit"] = require("../core/progression/standing-credit"),
	["core/progression/talent-ranks"] = require("../core/progression/talent-ranks"),
	["core/progression/talents"] = require("../core/progression/talents"),
	["core/progression/tracking"] = require("../core/progression/tracking"),
	["core/progression/transactions"] = require("../core/progression/transactions"),
	["core/quest"] = require("../core/quest"),
	["core/quest/claims"] = require("../core/quest/claims"),
	["core/quest/counter"] = require("../core/quest/counter"),
	["core/quest/index"] = require("../core/quest/index"),
	["core/quest/journal"] = require("../core/quest/journal"),
	["core/quest/lifecycle"] = require("../core/quest/lifecycle"),
	["core/quest/lockout"] = require("../core/quest/lockout"),
	["core/quest/markers"] = require("../core/quest/markers"),
	["core/quest/objectives"] = require("../core/quest/objectives"),
	["core/quest/progress"] = require("../core/quest/progress"),
	["core/quest/rotation"] = require("../core/quest/rotation"),
	["core/quest/run"] = require("../core/quest/run"),
	["core/social"] = require("../core/social"),
	["core/social/allies"] = require("../core/social/allies"),
	["core/social/chronicle"] = require("../core/social/chronicle"),
	["core/social/fellowship"] = require("../core/social/fellowship"),
	["core/social/formation"] = require("../core/social/formation"),
	["core/social/group"] = require("../core/social/group"),
	["core/social/guildbank"] = require("../core/social/guildbank"),
	["core/social/guildhome"] = require("../core/social/guildhome"),
	["core/social/guildledger"] = require("../core/social/guildledger"),
	["core/social/membership"] = require("../core/social/membership"),
	["core/social/notes"] = require("../core/social/notes"),
	["core/social/profile"] = require("../core/social/profile"),
	["core/social/rally"] = require("../core/social/rally"),
	["core/social/roster"] = require("../core/social/roster"),
	["core/social/shape"] = require("../core/social/shape"),
	["core/social/warband"] = require("../core/social/warband"),
	["core/stats"] = require("../core/stats"),
	["core/stats/sheet"] = require("../core/stats/sheet"),
	["core/threat"] = require("../core/threat"),
	["core/threat/contribution"] = require("../core/threat/contribution"),
	["core/threat/table"] = require("../core/threat/table"),
	["core/trade"] = require("../core/trade"),
	["core/trade/exchange"] = require("../core/trade/exchange"),
	["core/trade/receipt"] = require("../core/trade/receipt"),
	["core/vendors"] = require("../core/vendors"),
	["core/vendors/exchange"] = require("../core/vendors/exchange"),
	["kernel/codec"] = require("../kernel/codec"),
	["kernel/event-log"] = require("../kernel/event-log"),
	["kernel/lease"] = require("../kernel/lease"),
	["kernel/result"] = require("../kernel/result"),
	["kernel/store"] = require("../kernel/store"),
	["kernel/value"] = require("../kernel/value"),
	["roblox/animator"] = require("./animator"),
	["roblox/bank"] = require("./bank"),
	["roblox/camera"] = require("./camera"),
	["roblox/character-admission"] = require("./character-admission"),
	["roblox/character-creation"] = require("./character-creation"),
	["roblox/character-deletion"] = require("./character-deletion"),
	["roblox/character-profile-admission"] = require("./character-profile-admission"),
	["roblox/chat"] = require("./chat"),
	["roblox/consumables"] = require("./consumables"),
	["roblox/contact-markers"] = require("./contact-markers"),
	["roblox/conversation-camera"] = require("./conversation-camera"),
	["roblox/cue-mixer"] = require("./cue-mixer"),
	["roblox/cue-playback"] = require("./cue-playback"),
	["roblox/data-store"] = require("./data-store"),
	["roblox/equipment-queue"] = require("./equipment-queue"),
	["roblox/equipment-rig"] = require("./equipment-rig"),
	["roblox/guild-bank"] = require("./guild-bank"),
	["roblox/hit-pause"] = require("./hit-pause"),
	["roblox/input-bindings"] = require("./input-bindings"),
	["roblox/input-contexts"] = require("./input-contexts"),
	["roblox/input-profile"] = require("./input-profile"),
	["roblox/internal/social-views"] = require("./internal/social-views"),
	["roblox/inventory"] = require("./inventory"),
	["roblox/leased-record-session"] = require("./leased-record-session"),
	["roblox/mail"] = require("./mail"),
	["roblox/map"] = require("./map"),
	["roblox/market"] = require("./market"),
	["roblox/market-profile-wallet"] = require("./market-profile-wallet"),
	["roblox/market-settlement"] = require("./market-settlement"),
	["roblox/messaging"] = require("./messaging"),
	["roblox/movement-intake"] = require("./movement-intake"),
	["roblox/movement-sender"] = require("./movement-sender"),
	["roblox/nameplates"] = require("./nameplates"),
	["roblox/npc-motion"] = require("./npc-motion"),
	["roblox/party"] = require("./party"),
	["roblox/party-run"] = require("./party-run"),
	["roblox/persistence/store"] = require("./persistence/store"),
	["roblox/professions"] = require("./professions"),
	["roblox/profile-sessions"] = require("./profile-sessions"),
	["roblox/profile-store"] = require("./profile-store"),
	["roblox/profile-transaction"] = require("./profile-transaction"),
	["roblox/profile-transfer"] = require("./profile-transfer"),
	["roblox/quest-durability"] = require("./quest-durability"),
	["roblox/remote-admission"] = require("./remote-admission"),
	["roblox/remote-events"] = require("./remote-events"),
	["roblox/roster-lobby"] = require("./roster-lobby"),
	["roblox/roster-lobby-assembly"] = require("./roster-lobby-assembly"),
	["roblox/screen-labels"] = require("./screen-labels"),
	["roblox/social-fellowship"] = require("./social-fellowship"),
	["roblox/social-formation"] = require("./social-formation"),
	["roblox/social-host"] = require("./social-host"),
	["roblox/social-notes"] = require("./social-notes"),
	["roblox/social-panel"] = require("./social-panel"),
	["roblox/social-party"] = require("./social-party"),
	["roblox/social-records"] = require("./social-records"),
	["roblox/social-warband"] = require("./social-warband"),
	["roblox/social-whispers"] = require("./social-whispers"),
	["roblox/target-selection"] = require("./target-selection"),
	["roblox/thumbstick"] = require("./thumbstick"),
	["roblox/trade"] = require("./trade"),
	["roblox/travel-placement"] = require("./travel-placement"),
	["roblox/world-prompts"] = require("./world-prompts"),
}

local function release() end

local function objectives(): Objectives.Catalog
	return table.clone(Objectives.catalog({
		order = { "defeat" },
		kinds = { defeat = { event = "defeated", required = { "enemy" } } },
	}))
end

local function movement(connects: boolean): MovementIntake.Dependencies<string, string>
	return {
		clock = function(): number
			return 0
		end,
		registerClose = function(_close: () -> ()): () -> ()
			return release
		end,
		remote = {
			connect = function(_receive: (boolean, string, unknown) -> ()): () -> ()
				assert(connects, "remote unavailable")
				return release
			end,
			acknowledge = function(_player: string, _ack: MovementIntake.Ack) end,
		},
		step = {
			connect = function(_step: () -> ()): () -> ()
				return release
			end,
		},
		players = {
			validatePlayer = function(_player: string): boolean
				return false
			end,
			isPresent = function(_player: string): boolean
				return false
			end,
			identity = function(_player: string): number
				return 1
			end,
			currentBody = function(_player: string): string?
				return nil
			end,
		},
		normalize = function(_raw: unknown): MovementIntake.Normalized?
			return nil
		end,
		control = {
			apply = function(_body: string, _intent: Point, _facing: Point?): boolean
				return true
			end,
			restore = function(_body: string, _x: number, _z: number): boolean
				return true
			end,
		},
		snapshot = {
			state = function(_player: string): MovementIntake.State?
				return nil
			end,
			reset = function(_player: string, _epoch: number) end,
			move = function(
				_player: string,
				_intent: Point,
				_strafe: boolean,
				_epoch: number,
				_sequence: number
			): boolean
				return true
			end,
			observe = function(_body: string): MovementIntake.Observation?
				return nil
			end,
			setPlayerSnapshot = function(
				_player: string,
				_x: number,
				_z: number,
				_hp: number,
				_active: boolean?
			): boolean
				return true
			end,
			travelRevision = function(_body: string): number
				return 0
			end,
		},
		mark = function(_phase: string, _detail: string?) end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function frozen(value: unknown): boolean
		return type(value) == "table" and table.isfrozen(value)
	end

	local function unfrozenInside(owner: unknown, path: string, seen: { [unknown]: boolean }, out: { string })
		if type(owner) ~= "table" or seen[owner] then
			return
		end
		seen[owner] = true
		if not table.isfrozen(owner) then
			table.insert(out, path)
		end
		for key, member in owner do
			unfrozenInside(member, path .. "." .. tostring(key), seen, out)
		end
	end

	describe("frozen module and operation tables", function()
		it("freezes every module table under core, kernel and roblox with every table it holds", function()
			local unfrozen: { string } = {}
			for name, module in modules do
				expect(type(module)):toBe("table")
				unfrozenInside(module, name, {}, unfrozen)
			end
			table.sort(unfrozen)
			expect(unfrozen):toEqual({})
		end)

		it("freezes the bank vault module and a vault without freezing its configuration", function()
			local config: Vault.Config<Profile> = {
				maxStack = 10,
				maxBagSlots = 4,
				maxBankSlots = 4,
				maxReceipts = 2,
				itemIdLimit = 8,
				bankerIdLimit = 8,
				requestIdLimit = 8,
				readProfile = function(profile: Profile): unknown
					return profile
				end,
				writeProfile = function(profile: Profile, _inventory: Vault.Inventory, _bank: Vault.State): Profile
					return profile
				end,
				permanent = function(_itemId: string): boolean
					return false
				end,
				fits = function(_profile: Profile, _before: Vault.Inventory, _after: Vault.Inventory): boolean
					return true
				end,
				transfer = function(profile: Profile, _request: Vault.Request): Profile
					return profile
				end,
			}
			expect(frozen(Vault)):toBe(true)
			expect(frozen(Vault.vault(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the craft recipes module and a recipe catalog", function()
			local config: Recipes.Config = { sources = { ore = true }, rungs = {} }
			expect(frozen(Recipes)):toBe(true)
			expect(frozen(Recipes.catalog(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the events catalog module and a catalog", function()
			local config: Catalog.Config = { schemaVersion = 1, contentKeys = { "spawns" } }
			expect(frozen(Catalog)):toBe(true)
			expect(frozen(Catalog.catalog(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the events schedule module and a schedule without freezing the supplied catalog", function()
			local config: Schedule.Config = {
				catalog = { schemaVersion = 1, events = {} },
				schemaVersion = 1,
				maxRewardMultiplier = 2,
				multiplierKeys = { "xp" },
				bonusKeys = { "coin" },
				contentKeys = { "spawns" },
				killSwitch = "events_off",
				enabledFlag = "events_on",
			}
			expect(frozen(Schedule)):toBe(true)
			expect(frozen(Schedule.schedule(config))):toBe(true)
			expect(frozen(config)):toBe(false)
			expect(frozen(config.catalog)):toBe(false)
		end)

		it("freezes the events watch module and a watch", function()
			local config: Watch.Config = {
				realms = { north = true },
				workPointCount = 1,
				minProtectionPlacements = 1,
				protectionTarget = 1,
				ticketPrefix = "watch",
				ordinaryTiers = { normal = true },
			}
			expect(frozen(Watch)):toBe(true)
			expect(frozen(Watch.watch(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the inventory stacks module and a stack rule set", function()
			local config: Stacks.Config = { maxStack = 10, baseCapacity = 4, permanentItems = {}, bagBonus = {} }
			expect(frozen(Stacks)):toBe(true)
			expect(frozen(Stacks.stacks(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the mailbox module and a mailbox without freezing its configuration", function()
			local config: Mailbox.Config<Profile> = {
				maxItems = 2,
				maxCount = 10,
				maxCoin = 100,
				maxUserId = 1000,
				maxTimestamp = 1000,
				maxTtl = 100,
				itemIdLimit = 8,
				requestIdLimit = 8,
				characterIdLimit = 8,
				maxPointers = 2,
				readAccount = function(profile: Profile): unknown
					return profile
				end,
				writeAccount = function(profile: Profile, _account: Mailbox.Account): Profile
					return profile
				end,
				capacity = function(_profile: Profile): number
					return 4
				end,
				entries = function(_inventory: Mailbox.Inventory): number
					return 0
				end,
			}
			expect(frozen(Mailbox)):toBe(true)
			expect(frozen(Mailbox.mailbox(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the trade exchange module and an exchange", function()
			local config: Exchange.Config =
				{ maxItems = 2, maxCount = 10, maxCoin = 100, maxUserId = 1000, maxRevision = 8, idLimit = 8 }
			expect(frozen(Exchange)):toBe(true)
			expect(frozen(Exchange.exchange(config))):toBe(true)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the progression levels module and a level rule set without freezing the curve", function()
			local curve =
				{ id = "curve", maxLevel = 2, rows = { { level = 1, totalXp = 0 }, { level = 2, totalXp = 10 } } }
			local config: Levels.Config = { curve = curve, curveId = "curve", maxLevel = 2 }
			expect(frozen(Levels)):toBe(true)
			expect(frozen(Levels.levels(config))):toBe(true)
			expect(frozen(config)):toBe(false)
			expect(frozen(curve)):toBe(false)
			expect(frozen(curve.rows)):toBe(false)
		end)

		it("freezes the quest counter module and a counter that still reads its marker prefix", function()
			local config: Counter.Config = { markerPrefix = "Quest_", completedStatus = "done", labelFormat = "%d/%d" }
			local counter = Counter.counter(config)
			expect(frozen(Counter)):toBe(true)
			expect(frozen(counter)):toBe(true)
			expect(frozen(config)):toBe(false)
			expect(counter.MARKER_PREFIX):toBe("Quest_")
			expect(counter.questIdFromMarkerName("Quest_a")):toBe("a")
		end)

		it("freezes the quest index module and an index without freezing the supplied catalog", function()
			local catalog = objectives()
			local config: Index.Config = { catalog = catalog, quests = {} }
			expect(frozen(Index)):toBe(true)
			expect(frozen(Index.index(config))):toBe(true)
			expect(frozen(config)):toBe(false)
			expect(frozen(catalog)):toBe(false)
			expect(frozen(config.quests)):toBe(false)
		end)

		it("freezes the quest lifecycle module and a lifecycle that returns the caller's unfrozen catalog", function()
			local catalog = objectives()
			local config: Lifecycle.Config = {
				catalog = catalog,
				targetFields = { "enemy" },
				eventField = "eventKind",
				targetsField = "eventTargets",
				bespokeFields = { "script" },
				stillnessKinds = {},
			}
			local lifecycle = Lifecycle.lifecycle(config)
			expect(frozen(Lifecycle)):toBe(true)
			expect(frozen(lifecycle)):toBe(true)
			expect(lifecycle.catalog):toBe(catalog)
			expect(frozen(catalog)):toBe(false)
			expect(frozen(config)):toBe(false)
		end)

		it("freezes the equipment queue module and a queue without freezing its dependencies", function()
			local dependencies: EquipmentQueue.Deps<string, string> = {
				spawn = function(run: () -> ())
					run()
				end,
				active = function(): boolean
					return true
				end,
				current = function(_player: string, _character: string): boolean
					return true
				end,
				perform = function(_player: string, _character: string, _fence: () -> boolean) end,
				warn = function(_message: string) end,
			}
			local queue = EquipmentQueue.create(dependencies)
			expect(frozen(EquipmentQueue)):toBe(true)
			expect(frozen(queue)):toBe(true)
			expect(frozen(dependencies)):toBe(false)
			queue.request("player", "character")
			expect(queue.generation("player")):toBe(1)
		end)

		it("freezes a started movement authority, its stop receipt and a refusal", function()
			local dependencies = movement(true)
			local authority = MovementIntake.start(dependencies)
			assert(authority.phase == "movement_authority_started")
			expect(frozen(MovementIntake)):toBe(true)
			expect(frozen(authority)):toBe(true)
			expect(frozen(authority.stop())):toBe(true)
			expect(frozen(MovementIntake.start(movement(false)))):toBe(true)
			expect(frozen(dependencies)):toBe(false)
			expect(frozen(dependencies.remote)):toBe(false)
		end)

		it("freezes a cue mixer without freezing its catalog", function()
			local catalog: CueMixer.CueSource = {
				specFor = function(_cueId: string): CueMixer.MixSpec?
					return nil
				end,
				duck = function(): CueMixer.DuckSpec
					return { bedGain = 1, voiceBedGain = 1, families = {} }
				end,
			}
			local mixer = CueMixer.new(catalog, function(): number
				return 0
			end)
			expect(frozen(mixer)):toBe(true)
			expect(frozen(catalog)):toBe(false)
			expect(mixer:admit("absent")):toBe(false)
		end)

		it(
			"freezes a nameplate model, screen, sight cache and pass gate without freezing their configuration",
			function()
				local modelConfig: Nameplates.ModelConfig = {
					tones = {
						npc = {
							widthPx = 160,
							heightPx = 52,
							nameTextSizePx = 20,
							minimumTextHeightPx = 16,
							maxDistance = 40,
						},
					},
					healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
				}
				local screenConfig: Nameplates.ScreenConfig =
					{ maximum = 8, farDistance = 20, farCount = 2, focusPriority = 2, defaultPriority = 0 }
				expect(frozen(Nameplates.model(modelConfig))):toBe(true)
				expect(frozen(Nameplates.screen(screenConfig))):toBe(true)
				expect(frozen(Nameplates.sightCache())):toBe(true)
				expect(frozen(Nameplates.passGate())):toBe(true)
				expect(frozen(modelConfig)):toBe(false)
				expect(frozen(modelConfig.tones)):toBe(false)
				expect(frozen(screenConfig)):toBe(false)
			end
		)

		it("freezes a non-player motion projection and movement rule set", function()
			local tuning = { epsilon = 1e-4, facingEpsilon = 0.01, minimumDt = 0.001 }
			expect(frozen(NpcMotion.projection(tuning))):toBe(true)
			expect(frozen(NpcMotion.movement(1e-6))):toBe(true)
			expect(frozen(tuning)):toBe(false)
		end)

		it("freezes a screen label placer and a thumbstick without freezing their options", function()
			local tuning = { maximum = 8, farDistance = 20, farCount = 2, focusPriority = 2, defaultPriority = 0 }
			local options = { radiusPx = 10, deadZone = 1, zoneWidth = 1, zoneHeight = 1 }
			expect(frozen(ScreenLabels.create(tuning))):toBe(true)
			expect(frozen(Thumbstick.create(options))):toBe(true)
			expect(frozen(tuning)):toBe(false)
			expect(frozen(options)):toBe(false)
		end)

		it("keeps the remote admission module, coordinator, lane and invoker frozen", function()
			local admission = RemoteAdmission.new({
				clock = function(): number
					return 0
				end,
				keyFor = function(player: string): string
					return player
				end,
				budget = function(_name: string): { capacity: number, refillPerSec: number }
					return { capacity = 1, refillPerSec = 1 }
				end,
				payload = { bounds = { maxArguments = 1, maxEntries = 1, maxDepth = 1, maxString = 8, maxKey = 8 } },
				connect = function(_event: string, _callback: (string, ...unknown) -> ()): () -> ()
					return release
				end,
				own = function(_release: () -> ()) end,
				notify = function(_name: string, _player: string, _reason: string) end,
			})
			expect(frozen(RemoteAdmission)):toBe(true)
			expect(frozen(admission)):toBe(true)
			expect(frozen(admission.lane("lane", nil))):toBe(true)
			expect(frozen(admission.serveInvoke("invoke", function(_player: string): nil
				return nil
			end, nil))):toBe(true)
		end)

		it("keeps the input profile module, profile set, device list and sessions frozen", function()
			local profiles: { [string]: InputProfile.Profile } = {}
			local input = InputProfile.create(profiles, { mounted = "mounted", refused = "refused" })
			expect(frozen(InputProfile)):toBe(true)
			expect(frozen(input)):toBe(true)
			expect(frozen(input.DEVICES)):toBe(true)
			expect(frozen(input.start({ profile = "absent" }))):toBe(true)
			expect(frozen(profiles)):toBe(false)
		end)
	end)
end
