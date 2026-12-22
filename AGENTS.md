# Play maintainer guide

Play supplies typed state transitions, recovery protocols and host coordinators for Luau.

## Where things are

| Task and owner | Search from the repository root |
| --- | --- |
| [Validate stored values](docs/architecture.md) · [source](src/kernel/value.luau), [check](src/kernel/value.verify.luau) | `rg -n "function Value.record" src/kernel` |
| [Bind native input](docs/api.md) · [source](src/roblox/input-contexts.luau), [check](src/roblox/input-contexts.verify.luau) | `rg -n "function Contexts.mount" src/roblox` |
| [Assemble a game from an example](docs/spine.md) · [MMORPG](docs/examples/mmorpg.md), [source](examples/world/run.luau), [check](tools/gate.luau) | `ls examples` |
| Add or change a family · [API](docs/api.md), [architecture](docs/architecture.md), [example](src/core/threat/table.luau), [its specification](src/core/threat/table.verify.luau) | `ls src/core` |
| Add or change an engine adapter · [host operations](docs/api.md#host-operations), [specifications](docs/validation.md) | `ls src/roblox` |
| Show a call in the API with a runnable fragment · [API](docs/api.md#shared-setup), [checker](tools/check-snippets.luau) | `ls examples/snippets` |
| Adopt the library · [quickstart](docs/quickstart.md), [consumer skill](.agents/skills/play/SKILL.md), [task index](README.md) | `ls examples` |
| Change contributor instructions · [policy](tools/agentic.policy), [checker](tools/check-agentic.luau) | `lute run tools/check-agentic.luau tools/agentic.policy` |
| Validate a change · [Gate](tools/gate.luau) | `lute run tools/gate.luau` |

## Rules

Follow the [contribution rules](CONTRIBUTING.md#rules) before editing.

## Repository

Follow the [submission procedure](CONTRIBUTING.md#pull-requests).
