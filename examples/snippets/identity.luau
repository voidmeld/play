--!strict

local Identity = require("@play/src/core/identity")

local Lease = Identity.account_lease
local empty = assert(Lease.empty(101))
local held, status = Lease.acquire(empty, 101, "session-a", "acquisition-a", 100, 180)
assert(held ~= nil and status == "acquired" and held.fence == 1 and held.expiresAtUnix == 280)
local _, contested = Lease.acquire(held, 101, "session-b", "acquisition-b", 279, 180)
assert(contested == "held")
local renewed, renewal = Lease.renew(held, 101, "session-a", "acquisition-a", held.revision, held.fence, 120, 180)
assert(renewed ~= nil and renewal == "renewed" and renewed.fence == 1 and renewed.expiresAtUnix == 300)
local released, release = Lease.release(renewed, 101, "session-a", "acquisition-a", renewed.revision, renewed.fence)
assert(released ~= nil and release == "released" and released.sessionId == false)

assert(empty.revision == 0 and empty.fence == 0 and table.isfrozen(empty))
assert(held.revision == 1 and renewed.revision == 2 and released.revision == 3)
local taken, takeover = Lease.acquire(held, 101, "session-b", "acquisition-b", 280, 180)
assert(taken ~= nil and takeover == "acquired" and taken.fence == 2 and taken.sessionId == "session-b")
local _, stale = Lease.release(renewed, 101, "session-a", "acquisition-a", held.revision, held.fence)
assert(stale ~= "released")
