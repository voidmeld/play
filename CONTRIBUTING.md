# Contributing to Play

Thank you for helping improve Play. Play supplies typed, deterministic game systems for Luau and Roblox.

## Setup

Install [Rokit](https://github.com/rojo-rbx/rokit), then install the pinned tools from the repository root:

```console
rokit install
lute setup
lute pkg install --vendor
```

## Rules

Apply the [agentic standard](https://github.com/voidmeld/execute/blob/main/docs/AGENTIC-STANDARD.md) to every instruction file.
Run `lute run tools/check-agentic.luau` after editing one.

Consumers own configuration, content, authority and native operations.

Find the affected area in [the API](docs/api.md), then read its linked specification and current consumers.
Read only the next required contract. For a first use, follow the [quickstart](docs/quickstart.md).
Then follow a [genre example](docs/spine.md), such as the [MMORPG example](docs/examples/mmorpg.md).
Run `lute run examples/world/run.luau` for its server and three simulated client screens;
the demo and persistence scenarios are in the Gate manifest.

- Keep core rules deterministic. Inject clocks, observations and host operations.
- Keep consumer identities, content, credentials and destinations in the consumer.
- Keep UI dependencies in examples. Core, kernel, Roblox and world runtime surfaces must stay UI independent.
- Start every maintained Luau file with `--!strict`. Use no explicit `any` or type assertions.
- Write tools in Lute Luau. Add no comments except compiler directives and required license notices.
- Change a contract with its consumers. Preserve ownership, refusal meanings and stored schemas.
- Inspect runtime, dynamic, CLI and test consumers before removing a public surface.
- Keep one current contract for each area, on its page under `docs/api`; `docs/api.md` indexes them. The generated `docs/api-signatures.md` supplies declarations only.
- Back each `luau` fragment in the API pages with a file under `examples/snippets`; `lute run tools/check-snippets.luau` runs them.
- Follow the [host operation rules](docs/api.md#host-operations) for committed readbacks and receipts after uncertain writes.

## Check your change

- During edits, use `lute run tools/gate.luau --file src/core/threat/table.verify.luau` or `--tier fast`.
- Use Verify cases. After changing the specification list, run `lute run tools/check-test-manifest.luau --write`.
- After changing declarations, run `lute run tools/generate-api.luau --write`. Review the hand-written contract too.
- If the `bloat` check fails, shorten or split the file. Lower a ratchet in the [bloat policy](tools/bloat.policy) when its file shrinks. Explain each raised number in the pull request.
- Put each example at `examples/<name>/run.luau`; the `examples` producer runs every one. List it in the [example index](examples/README.md).
- Commit the candidate. Run `lute run tools/gate.luau` on the clean HEAD, including the fresh-clone check.
- Do not change verified bytes before integration. Reuse evidence while its inputs remain unchanged.
- Read [validation](docs/validation.md) only for setup, selectors or failure diagnosis.
- Select cases by name with `--name <text>`.

## Pull requests

Use a pull request to `main` and the required `Gate` check.
Do not push directly to `main` or bypass a failed check.
Publish, repin and check affected consumers together under their owner's authority.
Use author and committer `voidmeld <158495725+voidmeld@users.noreply.github.com>` without attribution trailers.
Keep each pull request to one coherent change.
Follow the [pull request template](.github/pull_request_template.md).
A list of changed files is not a description.

## Reporting issues

Open a GitHub issue with the steps to reproduce, the result you expected and the result you saw.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
