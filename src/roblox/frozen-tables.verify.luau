--!strict

local Bdd = require("@verify/src/bdd")
local Catalog = require("../core/events/catalog")
local Counter = require("../core/quest/counter")
local CueMixer = require("./cue-mixer")
local EquipmentQueue = require("./equipment-queue")
local Exchange = require("../core/trade/exchange")
local Index = require("../core/quest/index")
local Levels = require("../core/progression/levels")
local Lifecycle = require("../core/quest/lifecycle")
local Mailbox = require("../core/mail/mailbox")
local MovementIntake = require("./movement-intake")
local Nameplates = require("./nameplates")
local NpcMotion = require("./npc-motion")
local Objectives = require("../core/quest/objectives")
local Recipes = require("../core/craft/recipes")
local Schedule = require("../core/events/schedule")
local ScreenLabels = require("./screen-labels")
local Spec = require("../../tools/fixtures/spec")
local Stacks = require("../core/inventory/stacks")
local Thumbstick = require("./thumbstick")
local Vault = require("../core/bank/vault")
local Verify = require("@verify/src/core")
local Walk = require("@verify/src/checks/walk")
local Watch = require("../core/events/watch")

type Profile = { coin: number, inventory: { [string]: number } }
type Point = MovementIntake.Point

local INTERNAL =
	{ "core/internal/read", "core/internal/receipts", "core/internal/shape", "roblox/internal/social-views" }
local modules: { [string]: unknown } = {}
for _, file in Walk.paths("src", { ".luau" }) do
	local name = string.gsub(string.sub(file, 5, -6), "/init$", "")
	local listed = string.find(name, "/internal/", 1, true) == nil or table.find(INTERNAL, name) ~= nil
	if listed and string.match(name, "%.verify$") == nil then
		local loaded, module = pcall(require, "../" .. name)
		assert(loaded, tostring(module))
		modules[name] = module
	end
end

local function noop() end

local function objectives(): Objectives.Catalog
	return table.clone(Objectives.catalog({
		order = { "defeat" },
		kinds = { defeat = { event = "defeated", required = { "enemy" } } },
	}))
end

local function movement(connects: boolean): MovementIntake.Dependencies<string, string>
	return {
		clock = Spec.always(0),
		registerClose = Spec.always(noop),
		remote = {
			connect = function(_receive: (boolean, string, unknown) -> ()): () -> ()
				assert(connects, "remote unavailable")
				return noop
			end,
			acknowledge = noop,
		},
		step = { connect = Spec.always(noop) },
		players = {
			validatePlayer = Spec.always(false),
			isPresent = Spec.always(false),
			identity = Spec.always(1),
			currentBody = Spec.none,
		},
		normalize = Spec.none,
		control = { apply = Spec.always(true), restore = Spec.always(true) },
		snapshot = {
			state = Spec.none,
			reset = noop,
			move = Spec.always(true),
			observe = Spec.none,
			setPlayerSnapshot = Spec.always(true),
			travelRevision = Spec.always(0),
		},
		mark = noop,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function freezes(frozen: { unknown }, unfrozen: { unknown }?)
		for _, value in frozen do
			expect(type(value) == "table" and table.isfrozen(value)):toBe(true)
		end
		for _, value in unfrozen or {} do
			expect(type(value) == "table" and table.isfrozen(value)):toBe(false)
		end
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
				permanent = Spec.always(false),
				fits = Spec.always(true),
				transfer = function(profile: Profile, _request: Vault.Request): Profile
					return profile
				end,
			}
			freezes({ Vault, Vault.vault(config) }, { config })
		end)

		it("freezes the craft recipes module and a recipe catalog", function()
			local config: Recipes.Config = { sources = { ore = true }, rungs = {} }
			freezes({ Recipes, Recipes.catalog(config) }, { config })
		end)

		it("freezes the events catalog module and a catalog", function()
			local config: Catalog.Config = { schemaVersion = 1, contentKeys = { "spawns" } }
			freezes({ Catalog, Catalog.catalog(config) }, { config })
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
			freezes({ Schedule, Schedule.schedule(config) }, { config, config.catalog })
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
			freezes({ Watch, Watch.watch(config) }, { config })
		end)

		it("freezes the inventory stacks module and a stack rule set", function()
			local config: Stacks.Config = { maxStack = 10, baseCapacity = 4, permanentItems = {}, bagBonus = {} }
			freezes({ Stacks, Stacks.stacks(config) }, { config })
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
				capacity = Spec.always(4),
				entries = Spec.always(0),
			}
			freezes({ Mailbox, Mailbox.mailbox(config) }, { config })
		end)

		it("freezes the trade exchange module and an exchange", function()
			local config: Exchange.Config =
				{ maxItems = 2, maxCount = 10, maxCoin = 100, maxUserId = 1000, maxRevision = 8, idLimit = 8 }
			freezes({ Exchange, Exchange.exchange(config) }, { config })
		end)

		it("freezes the progression levels module and a level rule set without freezing the curve", function()
			local curve =
				{ id = "curve", maxLevel = 2, rows = { { level = 1, totalXp = 0 }, { level = 2, totalXp = 10 } } }
			local config: Levels.Config = { curve = curve, curveId = "curve", maxLevel = 2 }
			freezes({ Levels, Levels.levels(config) }, { config, curve, curve.rows })
		end)

		it("freezes the quest counter module and a counter that still reads its marker prefix", function()
			local config: Counter.Config = { markerPrefix = "Quest_", completedStatus = "done", labelFormat = "%d/%d" }
			local counter = Counter.counter(config)
			freezes({ Counter, counter }, { config })
			expect(counter.MARKER_PREFIX):toBe("Quest_")
			expect(counter.questIdFromMarkerName("Quest_a")):toBe("a")
		end)

		it("freezes the quest index module and an index without freezing the supplied catalog", function()
			local catalog = objectives()
			local config: Index.Config = { catalog = catalog, quests = {} }
			freezes({ Index, Index.index(config) }, { config, catalog, config.quests })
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
			expect(lifecycle.catalog):toBe(catalog)
			freezes({ Lifecycle, lifecycle }, { catalog, config })
		end)

		it("freezes the equipment queue module and a queue without freezing its dependencies", function()
			local dependencies: EquipmentQueue.Deps<string, string> = {
				spawn = function(run: () -> ())
					run()
				end,
				active = Spec.always(true),
				current = Spec.always(true),
				perform = noop,
				warn = noop,
			}
			local queue = EquipmentQueue.create(dependencies)
			freezes({ EquipmentQueue, queue }, { dependencies })
			queue.request("player", "character")
			expect(queue.generation("player")):toBe(1)
		end)

		it("freezes a started movement authority, its stop receipt and a refusal", function()
			local dependencies = movement(true)
			local authority = MovementIntake.start(dependencies)
			assert(authority.phase == "movement_authority_started")
			freezes(
				{ MovementIntake, authority, authority.stop(), MovementIntake.start(movement(false)) },
				{ dependencies, dependencies.remote }
			)
		end)

		it("freezes a cue mixer without freezing its catalog", function()
			local catalog: CueMixer.CueSource = {
				specFor = Spec.none,
				duck = function(): CueMixer.DuckSpec
					return { bedGain = 1, voiceBedGain = 1, families = {} }
				end,
			}
			local mixer = CueMixer.new(catalog, Spec.always(0))
			freezes({ mixer }, { catalog })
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
				freezes({
					Nameplates.model(modelConfig),
					Nameplates.screen(screenConfig),
					Nameplates.sightCache(),
					Nameplates.passGate(),
				}, { modelConfig, modelConfig.tones, screenConfig })
			end
		)

		it("freezes a non-player motion projection and movement rule set", function()
			local tuning = { epsilon = 1e-4, facingEpsilon = 0.01, minimumDt = 0.001 }
			freezes({ NpcMotion.projection(tuning), NpcMotion.movement(1e-6) }, { tuning })
		end)

		it("freezes a screen label placer and a thumbstick without freezing their options", function()
			local tuning = { maximum = 8, farDistance = 20, farCount = 2, focusPriority = 2, defaultPriority = 0 }
			local options = { radiusPx = 10, deadZone = 1, zoneWidth = 1, zoneHeight = 1 }
			freezes({ ScreenLabels.create(tuning), Thumbstick.create(options) }, { tuning, options })
		end)
	end)
end
