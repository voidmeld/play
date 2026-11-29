--!strict

local Bdd = require("@verify/src/bdd")
local Panel = require("./social-panel")
local Verify = require("@verify/src/core")

local function content(): Panel.Content
	return {
		text = {
			["guild.north"] = "North Watch",
			["pursuit.roam"] = "Roaming",
			["pursuit.delve"] = "Delving",
			["pace.calm"] = "Calm",
			["pace.keen"] = "Keen",
			["welcome.all"] = "Everyone",
			coin_insufficient = "Not enough coin.",
		},
		coin = function(value: number): string
			return tostring(value) .. "c"
		end,
		purse = function(value: number): string
			return "Purse · " .. tostring(value) .. "c"
		end,
		guildNames = { "north" },
		creed = {
			pursuits = { "roam", "delve" },
			paces = { "calm", "keen" },
			welcomes = { "all" },
			default = { pursuits = { "roam" }, pace = "calm", welcome = "all" },
		},
		itemFilters = { rarity = { "", "common", "rare" }, price = { 0, 50 } },
	}
end

local function state(pane: string, review: Panel.Review?): Panel.State
	return {
		pane = pane,
		chatScope = "local",
		mailDraft = { count = 1, coin = 0 },
		mailOpen = false,
		marketDrafts = {},
		noteRecipientId = false,
		bankCategory = "all",
		bankOpen = true,
		selectedMail = "",
		selectedBank = "",
		selectedTrade = "",
		review = review,
	}
end

local function host(sent: { Panel.Intent }, reviews: { Panel.Review | false }): Panel.Host
	local function none() end
	return {
		send = function(intent: Panel.Intent)
			table.insert(sent, intent)
		end,
		review = function(review: Panel.Review?)
			local entry: Panel.Review | false = review or false
			table.insert(reviews, entry)
		end,
		selectMail = none,
		selectBank = none,
		selectTrade = none,
		selectNoteRecipient = none,
		bankCategory = none,
		toggleBank = none,
		toggleMail = none,
		mailDraft = none,
		mailFocus = none,
		marketDraft = none,
		chatScope = none,
		muted = function(_userId: number): boolean
			return false
		end,
		toggleMute = none,
		block = none,
	}
end

local function keys(rows: { Panel.Row }): { string }
	local result: { string } = {}
	for _, row in rows do
		table.insert(result, row.key)
	end
	return result
end

local function find(rows: { Panel.Row }, key: string): Panel.Row
	for _, row in rows do
		if row.key == key then
			return row
		end
	end
	error("missing row " .. key)
end

local function partyProjection(leaderUserId: number, count: number): Panel.Projection
	local members = {}
	for index = 1, count do
		table.insert(members, {
			userId = index,
			displayName = "Member " .. index,
			leader = index == leaderUserId,
			present = true,
			canPromote = index ~= 1,
			canRemove = index ~= 1,
		})
	end
	return {
		party = {
			partyId = "p",
			viewerUserId = 1,
			leaderUserId = leaderUserId,
			members = members,
			leaderTransfer = false,
		},
		candidates = {},
		rallies = {},
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("social panel rows", function()
		it("puts leaving before the roster and lets a leader leave a continuing group before disbanding", function()
			local function partyKeys(leaderUserId: number, count: number): { string }
				return keys(Panel.rows({
					projection = partyProjection(leaderUserId, count),
					state = state("party"),
					host = host({}, {}),
					content = content(),
				}))
			end
			local member = partyKeys(2, 4)
			expect((table.find(member, "Leave") or 99) < (table.find(member, "Member_1") or 0)):toBe(true)
			expect(table.find(member, "Disband")):toBe(nil)
			local leader = partyKeys(1, 4)
			expect((table.find(leader, "Leave") or 99) < (table.find(leader, "Disband") or 0)):toBe(true)
			expect((table.find(leader, "Disband") or 99) < (table.find(leader, "Member_1") or 0)):toBe(true)
			local pair = partyKeys(1, 2)
			expect(table.find(pair, "Leave")):toBe(nil)
			expect(table.find(pair, "Disband") ~= nil):toBe(true)
		end)

		it("builds the wire intent for each choice and shows the consumer's refusal text", function()
			local sent: { Panel.Intent } = {}
			local projection = partyProjection(1, 3)
			local rows = Panel.rows({
				projection = {
					party = projection.party,
					candidates = { { userId = 9, displayName = "Wren", source = "nearby" } },
					rallies = {},
					refusalId = "coin_insufficient",
				},
				state = state("party"),
				host = host(sent, {}),
				content = content(),
			})
			expect(find(rows, "Refusal").text):toBe("Not enough coin.")
			assert(find(rows, "Remove_2").activated)()
			assert(find(rows, "Invite_9").activated)()
			expect(sent):toEqual({
				{ kind = "party_remove", targetUserId = 2 },
				{ kind = "party_invite", targetUserId = 9 },
			})
		end)

		it("asks for a review before a guild bank deposit and commits only on confirm", function()
			local sent: { Panel.Intent } = {}
			local reviews: { Panel.Review | false } = {}
			local projection: Panel.Projection = {
				purse = 345,
				guildBank = {
					available = true,
					role = "member",
					dailyLimit = 20,
					materials = { { materialId = "ore", label = "Iron Ore", stock = 5, held = 3 } },
					log = {},
				},
			}
			local rows = Panel.rows({
				projection = projection,
				state = state("guild"),
				host = host(sent, reviews),
				content = content(),
			})
			assert(find(rows, "GuildBankDeposit_ore").activated)()
			expect(#sent):toBe(0)
			local review = reviews[1]
			assert(review)
			expect(review.confirm):toBe("Deposit")
			expect(review.lines):toEqual({ "Depositing · 1 Iron Ore", "To · the guild bank" })
			local pending = Panel.rows({
				projection = projection,
				state = state("guild", review),
				host = host(sent, reviews),
				content = content(),
			})
			expect(table.concat(keys(pending), ",")):toBe(
				"ReviewHeading,ReviewPurse,ReviewLine_1,ReviewLine_2,ReviewConfirm,ReviewBack"
			)
			expect(pending[2].text):toBe("Purse · 345c")
			assert(find(pending, "ReviewConfirm").activated)()
			expect(reviews[2]):toBe(false)
			expect(sent):toEqual({ { kind = "guild_bank_deposit", materialId = "ore", count = 1 } })
		end)

		it("shows occupied bank stacks and their capacity without reserving unused slots", function()
			local rows = Panel.rows({
				projection = {
					personalBank = {
						bankerId = "keeper",
						bankerLabel = "Bank keeper",
						available = true,
						items = {
							{ itemId = "ore", label = "Iron ore", category = "materials", stored = 12, carried = 0 },
						},
						slotsUsed = 1,
						slotCap = 24,
						requestId = "r",
						pending = false,
						reply = false,
					},
				},
				state = state("bank"),
				host = host({}, {}),
				content = content(),
			})
			expect(find(rows, "PersonalBankHeading").text):toBe("Bank keeper · 1/24 slots")
			local stacks = 0
			for _, row in rows do
				for _, slot in row.slots or {} do
					expect(slot.itemId):toBe("ore")
					stacks += 1
				end
			end
			expect(stacks):toBe(1)
		end)

		it("lets a consumer append its own sections before panes are chosen", function()
			local chosen = Panel.rows({
				projection = {},
				state = state("chapter"),
				host = host({}, {}),
				content = (function()
					local custom = content()
					custom.extend = function(build: Panel.Builder)
						build.section("chapter")
						build.label("Season", build.say("Season", "Tier %d", 3))
					end
					return custom
				end)(),
			})
			expect(table.concat(keys(chosen), ",")):toBe("Season")
			expect(chosen[1].text):toBe("Tier 3")
		end)
	end)

	describe("social panel helpers", function()
		local cora = { userId = 103, displayName = "Cora", source = "recent" }
		local bryn = { userId = 102, displayName = "Bryn", source = "nearby" }
		it("offers group invitations only to a leader and never to current members", function()
			expect(Panel.inviteable({ party = false, candidates = { bryn, cora } })):toEqual({ bryn, cora })
			local led = partyProjection(1, 2)
			local member = { userId = 2, displayName = "Member 2", source = "nearby" }
			expect(Panel.inviteable({ party = led.party, candidates = { member, cora } })):toEqual({ cora })
			expect(Panel.inviteable({ party = partyProjection(2, 2).party, candidates = { cora } })):toBeNil()
		end)

		it("offers guild invitations only to a steward and never to current members", function()
			local function fellowship(isSteward: boolean): Panel.Projection
				return {
					candidates = { bryn, cora },
					fellowship = {
						fellowshipId = "f",
						nameId = "north",
						realmId = "r",
						home = { slotId = "s", label = false },
						foundedAtSec = 0,
						stewardUserId = 101,
						viewerUserId = 101,
						isSteward = isSteward,
						isOfficer = false,
						creed = false,
						canSetCreed = isSteward,
						canClaim = false,
						audit = {},
						revision = 1,
						members = {},
					},
				}
			end
			expect(Panel.guildInviteable({ candidates = { cora }, fellowship = false })):toBeNil()
			expect(Panel.guildInviteable(fellowship(false))):toBeNil()
			expect(Panel.guildInviteable(fellowship(true))):toEqual({ bryn, cora })
		end)

		it("displays a guild with no creed and lets its steward make the first edit", function()
			local labels = content()
			expect(Panel.creedText(labels, false)):toBe("No creed set")
			local first = Panel.creedNext(labels, false, "delve")
			expect(Panel.creedText(labels, first)):toBe("Roaming, Delving · Calm · Everyone")
			local changed = Panel.creedNext(labels, first, "pace")
			expect(Panel.creedText(labels, changed)):toBe("Roaming, Delving · Keen · Everyone")
			expect(first.pace):toBe("calm")
		end)

		it("offers note phrases only after a known recipient is chosen and while notes are shown", function()
			local function projection(available: boolean, hidden: boolean): Panel.Projection
				return {
					notes = {
						available = available,
						hidden = hidden,
						loaded = true,
						notes = {},
						phrases = { { id = "need_help", text = "Need help" } },
					},
					noteRecipients = {
						{ userId = 102, displayName = "Bryn", source = "guild" },
						{ userId = 103, displayName = "Cora", source = "nearby" },
					},
				}
			end
			expect(#Panel.noteComposer(projection(true, false), 102).phrases):toBe(1)
			expect(#Panel.noteComposer(projection(true, false), false).phrases):toBe(0)
			expect(#Panel.noteComposer(projection(true, false), 999).phrases):toBe(0)
			expect(#Panel.noteComposer(projection(false, false), 102).phrases):toBe(0)
			expect(#Panel.noteComposer(projection(true, true), 102).phrases):toBe(0)
		end)

		it("dates a founding in UTC", function()
			expect(Panel.founded(0)):toBe("Jan 1, 1970")
			expect(Panel.founded(1790467200)):toBe("Sep 27, 2026")
			expect(Panel.founded(951782400)):toBe("Feb 29, 2000")
			expect(Panel.founded(-1)):toBeNil()
		end)

		it("prices market bundles, drafts and searches within visible supply and market bounds", function()
			local listings = { { count = 2, unitPrice = 8 }, { count = 5, unitPrice = 11 } }
			expect(Panel.marketOffer(listings, 1)):toEqual({ quantity = 1, ceilingUnitPrice = 8, maxCoin = 8 })
			expect(Panel.marketOffer(listings, 5)):toEqual({ quantity = 5, ceilingUnitPrice = 11, maxCoin = 55 })
			expect(Panel.marketOffer(listings, 8)):toBeNil()
			local market = { maxQuantity = 20, maxUnitPrice = 999 }
			local material = { held = 6, listings = listings }
			expect(Panel.marketDraft(material, nil, market)):toEqual({ count = 1, price = 8, canList = true })
			expect(Panel.marketDraft(material, { count = 50, price = 5000 }, market)):toEqual({
				count = 6,
				price = 999,
				canList = true,
			})
			expect(Panel.marketDraft({ held = 0, listings = {} }, nil, market).canList):toBe(false)
			local row = { count = 5, unitPrice = 8, own = false }
			expect(Panel.marketSearchOffer(row, 5, 40)):toEqual({ quantity = 5, ceilingUnitPrice = 8, maxCoin = 40 })
			expect(Panel.marketSearchOffer(row, 5, 39)):toBeNil()
			expect(Panel.marketSearchOffer({ count = 5, unitPrice = 8, own = true }, 1, 100)):toBeNil()
			local search = { materialId = "b", ceilingUnitPrice = 20 }
			expect(Panel.marketSearchNext(search, { "a", "b" }, 20, "material")):toEqual({
				materialId = "",
				ceilingUnitPrice = 20,
			})
			expect(Panel.marketSearchNext(search, { "a", "b" }, 20, "ceiling").ceilingUnitPrice):toBe(0)
			expect(
				Panel.marketSearchNext({ materialId = "a", ceilingUnitPrice = 5 }, { "a", "b" }, 20, "ceiling").ceilingUnitPrice
			):toBe(10)
		end)

		it("cycles item filters through the consumer's choices and pages within the total", function()
			local labels = content()
			local rare = Panel.itemFilterNext(labels, { rarity = "common", page = 2 }, "rarity")
			expect(rare):toEqual({ rarity = "rare" })
			expect(Panel.itemFilterNext(labels, rare, "rarity").rarity):toBeNil()
			expect(Panel.itemFilterLabel(labels, {}, "rarity")):toBe("Any rarity")
			expect(Panel.itemFilterLabel(labels, { ceilingUnitPrice = 50 }, "price")):toBe("At most 50c")
			expect(Panel.itemFilterPage({}, 1, 45, 20)):toEqual({ page = 2 })
			expect(Panel.itemFilterPage({ page = 2 }, -1, 45, 20)):toEqual({})
			expect(Panel.itemFilterPage({ page = 3 }, 1, 45, 20)):toBeNil()
		end)
	end)
end
