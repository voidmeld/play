--!strict

local Persistence = require("@play/src/core/persistence")

local now = 100

local locks = Persistence.session_lock
local first = locks.tryAcquire(locks.copy(nil), "server-a", now, 60)
local held = assert(first.newState)
assert(locks.isLocked(held, "server-a", now))
assert(locks.tryAcquire(held, "server-b", now, 60).reason == "held")
assert(locks.tryAcquire(held, "server-b", now + 60, 60).granted)
