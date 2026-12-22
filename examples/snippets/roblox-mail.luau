--!strict

local Mail = require("@play/src/roblox/mail")
local Mailbox = require("@play/src/core/mail/mailbox")
local Transfer = require("@play/src/roblox/profile-transfer")

type Profile = {
	character: string,
	coin: number,
	bag: Mailbox.Inventory,
	pending: { [string]: Mail.Pointer },
	recorded: { [string]: boolean },
}
type Surface = { [number]: Profile }

local profiles: Surface = {
	[1] = { character = "character-1", coin = 20, bag = { ore = 3 }, pending = {}, recorded = {} },
	[2] = { character = "character-2", coin = 10, bag = {}, pending = {}, recorded = {} },
}
local contexts: { [number]: Mail.Context } = {}
for id, profile in profiles do
	contexts[id] = {
		userId = id,
		characterId = profile.character,
		key = "profile:" .. id,
		sessionId = "session:" .. id,
		acquisitionId = "acquisition:" .. id,
		leaseRevision = 1,
	}
end
local envelopes: { [string]: Mail.Envelope } = {}
local now = 100

local core = Mailbox.mailbox({
	maxItems = 2,
	maxCount = 10,
	maxCoin = 100,
	maxUserId = 100,
	maxTimestamp = 10000,
	maxTtl = 100,
	itemIdLimit = 16,
	requestIdLimit = 16,
	characterIdLimit = 16,
	maxPointers = 4,
	readAccount = function(profile: Profile): unknown
		return { coin = profile.coin, inventory = profile.bag }
	end,
	writeAccount = function(profile: Profile, account: Mailbox.Account): Profile
		local updated = table.clone(profile)
		updated.coin, updated.bag = account.coin, account.inventory
		return updated
	end,
	capacity = function(_profile: Profile): number
		return 3
	end,
	entries = function(bag: Mailbox.Inventory): number
		local count = 0
		for _ in bag do
			count += 1
		end
		return count
	end,
})
local config: Mail.Config<Profile, Surface> = {
	core = core,
	identity = function(value: unknown): unknown
		return value
	end,
	profileFor = function(surface: Surface, resolve: (number) -> Mail.Context?, id: number): (Profile?, Mail.Context?)
		local context = resolve(id)
		return if context ~= nil then surface[id] else nil, context
	end,
	commit = function(
		surface: Surface,
		context: Mail.Context,
		id: string,
		effect: Mail.Effect<Profile>
	): Transfer.Result
		local profile = surface[context.userId]
		if profile.recorded[id] then
			return { ok = true, outcome = "replayed" }
		end
		local updated, reason = effect(profile)
		if updated == nil then
			return { ok = false, outcome = "rejected", reason = reason }
		end
		updated = table.clone(updated)
		updated.recorded = table.clone(updated.recorded)
		updated.recorded[id] = true
		surface[context.userId] = updated
		return { ok = true, outcome = "committed" }
	end,
	update = function(surface: Surface, context: Mail.Context, apply: (Profile) -> Profile)
		surface[context.userId] = apply(surface[context.userId])
	end,
	characterId = function(profile: Profile): string?
		return profile.character
	end,
	pointers = function(profile: Profile): { [string]: Mail.Pointer }?
		return profile.pending
	end,
	withPointers = function(profile: Profile, pending: { [string]: Mail.Pointer }): Profile
		local updated = table.clone(profile)
		updated.pending = pending
		return updated
	end,
	envelopeKey = function(id: string): string
		return "envelope:" .. id
	end,
	transactionId = function(id: string, phase: string): string
		return id .. ":" .. phase
	end,
	senderId = function(id: string): number?
		return tonumber(string.match(id, "^(%d+):"))
	end,
	maxUserId = 100,
	maxPointers = 4,
	maxTtlSec = 100,
	idLimit = 32,
	rateWindowSec = 10,
	rateLimit = 20,
}
local dependencies: Mail.Dependencies<Profile, Surface> = {
	profiles = profiles,
	envelopes = {
		getOutcome = function(key: string): Mail.Outcome
			return { ok = true, value = envelopes[key] }
		end,
		updateOutcome = function(key: string, apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
			local envelope = apply(envelopes[key])
			if envelope == nil then
				return { ok = false, value = nil }
			end
			envelopes[key] = envelope
			return { ok = true, value = envelope }
		end,
	},
	contextFor = function(id: number): Mail.Context?
		return contexts[id]
	end,
	resolveRecipient = function(id: number, _character: unknown, _sender: number): unknown
		return profiles[id] ~= nil
	end,
	tradeable = function(_id: number, _profile: Profile, item: string, _count: number): boolean
		return item ~= "bound"
	end,
	allowed = function(_sender: number, _recipient: number): boolean
		return true
	end,
	reserveInbox = function(_id: number, _key: string, _envelope: Mail.Envelope): (boolean, string?)
		return true, nil
	end,
	releaseInbox = function(_id: number, _key: string, _envelope: Mail.Envelope): boolean
		return true
	end,
	clock = function(): number
		return now
	end,
	ttlSec = 50,
	requireSessions = true,
}

local mail = assert(Mail.configure(config).create(dependencies))
local sent = mail.send(1, {
	requestId = "gift",
	recipientId = 2,
	recipientCharacterId = "character-2",
	attachments = { coin = 5, items = { { itemId = "ore", count = 2 } } },
})
assert(sent.ok and profiles[1].coin == 15 and profiles[1].bag.ore == 1)
local claimed = mail.claim(2, "1:gift")
assert(claimed.ok and profiles[2].coin == 15 and profiles[2].bag.ore == 2)
assert(not mail.claim(2, "1:gift").ok)

assert(mail.recover("1:gift").ok)
assert(next(profiles[1].pending) == nil and next(profiles[2].pending) == nil)
assert(envelopes["envelope:1:gift"] ~= nil)
local bound = mail.send(1, {
	requestId = "keepsake",
	recipientId = 2,
	recipientCharacterId = "character-2",
	attachments = { coin = 0, items = { { itemId = "bound", count = 1 } } },
})
assert(not bound.ok and profiles[1].coin == 15)
local unbound, reason = Mail.configure(config).create(nil)
assert(unbound == nil and reason ~= nil)
