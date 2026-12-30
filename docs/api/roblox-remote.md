# Remotes and messaging

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-remote-admission

`src/roblox/remote-admission` exports `new`, with `Handler<P>`, `InvokeHandler<P>`, `Refusal<P>`, `Options<P>`,
`Invoker<P>`, `Lane<P>`, `Dispatch` and `Dependencies<E, P>`. Its operations include `serve`, `register`, `registerRaw`,
`serveInvoke`, `lane`, `receive`, `dispatch`, `forget`, `served` and `dispose`. Supply a monotonic clock, authenticated
sender key, per-channel aggregate budget, bounded payload configuration, channel/handler/sender/text limits, native
connect/ownership and refusal notification. `serve` uses `remote-events.transport`, retaining one connection per channel
and disconnecting the last released handler. Failed native setup removes its pending registration, permitting retry. The
coordinator owns no native discovery or authentication.

Each invocation consumes one aggregate channel token before decoding. `Options.lane` adds a per-handler sender bucket
with capacity and refill no greater than the aggregate budget. Budget refusals call each affected handler's `refused`
hook; `notify` deduplicates each sender/channel/reason within the positive `refusalWindow`. Refusals without admitted
sender state deduplicate per channel. Handler and hook exceptions cannot retain invocation exclusion. `receive` returns
accepted/refused handler counts and an optional channel refusal reason. Bounded payload admission precedes handlers;
handlers receive borrowed decoded arguments and must not mutate them. Dispatch snapshots registrations, skips released
handlers and defers new registrations until the next invocation. Without `spawn`, one invocation per sender and channel
runs at once, including across yielding handlers. A request that arrives meanwhile is refused with `invocation_busy`.
With `spawn`, that exclusion covers admission, decoding and scheduling only: it ends before the scheduled event handlers
finish. Handlers of earlier requests from the same sender can then still be running, so a game that needs one at a time
per sender must enforce that in its handler. Invoke handlers are never scheduled, so they stay exclusive. `forget(key)`
clears budgets and notices, fences the remaining dispatch and preserves active exclusion until the invocation returns.
`dispose` releases every native connection and fences dispatch. Limits refuse excess senders until the host forgets
departed keys.

`Options.cost` sets how many lane tokens one request spends. Without it a request spends 1. It needs `Options.lane`; a
cost without a lane raises `cost_invalid` at registration. A cost is a finite number from 1 to the lane's capacity. A
number is a fixed cost, and one outside that range raises `cost_invalid` at registration. A function `cost(player, ...)`
is called for each request with the player and the decoded arguments, and returns that request's cost. A standalone lane
passes it the arguments given to `admit`. When the function raises, or returns anything but a number in that range, the
request is refused for that handler with `cost_invalid` and the handler does not run. That refusal still spends 1 token
of the lane, the minimum cost. A lane with less than 1 token has nothing left to spend, and its valid requests refuse
with `lane_limited` until it refills. A valid cost the lane cannot cover refuses with `lane_limited` and spends nothing.
`cost_invalid` reaches the same `refused`, `refusedRecord`, `refusedArgs` and `notify` hooks as `lane_limited`, and
`receive` counts it in `refused`. The channel bucket still spends one token for each invocation, whatever the lane cost.

`register(name, handler, options)` registers without a native connection and returns an idempotent removal function.
`registerRaw` instead supplies the player and decoded argument varargs. `serveInvoke(name, handler, options)` registers
one synchronous request/response handler and returns an `Invoker<P>` with `call(player, ...)` and idempotent `remove()`.
Bind `call` to the host's native invoke callback and remove that binding when releasing it. Invoke and event handlers
cannot share a channel; duplicate invoke setup refuses without disturbing the original registration. Calls share
aggregate admission, optional handler budgets, decoding, exclusion and per-key forget with events. Replies preserve
multiple values and nil slots. A refused or removed call returns nil unless `refusedArgs` supplies a refusal reply.
Removal fences old invokers even after channel reuse; owner cleanup and disposal also fence calls.

`Options.refusedRecord(record)` receives a frozen record containing `player`, the original `handler`, stable numeric
`handlerId`, `channel`, `reason` and `payloadSize` (the original argument count, including nil slots). The existing
`refused(player, reason)` hook is unchanged and both can run. `refusedArgs(player, ...)` receives original argument
varargs and can return an invoke refusal reply. Each hook is isolated from exceptions in the others. Hook calls are per
refusal; notification deduplication does not suppress them.

`lane(name, options)` supplies standalone `admit(player, ...)` and idempotent `remove()` operations. It consumes only
its optional handler budget, uses the same refusal hooks and per-key forget, and does not register a dispatched handler
or consume aggregate tokens. Standalone lanes count toward the configured per-channel handler ceiling.
`dispatch(name, player, ...)` invokes the same pipeline as `receive` but returns the aggregate-admission boolean, even
if all handler lanes refuse.

Optional `decode(...)` replaces payload decoding with a host-owned kernel result of packed arguments. With it, `payload`
can be omitted; decoder policy and ownership belong to the host. Without it, the existing bounded `payload` decoder is
unchanged. Omitted channel, handler, sender and text ceilings disable those ceilings; supplied finite ceilings retain
their existing behavior. `retainBudgets = true` retains aggregate sender state after the final handler or lane is
removed. The default still releases that state. `noticePolicy = "streak"` deduplicates channel and individual handler
rate refusals until successful consumption of the corresponding bucket; the default `"window"` retains the existing
notification window. An omitted `refusalWindow` defaults to one second. Optional `spawn(run)` schedules event handlers
and `refusedArgs` event hooks; accepted counts then describe scheduled callbacks, whose later errors belong to the host.
Invoke callbacks and their refusal replies stay synchronous. Without `spawn`, existing synchronous protected event
dispatch is unchanged.

Run `lute run tools/gate.luau --only specs --file src/roblox/remote-admission.verify.luau`.

[roblox-remote-admission.luau](../../examples/snippets/roblox-remote-admission.luau) begins with its requires:
```luau
local Payload = require("@play/src/core/net/payload")
local RemoteAdmission = require("@play/src/roblox/remote-admission")
```

Serve a channel through aggregate admission with a narrower handler lane and a per-refusal hook, then forget a departed sender, as in [roblox-remote-admission.luau](../../examples/snippets/roblox-remote-admission.luau):
```luau
local function move(player: Player, args: Payload.Arguments)
	table.insert(host.moves, player.userId .. ":" .. tostring(args[1]))
end
local release = admission.serve("move", "move", move, {
	lane = { capacity = 2, refillPerSec = 1 },
	refused = function(player: Player, reason: string)
		table.insert(host.refusals, player.userId .. ":" .. reason)
	end,
})
for _ = 1, 3 do
	host.fire.move(first, "north")
end
local passed = admission.receive("move", second, "south")
local malformed = admission.receive("move", second, "south", "extra")
admission.forget(tostring(first.userId))
```

## roblox-remote-events

Share one dispatcher per channel and release native handlers safely.

[roblox-remote-events.luau](../../examples/snippets/roblox-remote-events.luau) begins with its require:
```luau
local RemoteEvents = require("@play/src/roblox/remote-events")
```

Build one transport over your registry and native connect, serve two handlers on one channel and release one while the shared connection stays, as in [roblox-remote-events.luau](../../examples/snippets/roblox-remote-events.luau):
```luau
local transport = RemoteEvents.transport({
	register = register,
	served = served,
	connect = connect,
	receive = receive,
	own = own,
})
local releaseGreet = transport.serve("hello", "hello", greet, nil)
local releaseCount = transport.serve("hello", "hello", count, nil)
host.fire.hello("player-1", "wave")
releaseGreet()
host.fire.hello("player-2", "wave", "again")
```

**State shape.** A transport retains disconnects by channel and release state per registration.

**Operations.**
- [remote-events](../api-signatures.md#robloxremote-events): `transport`; the transport it returns has `serve`.

**Required host operations.** Inject `Host` register, served count, connect, receive and ownership callbacks.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/remote-events.verify.luau --name "one dispatcher per channel survives partial release and disconnects the last"`

**Invariants.** Partial release retains a shared dispatcher. The last handler disconnects it. Repeated release is
harmless.

## roblox-messaging

Publish and receive typed notices over injected messaging.

[roblox-messaging.luau](../../examples/snippets/roblox-messaging.luau) begins with its requires:
```luau
local Messaging = require("@play/src/roblox/messaging")
local Value = require("@play/src/kernel/value")
```

Bind one topic to your messaging host and decoder, subscribe, publish and release the subscription, as in [roblox-messaging.luau](../../examples/snippets/roblox-messaging.luau):
```luau
local rooms = Messaging.bind(host, "rooms", decode)
local release = assert(rooms.subscribe(function(notice: Notice)
	table.insert(received, notice.room)
end))
rooms.publish({ room = "hall" })
assert(#received == 1 and received[1] == "hall")
release()
rooms.publish({ room = "vault" })
assert(#received == 1)
```

**State shape.** `Host` carries `available`, `spawn`, `publish`, `subscribe` and `warn`. The notice decoder is the third
argument of `bind`, not a `Host` field. `bind` returns `publish` and `subscribe` for one topic.

**Operations.** Signatures: [messaging](../api-signatures.md#robloxmessaging).

**Required host operations.** Inject `available`, `spawn`, `publish`, `subscribe` and the `warn` error report in `Host`,
and pass the notice decoder to `bind`; own the returned disconnect.

`native(resolve)` provides the publish and subscribe operations for `bind`. It resolves MessagingService on each
operation, passes through the original message and returns a disconnect function that runs at most once. Direct users
receive host errors. The bound transport reports them through the configured warning handler.

The bound transport asks `host.available()` on every `publish` and `subscribe`. When it is false, `publish` calls
`host.warn("publish", "messaging_unavailable")` once and returns. It does not call `spawn` or the host's `publish`,
queues nothing and does not throw. `subscribe` then calls `host.warn("subscribe", "messaging_unavailable")` and returns
nil without asking the host to subscribe. A failed host publish reports `warn("publish", failure)` from the spawned
call. A failed host subscribe reports `warn("subscribe", failure)` and returns nil. A failed disconnect reports
`warn("unsubscribe", failure)`.
Both unavailable reports appear in [roblox-messaging.luau](../../examples/snippets/roblox-messaging.luau):
```luau
online = false
rooms.publish({ room = "cellar" })
assert(rooms.subscribe(function(_notice: Notice) end) == nil)
assert(#warnings == 2 and warnings[1] == "publish:messaging_unavailable")
assert(warnings[2] == "subscribe:messaging_unavailable" and #received == 1)
```

**Runnable example.** `lute run tools/gate.luau --file src/roblox/messaging.verify.luau --name "fanout decodes notices, isolates unavailable service and disconnects"`

**Invariants.** An unavailable publication or subscription is reported through `warn` with `messaging_unavailable`, once
per call. An unavailable publication is dropped, never queued. Malformed notices do not dispatch. Cleanup disconnects
the subscription.
