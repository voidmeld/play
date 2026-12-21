--!strict

local Lease = require("@play/src/kernel/lease")

local bounds: Lease.Config = {
	maxRevision = 1000,
	maxTime = 1000000,
	sessionIdLimit = 32,
	acquisitionIdLimit = 32,
	integerTime = true,
	fenced = true,
}
local free = { revision = 0, expiresAt = 0 }

local lease = Lease.configure(bounds)
local first = lease.acquire(free, { sessionId = "session-a", acquisitionId = "claim-1", now = 100, ttl = 30 })
assert(first.ok and first.value.kind == "acquired" and first.value.state.fence == 1)
local rival =
	lease.acquire(first.value.state, { sessionId = "session-b", acquisitionId = "claim-2", now = 110, ttl = 30 })
assert(not rival.ok and rival.reason == "lease_held")
local kept = lease.renew(
	first.value.state,
	{ sessionId = "session-a", acquisitionId = "claim-1", revision = 1, now = 120, ttl = 30 }
)
assert(kept.ok and kept.value.state.expiresAt == 150 and kept.value.state.fence == 1)
local taken =
	lease.acquire(kept.value.state, { sessionId = "session-b", acquisitionId = "claim-2", now = 150, ttl = 30 })
assert(taken.ok and taken.value.state.revision == 3 and taken.value.state.fence == 2)

assert(free.revision == 0)
local replay =
	lease.acquire(first.value.state, { sessionId = "session-a", acquisitionId = "claim-1", now = 110, ttl = 30 })
assert(replay.ok and replay.value.kind == "owned" and replay.value.state.revision == 1)
local alive = lease.acquire(
	kept.value.state,
	{ sessionId = "session-b", acquisitionId = "claim-2", now = 150, ttl = 30, liveness = "alive" }
)
assert(not alive.ok and alive.reason == "lease_held")
local stale = lease.release(kept.value.state, { sessionId = "session-a", acquisitionId = "claim-1", revision = 1 })
assert(not stale.ok and stale.reason == "lease_stale")
local released = lease.release(taken.value.state, { sessionId = "session-b", acquisitionId = "claim-2", revision = 3 })
assert(released.ok and released.value.kind == "released" and released.value.state.sessionId == nil)
assert(released.value.state.fence == 2 and released.value.state.expiresAt == 0)
type Slot = Lease.Ownership & { label: string }
local record: Slot = { revision = 0, expiresAt = 0, label = "slot-1" }
local written = Lease.withState(record, first.value.state)
assert(written.label == "slot-1" and written.sessionId == "session-a" and record.revision == 0)
