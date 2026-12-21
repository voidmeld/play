--!strict

local Mail = require("@play/src/core/mail")

type Profile = { balance: number, goods: { [unknown]: unknown }, slots: number }

local config: Mail.MailboxConfig<Profile> = {
	maxItems = 8,
	maxCount = 100,
	maxCoin = 1000000,
	maxUserId = 9007199254740991,
	maxTimestamp = 10000000000000,
	maxTtl = 86400,
	itemIdLimit = 64,
	requestIdLimit = 40,
	characterIdLimit = 64,
	maxPointers = 40,
	readAccount = function(profile: Profile): unknown
		return { coin = profile.balance, inventory = profile.goods }
	end,
	writeAccount = function(profile: Profile, account: Mail.MailboxAccount): Profile
		return { balance = account.coin, goods = account.inventory, slots = profile.slots }
	end,
	capacity = function(profile: Profile): number
		return profile.slots
	end,
	entries = function(inventory: Mail.MailboxInventory): number
		local count = 0
		for _ in inventory do
			count += 1
		end
		return count
	end,
}
local sender: Profile = { balance = 7, goods = { copper_ore = 3 }, slots = 4 }
local recipient: Profile = { balance = 0, goods = {}, slots = 4 }

local mailbox = Mail.mailbox.mailbox(config)
local mailId = assert(mailbox.id(11, "send-1"))
local parcel = { coin = 5, items = { { itemId = "copper_ore", count = 2 } } }
local prepared = assert(mailbox.prepare(mailId, 11, 20, parcel, 100, 60))
local escrowed = assert(mailbox.debit(sender, prepared.attachments))
local sent = assert(mailbox.advance(prepared, "dispatch"))
local claiming = assert(mailbox.advance(sent, "claim"))
local received = assert(mailbox.credit(recipient, claiming.attachments))
local claimed = assert(mailbox.advance(claiming, "deliver"))
assert(claimed.phase == "claimed" and mailbox.advance(claimed, "claim") == nil)
assert(escrowed.balance == 2 and escrowed.goods.copper_ore == 1)
assert(received.balance == 5 and received.goods.copper_ore == 2)

assert(mailId == "11:send-1" and prepared.phase == "prepared" and prepared.expiresAt == 160)
assert(sender.balance == 7 and sender.goods.copper_ore == 3 and recipient.balance == 0)
assert(sent.phase == "in_transit" and claiming.phase == "claiming")
assert(mailbox.advance(claiming, "return") == nil)
assert(select(2, mailbox.debit(recipient, prepared.attachments)) == "coin_insufficient")
assert(mailbox.prepare(mailId, 11, 11, parcel, 100, 60) == nil)
local read = assert(mailbox.read(claimed))
assert(read ~= claimed and mailbox.sameRequest(read, prepared))
