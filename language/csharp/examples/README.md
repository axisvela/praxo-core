# C# Examples

- [`consumer/`](consumer/): published NuGet `Praxo.Core==0.11.1` starter with
  deterministic allow/deny checks.
- [`live-model/`](live-model/): published NuGet package connected to an
  OpenAI-compatible endpoint through `get_time(zone)`.
- [`hitl/`](hitl/): approval and edit-reauthorization for a write tool.
- [`structured-output/`](structured-output/): published NuGet
  `Praxo.Core==0.11.1` with validated JSON output and a deterministic
  `--test` mode.
- [`mcp/`](mcp/): in-process MCP client with a deterministic `--test` mode.
- [`provider-fallback/`](provider-fallback/): fallback model after a primary
  failure, with a deterministic `--test` mode.
- [`event-sink/`](event-sink/): lifecycle and tool events through `MultiSink`
  and `FilterSink`, with a deterministic `--test` mode.
- [`streaming/`](streaming/): delta callbacks that reconstruct the final output,
  with a deterministic `--test` mode.
- [`checkpoint/`](checkpoint/): application-owned checkpoint storage with
  allowlisted payload encoding.
- [`session-checkpoint/`](session-checkpoint/): multi-turn history save, reload,
  and continue.
- [`retry/`](retry/): retry transient model failures with bounded attempts and
  a deterministic `--test` mode.
- [`identity-policy/`](identity-policy/): bind a trusted principal to policy and
  reject effects before execution.
- [`service/`](service/): standard-library HTTP service with principal, tenant,
  policy, introspection, revocation, OIDC/JWKS, and a deterministic `--test`
  mode.
- [`remote-workspace/`](remote-workspace/): standard-library client for the
  candidate remote workspace protocol, with shared client scenarios and a
  reference-service conformance run.

The example installs a published package. It does not require a repository
checkout or a project reference replacement.
