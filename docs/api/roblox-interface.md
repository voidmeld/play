# Interface adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-nameplates

Decide how overhead name plates look, fade, size and share the screen, and cache the costly sight checks behind them.

[roblox-nameplates.luau](../../examples/snippets/roblox-nameplates.luau) begins with its require:
```luau
local Nameplates = require("@play/src/roblox/nameplates")
```

Build the plate model from your tones, lay out one plate, fade it by distance and admit it to the screen through the sight cache, as in [roblox-nameplates.luau](../../examples/snippets/roblox-nameplates.luau):
```luau
local model = Nameplates.model({
	tones = {
		npc = { widthPx = 160, heightPx = 52, nameTextSizePx = 20, minimumTextHeightPx = 16, maxDistance = 40 },
	},
	healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
})
local sights = Nameplates.sightCache(0.25)
local meta = assert(model.meta("Ann", "npc", 3, "Smith"))
local layout = model.layoutFor(meta, 390)
local view = model.viewForDistance(meta.tone, 38)
local sight = sights.read("actor-a", true, 0, probe)
local shown =
	Nameplates.admitsToScreen({ visibleAtDistance = view.visible, occluded = sight.occluded, focused = false })
```

**State shape.** `Meta` names a plate's text, tone, level and role line. `ToneStyle` configures each tone's size, range,
health bar and the narrower ambient band a hostile tone uses until focused. `Layout` is the resolved plate size and line
split.

**Operations.** Signatures: [nameplates](../api-signatures.md#robloxnameplates).

**Required host operations.** Supply the tones, health bar metrics and an optional text measure and role-line decorator;
render plates in the game, probe line of sight inside `SightCache.read` and pass clock times to the cache and pass gate.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/nameplates.verify.luau --name "keeps a focused or homeward hostile plate up past the ambient engagement band"`

**Invariants.** Plates fade only in the last part of their range and never past it. Focused plates are placed before
ambient ones. Each plate's sight is measured at most once per refresh interval, and recomputation waits for the pass
gate.

## roblox-screen-labels

Admit anchored labels around reserved screen rectangles.

Configure the label policy once, then place each frame's projected plates against your HUD reserves, top bar floor and viewport, as in [roblox-screen-labels.luau](../../examples/snippets/roblox-screen-labels.luau):
```luau
local Labels = require("@play/src/roblox/screen-labels")

local viewport = Labels.rect(0, 0, 800, 600)
local reserves = { Labels.rect(0, 500, 300, 100) }

local labels = Labels.create({ maximum = 2, farDistance = 40, farCount = 1, focusPriority = 2, defaultPriority = 0 })
local plates: { Labels.ScreenPlate } = {
	{ id = "actor-a", distanceStuds = 10, rect = Labels.rect(100, 100, 120, 30) },
	{ id = "actor-b", distanceStuds = 12, rect = Labels.rect(150, 110, 120, 30) },
	{ id = "actor-c", distanceStuds = 60, rect = Labels.rect(40, 520, 120, 30) },
	{ id = "actor-d", distanceStuds = 90, rect = Labels.rect(500, 200, 120, 30), priority = 2 },
}
local placed = labels.placementForScreen(plates, reserves, 36, viewport)
local shift = Labels.horizontalAvoidance(plates[2].rect, plates[1].rect, 8)
```

**State shape.** `ScreenRect`, `ScreenPlate` and `ScreenPlacement` hold bounds, priority and admission/collapse results.

**Operations.** Signatures: [screen-labels](../api-signatures.md#robloxscreen-labels).

**Required host operations.** Supply crowd/range/priority limits, projections, screen/topbar bounds and reserves; render
labels in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/screen-labels.verify.luau --name "hides conflicting labels without displacing their anchors"`

**Invariants.** Conflicting labels collapse without moving anchors. Touching edges are clear. Placement stays within
screen bounds.

## roblox-target-selection

Cycle ordered candidates, select pointer hits and release distant targets.

[roblox-target-selection.luau](../../examples/snippets/roblox-target-selection.luau) begins with its require:
```luau
local Selection = require("@play/src/roblox/target-selection")
```

Bind your screen point type, resolve a tap to the nearest candidate, step the ranked cycle and release a target held out of range, as in [roblox-target-selection.luau](../../examples/snippets/roblox-target-selection.luau):
```luau
local projected = Selection.create(function(point: Point): (number, number)
	return point.x, point.y
end)
local tapped = projected.tapSelection(nil, { x = 124, y = 104 }, candidates, 24)
local missed = projected.pickNearestToTap({ x = 400, y = 400 }, candidates, 24)
local first = assert(Selection.nextInCycle(nil, tapped, 0, 3, "actor-a,actor-b", ranked))
local second = assert(Selection.nextInCycle(first.cycle, first.id, 1, 3, "actor-a,actor-b", ranked))
local release = Selection.release(40, 2)
local held = release.observe(55, 10)
local dropped = release.observe(nil, 12)
```

**State shape.** `Candidate<P>` carries stable identity/point; `Release` retains out-of-range timing.

`nextInCycle` returns a `Pick` with the selected ID and a `Cycle` to pass to the next press. The cycle itself lives in
[combat targeting](combat.md#targeting), which this adapter exports again. Supply the current selection, a clock in seconds, an
idle timeout, a signature for the eligible targets and a function returning their ranked IDs. Change the signature when
membership or an interrupting priority changes. Keep it stable when movement alone should preserve the cycle. The cycle
retains the ranked array. Supply an array whose contents stay stable for its lifetime.

Presses through the idle deadline reuse the saved order while the selection and signature match. When the signature
changes, the first unvisited target in the new order wins. When all have been visited, the timeout elapses or the
selection changes externally, a fresh cycle skips the selected first choice if another target exists. An empty ranking
returns nil.

**Operations.** Signatures: [target-selection](../api-signatures.md#robloxtarget-selection).

**Required host operations.** Supply ordered candidates, coordinate reader, hit/radius observations, range and grace
duration.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/target-selection.verify.luau --name "cycles, wraps and recovers from an absent selection"`

**Invariants.** Exact hits win. Equal distances use lexical identities. In-range observations reset release timing;
missing points count as outside.

## roblox-social-panel

Turn the social families' client projections into one pure list of panel rows with ready-built server intents.

[roblox-social-panel.luau](../../examples/snippets/roblox-social-panel.luau) begins with its require:
```luau
local Panel = require("@play/src/roblox/social-panel")
```

Build the panel rows from the published projections, your local state, host callbacks and content, then activate a row to send its ready-built intent, as in [roblox-social-panel.luau](../../examples/snippets/roblox-social-panel.luau):
```luau
local rows = Panel.rows({
	projection = projection,
	state = state,
	host = host,
	content = content,
})
local refusal = find(rows, "Refusal").text
local invite = assert(find(rows, "Invite_9").activated)
local remove = assert(find(rows, "Remove_2").activated)
invite()
remove()
```

**State shape.** `Projection` reads the party, warband, rally, fellowship, formation, notes, whisper, mail, bank, trade,
market and guild bank views those families already publish. `State` holds the pane, chat scope, drafts, selections and
pending review. `Row` is a label, button, input, slot grid, navigation strip, letter or trade exchange tagged with its
pane.

**Operations.** Signatures: [social-panel](../api-signatures.md#robloxsocial-panel).

**Required host operations.** Supply `Host.send` for the returned intents, local selection and draft setters, a review
setter and mute and block actions. `Content.text` overrides any default English line or refusal by key, and names guilds
(`guild.<id>`), rallies (`rally.<id>`), places (`place.<id>`), realms (`realm.<id>`), creed choices and classes.
`Content.extend` appends the adopter's own sections before panes are chosen.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-panel.verify.luau --name "builds the wire intent for each choice and shows the consumer's refusal text"`

**Invariants.** Rows are a pure function of the projection, state and content. Every spending choice asks for a review
first and commits only on confirm. Only the current pane's rows and global rows are returned, or only the review while
one is pending for that pane.
