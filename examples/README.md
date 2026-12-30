# Example index

Run one example with `lute run examples/<name>/run.luau`, or all of them with `lute run tools/run-examples.luau`.
[Build a game with Play](../docs/spine.md) says which families serve which need.

| Example | Shows |
| --- | --- |
| [world](world/run.luau) | An [MMORPG](../docs/examples/mmorpg.md) with one server and three clients |
| [rts](rts/run.luau) | A [real-time strategy](../docs/examples/rts.md) squad with bounded orders |
| [turns](turns/run.luau) | An [async turn-based](../docs/examples/turns.md) match with deadlines |
| [dungeon-run](dungeon-run/run.luau) | An [instanced dungeon](../docs/examples/dungeon-run.md) for a party of three |
| [client-presentation](client-presentation/run.luau) | [Input, camera, name plates and motion](../docs/examples/client-presentation.md) on a client |
| [caravan](caravan/run.luau), [dungeon-patrol](dungeon-patrol/run.luau), [guard-patrol](guard-patrol/run.luau), [resident-route](resident-route/run.luau), [wildlife-herd](wildlife-herd/run.luau) | [Actor groups](../docs/api/actors.md#compose-actor-groups) on routes, with one [shared specification](movement/movement.verify.luau) |
| [skirmish](skirmish/run.luau) | Engagement targets between two rosters |
| [character-leases](character-leases/run.luau) | [Character leases](../docs/api/characters.md#character-leases) over a store |
| [input-bindings](input-bindings/run.luau), [thumbstick](thumbstick/run.luau) | [Bindings](../docs/api/roblox-input.md#roblox-input-bindings) and a touch [thumbstick](../docs/api/roblox-input.md#roblox-thumbstick) |
| [party-rewards](party-rewards/run.luau) | [Party reward sharing](../docs/api/social.md#party-reward-sharing) |
| [snippets](snippets) | One runnable file per [API](../docs/api.md#shared-setup) fragment, checked by `lute run tools/check-snippets.luau` |
