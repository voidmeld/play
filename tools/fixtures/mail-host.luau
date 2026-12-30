--!strict

local Mail = require("../../src/roblox/mail")
local Mailbox = require("../../src/core/mail/mailbox")
local Spec = require("./spec")
local Transfer = require("../../src/roblox/profile-transfer")
local Value = require("../../src/kernel/value")

type Resolve = (number) -> Mail.Context?
type Bag = { [string]: number }
export type Profile = {
	coin: number,
	inventory: Bag,
	pending: { [string]: Mail.Pointer },
	recorded: { [string]: boolean },
	characterId: string?,
	bound: Bag,
}
export type Surface = {
	read profiles: { [number]: Profile },
	read commit: (Mail.Context, string, Mail.Effect<Profile>) -> Transfer.Result,
}
local MAX_TTL = 31536000

local function bag(raw: Mailbox.Inventory): Bag
	local out: Bag = {}
	for key, count in raw do
		if type(key) == "string" and type(count) == "number" then
			out[key] = count
		end
	end
	return out
end
local function profile(coin: number, inventory: Bag, characterId: string?): Profile
	return { coin = coin, inventory = inventory, pending = {}, recorded = {}, characterId = characterId, bound = {} }
end
local function copy(source: Profile): Profile
	local copied = table.clone(source)
	copied.inventory, copied.pending = table.clone(source.inventory), table.clone(source.pending)
	copied.recorded, copied.bound = table.clone(source.recorded), table.clone(source.bound)
	return copied
end
local function configure(maxPointers: number, rateLimit: number)
	local core = Mailbox.mailbox({
		maxItems = 8,
		maxCount = 9999,
		maxCoin = 1000000,
		maxUserId = 1000,
		maxTimestamp = 10000000000,
		maxTtl = MAX_TTL,
		itemIdLimit = 32,
		requestIdLimit = 32,
		characterIdLimit = 32,
		maxPointers = maxPointers,
		readAccount = function(current: Profile): unknown
			return { coin = current.coin, inventory = current.inventory }
		end,
		writeAccount = function(current: Profile, account: Mailbox.Account): Profile
			local updated = copy(current)
			updated.coin, updated.inventory = account.coin, bag(account.inventory)
			return updated
		end,
		capacity = Spec.always(16),
		entries = function(inventory: Mailbox.Inventory): number
			return Spec.count(inventory)
		end,
	})
	local host = Mail.configure({
		core = core,
		identity = function(subject: unknown): unknown
			local raw = Value.raw(subject)
			return if raw ~= nil then raw.UserId else nil
		end,
		profileFor = function(surface: Surface, resolve: Resolve, id: number): (Profile?, Mail.Context?)
			local context = resolve(id)
			return if context ~= nil then surface.profiles[id] else nil, context
		end,
		commit = function(
			surface: Surface,
			context: Mail.Context,
			id: string,
			effect: Mail.Effect<Profile>
		): Transfer.Result
			return surface.commit(context, id, effect)
		end,
		update = function(surface: Surface, context: Mail.Context, apply: (Profile) -> Profile)
			surface.profiles[context.userId] = apply(surface.profiles[context.userId])
		end,
		characterId = function(current: Profile): string?
			return current.characterId
		end,
		pointers = function(current: Profile): { [string]: Mail.Pointer }?
			return current.pending
		end,
		withPointers = function(current: Profile, pending: { [string]: Mail.Pointer }): Profile
			local updated = copy(current)
			updated.pending = pending
			return updated
		end,
		envelopeKey = function(id: string): string
			return "mail:" .. id
		end,
		transactionId = function(id: string, phase: string): string
			return "mail:" .. id .. ":" .. phase
		end,
		senderId = function(id: string): number?
			return tonumber(string.match(id, "^(%d+):"))
		end,
		maxUserId = 1000,
		maxPointers = maxPointers,
		maxTtlSec = MAX_TTL,
		idLimit = 60,
		rateWindowSec = 60,
		rateLimit = rateLimit,
	})
	return core, host
end

return table.freeze({ profile = profile, copy = copy, configure = configure })
