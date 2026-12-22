# Quickstart

Run one deterministic fixture before binding a native host.

## Prepare the tools

1. Install the versions in [rokit.toml](../rokit.toml) with `rokit install`.
2. Put Rokit's `bin` directory on `PATH`.
3. Run `lute setup` from the repository root.
4. Run `lute pkg install --vendor` to install the development dependencies into `.lpm/`.

## Select and replace state

Run the [complete example](../tools/quickstart.luau):

```console
lute run tools/quickstart.luau
```

The fixture selects a target, applies a takeover and checks a taunt.
It also checks pruning with a supplied clock. It needs no engine or external service.
The expected output is `Threat: takeover, taunt and host pruning passed at t=1`.

The public core entry exposes its components. The [README example](../README.md#example) uses the same rules without the fixture host.
The caller installs each returned state. The rules do no host work.
Run the success and boundary cases with:

```console
lute run tools/gate.luau --file src/core/threat/table.verify.luau
```
