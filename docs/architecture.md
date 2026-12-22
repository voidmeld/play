# Architecture

[Play](../README.md) · [System catalog](api.md#task-table) · [API reference](api.md)

## Principles

1. Server authority. A rule takes state and returns new state or a refusal; the game's server installs the result.
2. One definition per concept. A primitive lives in the kernel once; parallel implementations are defects.
3. Complete or absent. A system ships with its validation, refusals and executable specification, or it does not ship.
4. Extracted, not speculated. A system is added when a consumer needs it.
5. Games own content, policy and identity; Play owns rules and recovery.
6. Value moves only with a receipt, so a repeated request replays and a crash can be recovered.
7. Decode at every boundary. Static types do not validate remote or stored data.
8. Small, explicit APIs: data in, data out, and an injected operation for every host effect.
9. Deletion over addition. Remove a duplicate before adding a variant.
10. One owner per fact. Other documents link to it.

Play is a library of reusable game systems that a Roblox game adopts by supplying content, policy and host operations.
The [API reference](api.md) owns declarations and import paths; the [validation procedure](validation.md) owns gate commands.

## Layers

| Layer | Path | Rule |
| --- | --- | --- |
| kernel | `src/kernel` | Shared primitives: values, codecs, results, leases, atomic stores and event logs. No host services, no domain knowledge. |
| core | `src/core/<family>` | Rules and host-independent coordinators over kernel contracts. It names no engine global, service or datatype. |
| roblox | `src/roblox/<adapter>` | Adapters that bind kernel and core contracts to the engine through operations the game injects. |
| verification fixture | `tools/fixtures` | Fake hosts for specifications and examples. Not part of the runtime. |

Dependencies point downward only: roblox, then core, then kernel. Core never imports roblox.
