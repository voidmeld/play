# MMORPG example: a persistent world

Run one server and three clients, each with a Compose and Facet screen:

```console
lute run examples/world/run.luau
```

[Tool setup](../quickstart.md#prepare-the-tools) installs the exact development pins; this command fetches nothing.
It mounts the clients in Verify's simulator and drives their controls with simulated pointer
input. Two players accept a quest, equip weapons, defeat an enemy, collect loot and claim rewards.
One crafts a shield and lists it; the other buys it. The third observes the shared combat and
market while retaining its own untouched journal and inventory. Chat reaches nearby clients.

The command checks the resulting state, closes the server and clients, and writes UI trees plus
the committed world to `.lute/tmp/world-demo`. It uses no Studio, account or live service.
These observations cover simulated Instances, scheduling, transport, layout, input and disposal.
They do not establish native rendering, physics, replication or live storage behavior.

Run the scenarios through Gate:

```console
lute run tools/gate.luau --file examples/world/demo.verify.luau --file examples/world/world.verify.luau
lute run tools/gate.luau --file examples/world/recovery.verify.luau --file examples/world/chat.verify.luau
lute run tools/gate.luau --file examples/world/overlap.verify.luau
```

All example specifications are in the committed manifest. Gate also runs the standalone command.
The original scenario retains its assertions for trade, admission, stack capacity, competing
sessions, renewal, restart and uncertain writes.

## Follow the files

| File | Responsibility |
| --- | --- |
| [content.luau](../../examples/world/content.luau) | Replaceable roster, XP, items, objectives, loot, recipe, trade and market policy. |
| [state.luau](../../examples/world/state.luau) | Saved-world decoder, character creation and committed-readback configuration. |
| [protocol.luau](../../examples/world/protocol.luau) | Exact intentions and public projections, decoded in both directions. |
| [server.luau](../../examples/world/server.luau) | Authority: leases, transactions, market and trade, and the intents that reach the three files below. |
| [profiles.luau](../../examples/world/profiles.luau), [combat.luau](../../examples/world/combat.luau), [chat.luau](../../examples/world/chat.luau) | Progression, inventory, quests and crafting on a profile; contact and the shared enemy; chat delivery. |
| [roblox-server.luau](../../examples/world/roblox-server.luau) | Storage, staged character admission and remote admission in front of the typed request event. |
| [roblox-client.luau](../../examples/world/roblox-client.luau) | Intent sending, response admission, bounded chat and presentation subscriptions. |
| [ui.luau](../../examples/world/ui.luau) | Example-only Compose state and Facet controls. |
| [scene.luau](../../examples/world/scene.luau) | Verify Instances and scheduler, native ports and explicit storage faults. |
| [simulator.luau](../../examples/world/simulator.luau) | Isolated clients, detached queued messages, reflected UI hosts and pointer input. |
| [tour.luau](../../examples/world/tour.luau) | The same executable tour used by the command and specification. |

The [API task table](../api.md#task-table) links each system's contract and executable specification.
Imports use public components and adapters. Consumers supply content, identity and native operations.

## Authority and storage

The server creates a roster, resolves its configured destination and acquires a durable session
before admitting the actor, body and movement. Failed admission unwinds completed stages in reverse.

Every player mutation checks the current session token and lease. A transaction reads a fresh
world, edits a detached candidate and compares the expected revision and complete contents.
Only the actual committed [readback](../api.md#terms) becomes installed state. Missing or divergent replies hold
authority and refuse further writes; a later session recovers from saved bytes after lease expiry.
Failed reads refuse account creation and value changes without saving a default or overwriting
earned state. Renewal, departure and shutdown use the same persistence and profile-session contracts.
The [world specification](../../examples/world/world.verify.luau) covers paused, lost and failed store replies, competing sessions, departure and shutdown.
The [checkpoint recovery specification](../../examples/world/recovery.verify.luau) restores two saved revisions into fresh stores.

This bounded example keeps at most eight accounts and its market book in one world record.
Trade and market settlement can therefore commit all touched inventories, balances and receipts
atomically. For separate profile records, use the documented [trade](../api/roblox-mail-trade.md#roblox-trade) and
[market settlement](../api/roblox-market-settlement.md#roblox-market-settlement) recovery adapters.

The server owns recipe inputs, output, attack damage and reward amounts. Clients send only an
intention. Combat admits a Play contact plan, waits through anticipation, then rechecks the session,
body, health, equipment and positions before one resolved contact applies damage.
The sender's repeated attack cannot overlap that wait; see [overlapping requests](#overlapping-requests).
Integer wall time serves saved records and leases; an injected elapsed clock serves combat.
Chat gathers bounded platform-filtered text before delivery.
A native filter exception reports `chat_unavailable` without partial delivery or raw-text fallback.

Every inbound request passes [remote admission](../api/roblox-remote.md#roblox-remote-admission) before the
authority sees it. The server keys senders by user id, spends one aggregate channel token per
request and bounds the payload to one argument before `Protocol.decode`.
A refusal sends that sender one `rate_limited`, `busy` or `request_invalid` reply per refusal window.
Budgets, payload bounds and the refusal window are configuration in `roblox-server.luau`; choose your own.

### Overlapping requests

Because the host supplies `spawn`, one sender's requests can overlap whenever a handler yields.
The authority yields in three places: the store, the text filter and the contact observation.
Its `request` operation therefore runs one request per sender at a time through
[`Transfer.exclusive`](../api/roblox-profile-transactions.md#roblox-profile-transfer), keyed by user id.
An overlapping request spends its rate token and is answered `busy` without running; other
senders proceed.
Saved changes also pass a server-wide gate, because every account shares one world record.
One transaction runs at a time, its checks read the fresh record inside the commit, and a request from
any sender that arrives meanwhile is refused `busy` without a write.
A killing blow that resolves during another commit is refused `busy` instead of being granted late.
The [overlap specification](../../examples/world/overlap.verify.luau) pauses each wait and repeats
the sender's trade, purchase, reward, chat and attack requests.
Each trade, fill, reward, craft and listing is applied once, and a sender's chat lines arrive in
the order sent.
Keep the per-sender gate when you copy a handler that yields. Without it, a second chat line can
overtake the first, and every handler must recheck its own state after each wait.

## Subscribe from any UI

Play's runtime has no Compose or Facet imports. Its events and network ports remain typed
callbacks. `client.subscribe(listener)` returns an unsubscribe function and replays the latest
admitted response. Dispose the subscription with the presentation that owns it.

For a Compose consumer, the bridge is ordinary application code, as in [ui.luau](../../examples/world/ui.luau):

```luau
	local initial: Protocol.Response? = client.latest()
	local response = Compose.cell(initial)
	local stop = client.subscribe(function(value)
		local previous = response:peek()
		response:set({
			ok = value.ok,
			reason = value.reason,
			view = value.view or (if previous ~= nil then previous.view else nil),
			activity = value.activity or (if previous ~= nil then previous.activity else nil),
			line = value.line,
		})
	end)
```

A component reads `response` through `use(response)`. The screen's `dispose` calls `stop()` before
it disposes the app and the cell. The cell keeps the last admitted `view` and `activity` when a
response carries only a notice or a refusal, so a refusal is displayed without granting state.
Another UI can subscribe to exactly the same callback without reactive state.

Compose and `josha/Facet` are exact, example-only development dependencies in
[pkg.luau](../../pkg.luau); Verify is the verification dependency. `lute pkg install --vendor`
copies each into `.lpm/`. Facet binds the separately pinned Compose copy so controls and state
share one graph. Vendored packages retain upstream licenses. None belongs in a Play runtime export.

## Replace the host

Start with content and the saved-record boundary, then bind the typed server and client ports to
your native storage, authentication, character operations, observations, text filtering, thread spawn and remotes.
The simulator's storage failure controls and deterministic filter are verification inputs.
Keep source/destination configuration and globally unique session/acquisition IDs in the consumer.
Choose storage partitioning and recovery before increasing the example's bounds.
