# Julia Examples

- [`consumer/`](consumer/): deterministic allow/deny governed tool path with an
  explicit tool scope and policy.
- [`live-model/`](live-model/): OpenAI-compatible adapter with a `get_time` tool.
- [`identity-policy/`](identity-policy/): trusted principal binding and
  pre-effect denial.
- [`checkpoint/`](checkpoint/): checkpoint allowlist round trip.
- [`session-checkpoint/`](session-checkpoint/): multi-turn history recovery from
  an in-memory checkpoint store.
- [`hitl/`](hitl/): human approval, edit, reject, and respond decisions for a
  write tool.
- [`event-sink/`](event-sink/): lifecycle and tool events.
- [`provider-fallback/`](provider-fallback/): fallback after a primary model
  failure.
- [`retry/`](retry/): bounded retry for transient model failures.
- [`streaming/`](streaming/): incremental chunk assembly.
- [`structured-output/`](structured-output/): JSON Schema validation.
- [`mcp/`](mcp/): caller-owned MCP-shaped transport.
- [`service/`](service/): embedded service boundary.
- [`jump-optimization-agent/`](jump-optimization-agent/): JuMP + HiGHS fixed
  production-allocation solve with a review-only plan draft; not arbitrary
  model execution. It has its own project and dependency set.

Run self-contained examples with `julia --project=language/julia language/julia/examples/<name>/<file>.jl`
from the repository root. The JuMP example uses its own project; see its README.
