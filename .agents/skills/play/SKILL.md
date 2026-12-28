---
name: play
description: Use when adopting Play’s reusable game systems or binding their Roblox adapters in a game. Excludes content authoring and changes to Play itself.
---

# Use Play

Play supplies the rules of a game, in any genre, as pure, strict Luau. Your game supplies the content,
policy, saved schemas and server authority. Use this skill when a game calls a Play family or binds a
Play adapter to the engine.

## Install

1. Install Lute `1.0.1-nightly.20261120` or newer with [Rokit](https://github.com/rojo-rbx/rokit), a toolchain manager, and put Rokit's `bin` directory on `PATH`.
2. Pin an exact commit in the game's `pkg.luau`, as the README's [manifest fragment](../../../README.md#install) shows, and run `lute pkg install --vendor`.
3. Commit `pkg.lock.luau`, ignore `.lpm/` and alias the copy in the game's `.config.luau`.
   That file is `return { luau = { aliases = { play = "./.lpm/play@<commit>" } } }`.
4. For a Roblox place, follow [distribution](../../../docs/adoption.md#distribute-to-roblox) for the Rojo mapping and the require form.

This skill installs at `.lpm/play@<commit>/.agents/skills/play/SKILL.md`.

## Public surface

- `src/core/<family>`: one module per family (for example `threat`, `quest`, `inventory`, `trade`,
  `market`, `persistence`). Each exports an `API` type with its components.
- `src/roblox/<adapter>`: native adapters over explicit host operations (DataStore sessions, remotes,
  character admission, input, chat, market settlement).
- `src/kernel/<primitive>`: shared primitives (`value`, `codec`, `schema-validator`, `result`, `lease`, `store`, `event-log`).
- `internal` modules and `tools/fixtures` are not public contracts. Fixtures exist for verification only and
  need a `verify` alias.

The [API reference](../../../docs/api.md) owns signatures, returns, failures and the required host
operations of each area. Start from its task table; read only the area you use.
The README's [example](../../../README.md#example) shows the call pattern on a threat table.

## Rules

1. Rules take state and return new state or a refusal (`nil, reason`, or a result envelope that needs `ok`
   first). Install the new state under your own authority boundary; never mutate borrowed input.
2. Decode untrusted input with the area's `request` or `project` function. Static types do not check remote data.
3. Assertions reject invalid trusted configuration. Do not catch them to invent a success.
4. Host failures keep uncertainty and recovery receipts. Never infer a committed write from a callback.
5. Follow [adoption](../../../docs/adoption.md) to cut one consumer over: one binding for policy, schema and
   host operations, the game's own regressions, then removal of the displaced implementation.

## Never

- Do not import internal modules or verification fixtures as public contracts.
