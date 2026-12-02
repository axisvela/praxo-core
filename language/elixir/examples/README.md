# Elixir Examples

- [`consumer/`](consumer/): published Hex `praxo_core==0.11.1` starter with
  deterministic allow/deny checks.
- [`hitl/`](hitl/): approval and edit-reauthorization for a write tool.
- [`session-checkpoint/`](session-checkpoint/): multi-turn history save, reload,
  and continue.
- [`remote-workspace/`](remote-workspace/): OTP `:httpc`/`:json` client for the
  candidate remote workspace protocol, with shared client scenarios.

The consumer installs a published package. The HITL and checkpoint examples run
from the compiled repository source with `-pa language/elixir/build/ebin`.
