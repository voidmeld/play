# Validation

[Return to Play](../README.md).

## Tools

Follow [tool setup](quickstart.md#prepare-the-tools) first. [rokit.toml](../rokit.toml) pins Lute, StyLua and luau-lsp.
Set `ROKIT_ROOT` to your Rokit directory.
Put its `bin` directory first on `PATH`.

## During changes

Run the fast gate:

```sh
lute run tools/gate.luau --tier fast
```

The fast gate checks types, the test manifest, specification style, boundaries, source origin, exports, comments, format, and lint.
It also checks for game data in shared code and runs the specifications and Verify checks.
The fast gate excludes the war benchmark and the clean clone check.

The `game-canon` producer checks runtime modules, specifications and fake hosts for adopter-specific
world, faction, class and group identities. It also checks `examples/world`, including its scenario.
Use neutral fixture identifiers; keep adopter content in the adopter.

The `examples` producer runs the quickstart and every `examples/<name>/run.luau`.
Each example prints one line that says what passed:

```sh
lute run tools/run-examples.luau
```

Each area in [the API](api.md) links an executable Verify example and its focused command.

### Documented fragments

The `snippets` producer is [check-snippets](../tools/check-snippets.luau).
It reads `README.md`, the consumer skill and every Markdown file under `docs`, except the generated [signature appendix](api-signatures.md):

```sh
lute run tools/check-snippets.luau
```

Every `luau` fence is one of two kinds. The non-blank line before the fence says which:

| Kind | The line before the fence | What the check proves |
| --- | --- | --- |
| Linked fragment | Links one file under `examples`: a snippet, or a file of an example that has a `run.luau` | The fence holds whole, contiguous lines of that file, and those lines ran |
| Fragment that is not run | Says `not run` and names the fragment in backticks after the word fragment | The name is on the allow-list for that document and is used once, and the fence parses as Luau |

- Open the fence with `luau` and nothing else. A `lua` fence, another spelling and an empty fence fail.
- Use a fragment that is not run only for code that cannot run under Lute, such as an engine script or a manifest template.
- Write its line like this: "The engine fragment `engine-host` is not run by the snippet check:".
- A name is lower-case words joined by hyphens. Add it with its document to `UNRUN` in the tool.
  A listed name that no document uses fails, and so does a name that two fences use.
- To prove a linked fragment, the check copies its example folder under `.lute`, adds a marker after the fragment and runs the copy.
  A snippet runs by itself. Any other example file runs through the `run.luau` beside it. The check removes the copy.
- The marker follows the statement that holds the fragment's last line.
  When that statement is a `return`, `break` or `continue`, the marker goes directly before it.
- A fragment in a branch that never runs, after a `return` or in a function that nothing calls fails.
- Every file under `examples/snippets` must run, and at least one fragment must show it.

### Generated signatures

The hand-written [API reference](api.md) owns usage, returns and failures.
The [signature appendix](api-signatures.md) comes from parsed declarations and public operations.
After changing an exported type, function signature or returned operation, refresh that page:

```sh
lute run tools/generate-api.luau --write
```

`lute run tools/generate-api.luau` checks freshness without writing. The `api-reference`
gate producer runs this check. Core system entries are `src/core/<system>.luau`, with an
exported `API` type and component-prefixed aliases for their exported types. Existing
component imports remain compatible. Domain helpers live under `src/core/internal`;
shared value operations live only at `src/kernel/value`. Kernel boundary checks reject
imports from domain, native host, client and verification layers.

### Focused checks

For a focused check, select a producer:

```sh
lute run tools/gate.luau --only spec-style
```

Use `--file path.verify.luau` to select a specification file.
Use `--name text` to select cases by name.
Use Verify cases for tests.
After you add or remove a specification file, update the manifest:

```sh
lute run tools/check-test-manifest.luau --write
```

Create the BDD interface with `Bdd.create`.
Declare `local describe, it, expect` once in each specification.
Use dot calls for case registration.
Do not use context expectations or dotted `Test.it`, `Test.expect`, and `Test.describe` calls.
The style check includes untracked specifications.
For tests of Verify's raw harness API, use `specStyle.exclude` in `tools/checks-config.luau`.

## Before integration

Commit the candidate before the full gate.
Run the full gate on the clean HEAD:

```sh
lute run tools/gate.luau
```

The full gate includes a fresh clone check.
Make sure this check passes before integration.
Do not change verified bytes after the gate.
Reuse evidence while its inputs stay the same.
Follow the integration rules in `AGENTS.md`.
