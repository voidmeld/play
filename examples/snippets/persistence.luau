--!strict

local Persistence = require("@play/src/core/persistence")

local now = 100

local layouts, locks = Persistence.profile_layout, Persistence.session_lock
local layout = layouts.envelope
local created = assert(layouts.fresh(layout, { schemaVersion = 1, coins = 0 }))
local record = assert(layouts.stored(layout, created))
assert(not layouts.held(record, now))

local first = locks.tryAcquire(record.lock, "server-a", now, 60)
record.lock = assert(first.newState)
local saved = assert(layouts.seal(layout, record))
local reopened = assert(layouts.stored(layout, saved))
assert(layouts.held(reopened, now))
assert(locks.tryAcquire(reopened.lock, "server-b", now, 60).reason == "held")
