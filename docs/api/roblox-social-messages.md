# Notes and whispers

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-social-notes

Coordinate preset inbox delivery and projections without accepting arbitrary message text. Import
[roblox/social-notes](../../src/roblox/social-notes.luau), configure phrase parsing, expiry projection, label and send
interval, then call `create` with inbox and recipient ports.

[roblox-social-notes.luau](../../examples/snippets/roblox-social-notes.luau) begins with its requires:
```luau
local Notes = require("@play/src/core/social/notes")
local Records = require("@play/src/roblox/social-records")
local SocialNotes = require("@play/src/roblox/social-notes")
```

Configure phrase decoding and the send interval, bind your inbox, catalog, filter and recipient sources, then send and project a note, as in [roblox-social-notes.luau](../../examples/snippets/roblox-social-notes.luau):
```luau
local notes = SocialNotes.configure({
	phrases = function(_catalog: unknown): { Notes.Phrase }?
		return catalog
	end,
	live = function(stored: { Notes.Note }, _now: number): { Notes.Note }
		return stored
	end,
	presetLabel = "Set phrases",
	sendIntervalSec = 3,
}).create(deps, fellowshipOf, nearby, nameFor)
local sent = notes.send(1, 2, "greeting")
local hurried = notes.send(1, 2, "greeting")
local loaded = notes.refresh(2)
local view = notes.projection(2)
```

**State shape.** Durable inbox records own note identities, authors, phrase identities, read status and receipt history.
The coordinator caches inboxes. For each sender it keeps the start time of the last send attempt, whether that send is
still running and whether it delivered a note. Catalog text remains external.

**Operations and required host operations.** `recipients` deduplicates group and candidate views. `send` validates the
preset, throttle, recipient, sender name, contact policy and platform filter before delivery. `refresh`, `noticed`,
`markRead`, `projection` and `forget` manage readback, privacy, expiry and session lifetime. Supply durable inbox
operations, clock, names and recipients plus current catalog, contact, filter, read-privacy and notification ports. A
missing filter fails closed. The game owns phrase content, permissions, storage namespace, native filtering and
notifications. Stored notes expire against the clock, so it must be wall time comparable across servers and restarts;
see [shared time](../api.md#shared-time).

The cooldown limits attempts, not deliveries. It starts when a send passes the `note_cooldown` check, before `send`
reads recipients or the sender name and before it calls the contact policy, the filter or the inbox. `send` refuses with
`note_cooldown` within `sendIntervalSec` of the start of that sender's last attempt. A send that is then refused, that
the inbox refuses or whose host operation throws has still spent the interval. A send refused for a missing inbox, with
`phrase_unknown` or with `note_cooldown` starts no cooldown and calls none of those operations. `forget` clears the
sender's cooldown.

`send` checks in this order and returns the first refusal:

1. `notes_unavailable` when no inbox is bound.
2. `phrase_unknown`.
3. `note_cooldown`.
4. `recipient_unknown`.
5. `name_unavailable` when the sender has no display name.
6. The contact policy's reason.
7. `notes_unavailable` when no filter is bound.
8. The filter's reason.
9. The inbox's delivery reason.

`projection` returns `label` whenever `available` is true, including for a reader who may not read notes. The
unavailable projection has no `label`. `notes` is a frozen list in every projection.
A refused send spends the interval as a delivered one does, as in [roblox-social-notes.luau](../../examples/snippets/roblox-social-notes.luau):
```luau
host.now = 104
assert(notes.send(1, 2, "farewell").reason == "phrase_unknown")
assert(notes.send(2, 2, "greeting").reason == "recipient_unknown")
assert(notes.send(2, 1, "greeting").reason == "note_cooldown")
host.now = 107
assert(notes.send(2, 1, "greeting").ok and notes.send(2, 1, "greeting").reason == "note_cooldown")
notes.forget(2)
assert(not notes.projection(2).loaded)
```

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-messaging.verify.luau`

**Invariants**
- Only current catalog phrases reach durable delivery.
- Unknown recipients and refused contact/filter decisions cannot store notes.
- Privacy hides cached inbox contents; expiry removes notes from projections.
- Read acknowledgment changes durable inbox state before cache replacement.
- Forgetting a subject discards its throttle and inbox caches.
- A send that passes the cooldown check spends the sender's interval before any contact, filter or inbox operation runs.
- Two delivered notes of one sender start at least `sendIntervalSec` apart.

## roblox-social-whispers

Coordinate platform-owned direct-chat channels and session projections. Import
[roblox/social-whispers](../../src/roblox/social-whispers.luau), configure a symmetric pair name and display fallback, then
call `create` with realm, channel-open/close and name ports.

[roblox-social-whispers.luau](../../examples/snippets/roblox-social-whispers.luau) begins with its require:
```luau
local Whispers = require("@play/src/roblox/social-whispers")
```

Configure pair naming, bind your direct-channel operations and realm lookup, then open, list and close whispers, as in [roblox-social-whispers.luau](../../examples/snippets/roblox-social-whispers.luau):
```luau
local whispers = Whispers.configure({
	pairName = function(first: number, second: number): string
		return math.min(first, second) .. ":" .. math.max(first, second)
	end,
	memberFallback = function(userId: number): string
		return "player-" .. userId
	end,
}).create({ openWhisper = openChannel, closeWhisper = closeChannel, realmFor = realmFor }, nameFor)
local opened = whispers.open(1, 2)
local absent = whispers.open(1, 3)
local listed = whispers.projection(2)
local affected = whispers.close(1)
```

**State shape.** The coordinator holds symmetric per-subject channel views and a per-pair pending flag. It stores no
message text. Native channels, filtering and communication permissions belong to the host platform.

**Operations and required host operations.** `open` admits distinct subjects in the same realm, serializes concurrent
opens for the pair and revalidates both realm identities after the host returns. `open` asks the host on every call,
also for a pair that is already open, so the host's current permission decides. Either participant may repeat it. When
the host refuses a pair that is open, `open` removes both cached sides, asks the host to close that channel and returns
the host's refusal. After a refused `open`, send both participants their projection; read `projection` before the call
to learn whether the pair was open. When the host names the same channel again, `open` returns it and changes nothing.
When the host names a different channel, `open` stores the new name for both sides and asks the host to close the old
channel. A host open that throws leaves an open pair as it was. The realm check still runs first, so a repeat across
realms refuses with `direct_chat_target_absent` before the host is asked. That refusal leaves the cached pair for
`close`. When a participant leaves the realm while the host answers a repeated open, `open` closes the pair and the
channel the host returned. A host close that throws during `open` is rethrown after the cached sides are gone. `open`
has no limiter of its own, so limit the request before it reaches `open`. `projection` provides sorted recipient views.
`close` first removes both cached sides of every channel of the subject. It then asks the host to close each channel, in
ascending order of the other participant's user id, and returns those ids. When a host close throws, `close` still
attempts the remaining channels and then rethrows the first failure. The cached views are already gone, so a later
`open` asks the host again.
A repeated open asks the host again, and a refusal closes the pair for both participants, as in [roblox-social-whispers.luau](../../examples/snippets/roblox-social-whispers.luau):
```luau
local reopened = whispers.open(2, 1)
local repeated = whispers.open(1, 2)
assert(reopened.channelName == "direct-1-2" and repeated.channelName == "direct-1-2" and host.asked == 3)
host.blocked = true
local refused = whispers.open(1, 2)
assert(not refused.ok and refused.reason == "direct_chat_blocked" and host.closed[2] == "direct-1-2")
assert(#whispers.projection(1) == 0 and #whispers.projection(2) == 0)
host.blocked = false
assert(whispers.open(2, 1).ok and #whispers.projection(1) == 1 and #host.closed == 2)
```

The host must enforce current platform direct-chat permission, create/mark/seat channels, return refusals and dispose
channels when requested. The game owns namespace, display policy and native lifetime. This module carries no lines; the
host's native channel delivers them. A pair that one participant has blocked can therefore exchange lines until either
participant calls `open` again or the host calls `close`. The host must stop delivery when a block is reported: check
[`directAllowed`](roblox-social-party.md#roblox-chat) for each line it relays, or `close` the pair.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-messaging.verify.luau`

**Invariants**
- Each pair has at most one in-flight open attempt.
- Presence and the admitted realm are rechecked after channel creation.
- A stale successful open is disposed without adding cached views.
- Pending exclusion is cleared even when the platform callback throws.
- Closing a subject removes its peer views; platform message handling remains external.
- Every `open` asks the host, and a pair the host refuses is closed for both participants.
- An open pair holds the channel name the host gave last, and a channel it replaced is closed.
- A host close that throws leaves no cached view behind.
