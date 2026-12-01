# Nim Examples

- [`consumer/`](consumer/): deterministic allow/deny governed tool path with an
  explicit tool scope and policy.
- [`live-model/`](live-model/): OpenAI-compatible adapter with a `get_time` tool.
- [`identity-policy/`](identity-policy/): trusted principal binding and
  pre-effect denial.
- [`hitl/`](hitl/): human approval, edited-argument reauthorization, and a
  deterministic self-check.
- [`checkpoint/`](checkpoint/): checkpoint allowlist round trip.
- [`session-checkpoint/`](session-checkpoint/): multi-turn history save, reload,
  and continue.
- [`event-sink/`](event-sink/): lifecycle and tool events.
- [`provider-fallback/`](provider-fallback/): fallback after a primary model
  failure.
- [`retry/`](retry/): bounded retry for transient model failures.
- [`streaming/`](streaming/): incremental chunk assembly.
- [`structured-output/`](structured-output/): JSON Schema validation.
- [`mcp/`](mcp/): caller-owned MCP-shaped transport.
- [`service/`](service/): embedded service boundary.
- [`remote-workspace/`](remote-workspace/): standard-library client for the
  candidate remote workspace protocol, with shared client scenarios and a
  reference-service conformance run.

Run examples with `nim r --path:language/nim/src <path>` from the repository
root.
