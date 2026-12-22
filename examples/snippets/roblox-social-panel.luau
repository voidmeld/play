--!strict

local Panel = require("@play/src/roblox/social-panel")

local sent: { Panel.Intent } = {}
local function none() end
local host: Panel.Host = {
	send = function(intent: Panel.Intent)
		table.insert(sent, intent)
	end,
	review = none,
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
local content: Panel.Content = {
	text = { coin_insufficient = "Not enough coin." },
	coin = function(value: number): string
		return value .. "c"
	end,
	purse = function(value: number): string
		return "Purse " .. value .. "c"
	end,
	guildNames = { "group_a" },
	creed = {
		pursuits = { "questing" },
		paces = { "steady" },
		welcomes = { "all_levels" },
		default = { pursuits = { "questing" }, pace = "steady", welcome = "all_levels" },
	},
	itemFilters = {},
}
local state: Panel.State = {
	pane = "party",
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
}
local function member(userId: number)
	return {
		userId = userId,
		displayName = "player-" .. userId,
		leader = userId == 1,
		present = true,
		canPromote = userId ~= 1,
		canRemove = userId ~= 1,
	}
end
local projection: Panel.Projection = {
	party = {
		partyId = "party-1",
		viewerUserId = 1,
		leaderUserId = 1,
		members = { member(1), member(2), member(3) },
		leaderTransfer = false,
	},
	candidates = { { userId = 9, displayName = "player-9", source = "nearby" } },
	rallies = {},
	refusalId = "coin_insufficient",
}
local function find(rows: { Panel.Row }, key: string): Panel.Row
	for _, row in rows do
		if row.key == key then
			return row
		end
	end
	error("row_missing:" .. key)
end

local rows = Panel.rows({
	projection = projection,
	state = state,
	host = host,
	content = content,
})
local refusal = find(rows, "Refusal").text
local invite = assert(find(rows, "Invite_9").activated)
local remove = assert(find(rows, "Remove_2").activated)
invite()
remove()

assert(refusal == "Not enough coin." and #sent == 2)
local first, second = sent[1], sent[2]
assert(first.kind == "party_invite" and first.targetUserId == 9)
assert(second.kind == "party_remove" and second.targetUserId == 2)
assert(find(rows, "Leave").kind == "button" and find(rows, "Member_1").text ~= "")
local inviteable = assert(Panel.inviteable(projection))
assert(#inviteable == 1 and inviteable[1].userId == 9)
