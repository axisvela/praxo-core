# Independent Elixir Consumer

This module uses published Hex `praxo_core` `0.14.0` and verifies an allow/deny
governed tool path without local replacements.

Release preparation built the Hex package with `mix hex.build --unpack`,
compiled the unpacked artifact in an isolated temporary directory, and ran allow,
Policy-deny, and missing-Policy scenarios against it with no checkout load path.

```bash
mix deps.get
mix run test_starter.exs
```

For a source checkout without Hex:

```bash
elixir -pa language/elixir/build/ebin test_starter.exs
```

The starter uses a deterministic model. It does not prove live provider behavior,
authentic identity, durable approvals, or production readiness.
