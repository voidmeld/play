--!strict

local Quest = require("@play/src/core/quest")
local rotation = Quest.rotation.rules({
	seed = "season-1",
	schedule = { length = 604800, offset = 0 },
	pools = { hunt = { quests = { "hunt-a", "hunt-b", "hunt-c", "hunt-d" }, count = 2 } },
	maxQuests = 8,
	cap = 1,
})
local now = 700000
local offers = assert(rotation.offers(now))
local saved = assert(rotation.roll(rotation.empty(), now)).record
saved = assert(rotation.accept(saved, offers.pools.hunt[1], now))
saved = assert(rotation.complete(saved, offers.pools.hunt[1], now))
saved = assert(rotation.claim(saved, offers.pools.hunt[1], now))
local _, twice = rotation.claim(saved, offers.pools.hunt[1], now)

assert(offers.periodStart == 604800 and offers.resetsAt == 1209600 and #offers.pools.hunt == 2)
assert(twice == "already_claimed" and saved.claimed[1] == offers.pools.hunt[1])
local following = assert(rotation.offers(offers.resetsAt))
for _, questId in following.pools.hunt do
	assert(table.find(offers.pools.hunt, questId) == nil)
end
saved = assert(rotation.accept(saved, offers.pools.hunt[2], now))
local _, capped = rotation.complete(saved, offers.pools.hunt[2], now)
assert(capped == "cap_reached")
local rolled = assert(rotation.roll(saved, offers.resetsAt))
assert(rolled.rolled and rolled.abandoned[1] == offers.pools.hunt[2] and #rolled.lapsed == 0)
local _, behind = rotation.roll(rolled.record, now)
assert(behind == "period_ahead" and rolled.record.period == 2)
