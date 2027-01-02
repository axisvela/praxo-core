# Adapter Index

PRAXO-CORE keeps Core and optional adapters separate. Core API changes follow the
compatibility policy; optional modules version independently. Source/tag
reconciliation: 2027-01-01, not fresh live-service acceptance.
See the [language matrix](../languages/adapter-status.md) for non-Go implementations.

## Model Adapters

| Adapter | Import | Seam | Status |
| --- | --- | --- | --- |
| OpenAI-compatible | `github.com/axisvela/praxo-core-go/v2/adapters/openaicompat` | `model.Model`, `model.StreamingModel` | in the core module |
| Anthropic | `github.com/axisvela/praxo-core-go/adapters/anthropic` | `model.Model`, `model.StreamingModel` | `adapters/anthropic/v0.1.0` |
| Gemini | `github.com/axisvela/praxo-core-go/adapters/gemini` | `model.Model`, `model.StreamingModel` | `adapters/gemini/v0.1.1` |

The OpenAI-compatible adapter uses only the standard library and works with
Ollama, vLLM, and hosted OpenAI-compatible endpoints. Set `IncludeUsage` for
streamed token usage on endpoints that support it. A stream that ends without
either `[DONE]` or a finish reason is rejected instead of being accepted as a
complete answer. Cached prompt tokens are mapped when the endpoint reports
`prompt_tokens_details.cached_tokens`. Anthropic and Gemini are native adapters
for their respective APIs.

## Tool and Protocol Adapters

| Adapter | Import | Seam | Status |
| --- | --- | --- | --- |
| MCP | `github.com/axisvela/praxo-core-go/adapters/mcp` | `tool.Gateway`, resources, prompts | `adapters/mcp/v0.4.0` |
| OpenTelemetry | `github.com/axisvela/praxo-core-go/adapters/otel` | `event.Sink` | `adapters/otel/v0.2.0` |
| Harmovela | `github.com/axisvela/praxo-core-go/adapters/harmovela` | `event.Sink` | `adapters/harmovela/v0.1.0` |
| A2A | `github.com/axisvela/praxo-core-go/adapters/a2a` | `a2asrv.AgentExecutor` | `adapters/a2a/v0.1.0` |
| Multi-agent | `github.com/axisvela/praxo-core-go/adapters/multiagent` | supervisor and sequential delegation | `adapters/multiagent/v0.2.0` |
| KELIVELA | `github.com/axisvela/praxo-core-go/adapters/kelivela` | VFS, executor, sandbox, workspace session | `adapters/kelivela/v0.1.0` |
| Workspace | `github.com/axisvela/praxo-core-go/adapters/workspace` | workspace provider/session | `adapters/workspace/v0.1.0` |

OpenTelemetry/OTLP lifecycle observation and failure metrics have separate
per-language transport and version boundaries; see the
[OpenTelemetry matrix](../languages/adapter-status.md#opentelemetry).
KELIVELA is an optional service adapter, not built-in isolation; see the
[sandbox matrix](../languages/adapter-status.md#sandbox-kelivela).

The MCP module exposes tools through `tool.Gateway` and provides module-level
helpers for resources and prompts. Use `NewTools` for model-facing registration:
it preserves each server's input schema, unlike the generic
`tool.NewGatewayTools` path. See the
[in-memory resources and prompts example](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem/mcp).
The OpenTelemetry module maps lifecycle events to spans and excludes event data
by default.

The A2A adapter has in-process JSON-RPC and gRPC round-trip tests plus a
[Google ADK Go external-consumer example](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-adk-order-cancellation)
for agent-card discovery, JSON-RPC message exchange, optional bearer
authentication, a two-process loopback run, concurrent consumers, loopback TLS
termination, and cross-origin card rejection. The `enterprise-autonomy`
repository also has direct and LIMENORA-fronted Agent IAM contract examples
combining NOMIVELA, EIDOVELA, AEGIVELA, Google ADK, and PRAXO-CORE. They are not
production, deployed-peer, external gRPC, deployed TLS, or deployed-load
evidence.

The [local IAM run record](https://github.com/axisvela/enterprise-autonomy/blob/f6297d0/examples/a2a-agent-iam-local/RUN-RECORD.md#v2-verification-update)
also records a direct Google ADK -> PRAXO-CORE A2A call using real local IAM
services with `system_api` authorization, and a separate patched AEGIVELA
`serviceAgentApi` v2 decision returning `allow` (policy `v1`). The v2 backend
fixes are recorded in AEGIVELA commit `3ceb44c`. Regenerating the protobuf
descriptors in commit `c14b781` resolved the identity initialization panic; the
uncached full backend test suite, `go vet ./...`, and `go build ./...` now pass.
Database-dependent tests may skip without a configured test database. These
results do not establish end-to-end v2 A2A, instance-lease enforcement, or a real LIMENORA
reverse-ingress route. No framework API or adapter version changes are involved.

## AxisVela SDK Recipes

These recipes live in
[`language/go/examples/ecosystem-sdk`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk)
and are examples rather than published adapter modules.

| Component | Adapter | Seam |
| --- | --- | --- |
| NOETIVELA | `noetivela.Adapter` | `model.Model` |
| Mnemovela | `mnemovela.Store` | `memory.Store` |
| GNOSIVELA | `gnosivela.Retriever` | `retriever.Retriever` |
| AEGIVELA | `aegivela.Hook` | `policy.Hook` |
| LIMENORA | `limenora.Gateway` | `tool.Gateway` |
| RHEOVELA | `rheovela.Runner` | agent session to workflow instance |

Harmovela is a published adapter module rather than a recipe because it uses the
HTTP events protocol directly and does not need the heavier Harmovela Go module.

## Framework Interoperability

- [LangChain and LangGraph interoperability](langchain-interop.md): experimental
  examples with pinned `langchain-core` `1.9.2` message/model mapping and
  `langgraph` `1.2.25` offline node orchestration. Core keeps tool authorization
  and execution; no live provider, deployed graph or checkpointer is verified.

## Conformance Checks

Use `pkg/conformance` to verify an implementation against the public contract
from its own tests:

```go
if err := conformance.CheckVFSBackend(ctx, backend); err != nil {
    t.Fatal(err)
}
if err := conformance.CheckMemoryStore(ctx, store); err != nil {
    t.Fatal(err)
}
```

The checks cover VFS write, stat, read, list, glob, grep, delete, recursive
delete, and `ErrNotFound`, plus memory put, search, session isolation, and
result limits. `CheckEventSink`, `CheckPolicyHook`, `CheckGateway`,
`CheckGatewayExecute`, and `CheckSandbox` cover the other runtime seams.
`CheckModel`, `CheckStreamingModel`, `CheckTool`, and `CheckRetriever` cover
the remaining contracts. Policy, gateway execution, sandbox, model, and
retriever cases are caller-supplied because their behavior is product- and
environment-specific. `Run` executes named checks and reports every failure in
one pass. These checks are additive and do not replace implementation-specific
tests.

## Adding an Adapter

1. Implement the relevant core interface.
2. Keep product Core implementations out of the core module; use a separate module when needed.
3. Add tests, including a conformance assertion such as `var _ model.Model = Adapter{}`.
4. Document the mapping and limitations.
5. Tag optional modules as `adapters/<name>/vX.Y.Z`.

See [Recipes](../guides/recipes.md) for copy-paste examples and
[AxisVela ecosystem](ecosystem.md) for the broader integration map.
