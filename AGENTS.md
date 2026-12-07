# Play maintainer guide

Play supplies typed state transitions, recovery protocols and host coordinators for Luau.

## Where things are

| Task and owner | Search from the repository root |
| --- | --- |
| Implement state transitions · [API](docs/api.md), [implementation](src/core/threat/table.luau), [specification](src/core/threat/table.verify.luau) | `git ls-files 'src/core/threat/table.luau' 'src/core/threat/table.verify.luau'` |
| [Validate stored values](docs/architecture.md) · [source](src/kernel/value.luau), [check](src/kernel/value.verify.luau) | `git ls-files 'src/kernel/value.luau' 'src/kernel/value.verify.luau'` |
| [Bind native input](docs/api.md) · [source](src/roblox/input-contexts.luau), [check](src/roblox/input-contexts.verify.luau) | `git ls-files 'src/roblox/input-contexts.luau' 'src/roblox/input-contexts.verify.luau'` |
| [Assemble a world](docs/spine.md) · [source](examples/world/run.luau), [check](tools/gate.luau) | `git ls-files 'examples/world/run.luau' 'tools/gate.luau'` |
| Add or change a family · [API](docs/api.md), [architecture](docs/architecture.md) | `git ls-files 'src/core/*.luau'` |
| Add or change an engine adapter · [host operations](docs/api.md#host-operations), [specifications](docs/validation.md) | `git ls-files 'src/roblox/*.verify.luau'` |
| Adopt the library · [quickstart](docs/quickstart.md), [consumer skill](.agents/skills/play/SKILL.md), [task index](README.md) | `git ls-files 'examples/*.luau'` |
| Change contributor instructions · [policy](tools/agentic.policy), [checker](tools/check-agentic.luau) | `rg -n 'missing-route' tools/check-agentic.luau` |
| Validate a change · [Gate](tools/gate.luau) | `rg -n 'agentic' tools/gate.luau` |

## Rules

Follow the [contribution rules](CONTRIBUTING.md#rules) before editing.

## Repository

Follow the [submission procedure](CONTRIBUTING.md#pull-requests).
