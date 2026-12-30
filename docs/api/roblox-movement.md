# Movement and travel

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-movement-intake

Validate authoritative movement against body epochs, ordering and speed bounds.

[roblox-movement-intake.luau](../../examples/snippets/roblox-movement-intake.luau) begins with its requires:
```luau
local MovementIntake = require("@play/src/roblox/movement-intake")
local Value = require("@play/src/kernel/value")
```

Start the authority over your remote, step, player and snapshot ports, admit a player, and let a step acknowledge committed movement and revoke an impossible displacement, as in [roblox-movement-intake.luau](../../examples/snippets/roblox-movement-intake.luau):
```luau
local authority = MovementIntake.start(dependencies)
assert(authority.phase == "movement_authority_started")
assert(authority.admitPlayer(player))
host.receive(true, player, { sequence = 1, epoch = 1, intent = { x = 1, z = 0 } })
body.x = 2
host.step()
local ack = host.acks[#host.acks]
assert(ack.epoch == 1 and ack.sequence == 1 and ack.acceptedCount == 1)
assert(host.applied.x == 1 and host.snapshots[#host.snapshots].x == 2)
body.x = 600
host.step()
```

**State shape.** `State` retains epoch/sequence, baseline and motion budget; `Observation` and `Ack` carry host
readback.

**Operations.** Signatures: [movement-intake](../api-signatures.md#robloxmovement-intake).

`start` returns a frozen `Started` with `admitPlayer`, `removePlayer`, `stop` and `dispose`, or a frozen `Refused`.
`dispose` is the same function as `stop`. Either disconnects both ports, revokes every admitted player and returns one
frozen `StopResult`; every later call to either returns that same result.

**Required host operations.** Inject body/session observations, clock, world admission, movement normalization,
correction and acknowledgment.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/movement-intake.verify.luau --name "refuses and restores a same-body frontier displacement"`

**Invariants.** A stale body or epoch cannot move a replacement. Distances are planar, over the observed `x` and `z`. A
step revokes a player whose body moved more than 24 studs from the last accepted position. It also revokes one that
moved more than 24 studs plus 48 studs per second from the start of the speed window. A changed travel revision accepts
the step instead and restarts the window. The window starts at admission and restarts at the first accepted step one
second or more after it began. A displacement revoke calls `control.restore(body, x, z)` with the window start, not the
last accepted position. The body can therefore move back by everything it travelled in that window. When `restore`
returns true the final snapshot is the body's position after the restore. When it returns false or throws, no final
snapshot is written. No other revoke calls `restore`.

## roblox-movement-sender

Send client movement through an epoch handshake and acknowledgment ledger.

[roblox-movement-sender.luau](../../examples/snippets/roblox-movement-sender.luau) begins with its require:
```luau
local MovementSender = require("@play/src/roblox/movement-sender")
```

Start the sender over your remote, heartbeat, input action and camera ports, activate the current body and let acknowledged epochs ride on the held movement it sends, as in [roblox-movement-sender.luau](../../examples/snippets/roblox-movement-sender.luau):
```luau
local sender = MovementSender.start(dependencies)
assert(sender.phase == "movement_sender_started")
assert(sender.activate(body) and host.enabled)
local handshake = host.sent[1]
host.acknowledge({ epoch = 7, sequence = handshake.sequence, intent = handshake.intent, acceptedCount = 1 })
assert(host.action({ x = 1, y = 0 }))
local held = host.sent[#host.sent]
assert(held.epoch == 7 and held.intent.x == 1 and held.intent.z == 0)
assert(sender.revoke(body) and not host.enabled)
local stopped = host.sent[#host.sent]
```

**State shape.** Each connect port may return an unsubscribe function or a connection with a `Disconnect` method.
Cleanup runs once per acquired subscription. The connection retains body epoch, pending sequence samples, resend timing
and held planar movement.

**Operations.** Signatures: [movement-sender](../api-signatures.md#robloxmovement-sender).

**Required host operations.** Inject start/stop/heartbeat/ack wiring, body placement observations, clock and network
submission.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/movement-sender.verify.luau --name "echoes the acknowledged body epoch and clears held movement when placement invalidates it"`

**Invariants.** Placement invalidation clears held movement. Acknowledgments reclaim only admitted samples. Invalid
authority stops submission.

## roblox-travel-placement

Find clear, grounded arrival/entrance positions through injected geometry.

[roblox-travel-placement.luau](../../examples/snippets/roblox-travel-placement.luau) begins with its require:
```luau
local Travel = require("@play/src/roblox/travel-placement")
```

Search outward from a destination with your candidate, clearance, floor and commit operations until one frame is clear and on safe ground, as in [roblox-travel-placement.luau](../../examples/snippets/roblox-travel-placement.luau):
```luau
local placed = Travel.place({
	count = 2,
	candidate = frameAt,
	clear = clear,
	ground = ground,
	floor = floorUnder,
	safe = level,
	commit = commit,
})
```

**State shape.** `PlacementHost`/`EntranceHost` describe candidates and floor evidence; operations return a frame or
nil.

**Operations.** Signatures: [travel-placement](../api-signatures.md#robloxtravel-placement).

**Required host operations.** Inject candidate/point generation, collision clearance, ground/near/far floor queries,
safe checks and commit/frame construction.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/travel-placement.verify.luau --name "occupied arrival selects the first clear supported floor before committing"`

**Invariants.** Placement commits only a clear supported candidate. Search is bounded. An unsafe or absent floor cannot
produce a destination. The host supplies a practical nonnegative whole `count`; `2 * count + 1` must fit the safe
integer range. Both searches capture that count before observations. Invalid counts return nil without calling geometry
or commit ports; exhausted searches return nil without committing a destination.
