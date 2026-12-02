# Erlang Examples

- [`advanced-delegation/`](advanced-delegation/): application-level governed
  parent/child delegation.
- [`consumer/`](consumer/): deterministic allow/deny governed tool path.
- [`live-model/`](live-model/): OpenAI-compatible endpoint with one `get_time`
  tool over the OTP `httpc` client.
- [`hitl/`](hitl/): approval and edit-reauthorization for a write tool.
- [`session-checkpoint/`](session-checkpoint/): multi-turn history save, reload,
  and continue.
- [`checkpoint/`](checkpoint/): checkpoint allowlist round trip.
- [`event-sink/`](event-sink/): lifecycle and tool events.
- [`identity-policy/`](identity-policy/): trusted principal and policy denial.
- [`mcp/`](mcp/): stdio MCP client with a deterministic server.
- [`provider-fallback/`](provider-fallback/): fallback model after a primary
  failure.
- [`representative-chain/`](representative-chain/): deterministic MCP, governed
  child delegation, OTel/Harmovela events, and edited denial.
- [`retry/`](retry/): retry transient model failures.
- [`service/`](service/): application-owned HTTP service shape.
- [`streaming/`](streaming/): streaming callbacks.
- [`structured-output/`](structured-output/): JSON Schema validation.
- [`remote-workspace/`](remote-workspace/): OTP `json`/`httpc` client for the
  candidate remote workspace protocol, with shared client scenarios.

The deterministic examples run against the compiled runtime in
`language/erlang/build/ebin`.
