# Adoption Guide

This guide is for teams evaluating or integrating PRAXO-CORE. It covers the
evaluation path, a minimal prototype, production checks, and common pitfalls.

## 1. Evaluate

PRAXO-CORE is a good fit when you need:

- a governed agent kernel with explicit policy, sandbox, checkpoint, memory, and
  event boundaries
- provider-neutral contracts with optional in-tree adapters; your product still
  owns credentials, routing, and external services
- an MIT-licensed framework you can embed without AGPL obligations
- first-class seams for the AxisVela ecosystem

The current scope is broader than the initial Go-only kernel: more than thirty
Core entries share the contract, several Cores provide native OpenAI-compatible,
Anthropic, and Gemini adapters, and optional MCP, A2A, OpenTelemetry, and
Harmovela integrations exist. It is still not a hosted agent service, a model
provider, a vector database, or a turnkey chat UI. If you need one of those, or a
durable graph runtime, see
[When Not to Use PRAXO-CORE](when-not-to-use.md) before investing in a prototype.

## 2. Build a 30-Minute Prototype

Choose the [integration level](../reference/execution-profiles.md) explicitly:
Standard Embedding is available today; Governed Execution Profile defines an
acceptance design with partial integration evidence, including a mandatory
product entry before model/tool access; Embodied Integration Profile is a
proposed design for the AKROVELA pilot, with local P1/F5 and E1-E8 gates passing
but no accepted P2/P3 run. The prototype below does not implement or certify any
profile. Adding Policy alone is insufficient.

First run the [independent Go consumer](consumer-go.md) to verify the published
package and allow/deny behavior without a model service. The endpoint prototype
below is the next step, not a complete standalone application.

Python applications can start with the [independent Python consumer](consumer-python.md).
TypeScript applications can start with the
[independent TypeScript consumer](consumer-typescript.md). Java applications can
start with the [independent Java consumer](consumer-java.md).

Use Go `1.26.11`, the tested CI and release toolchain. The root `go.mod`
declares `1.25.0`, but that declaration is not a guarantee that all optional
modules or security fixes are supported on that toolchain.

1. Add the module:

   ```bash
   go get github.com/axisvela/praxo-core/v2@v2.14.0
   ```

2. Use the OpenAI-compatible adapter with Ollama or a hosted endpoint:

   ```go
   adapter := openaicompat.Adapter{
       BaseURL: "http://localhost:11434/v1",
       Model:   "llama3.2",
   }
   ```

3. Register one tool and create the agent:

   ```go
   tools := tool.NewRegistry()
   tools.Register(myTool{})

   ag, err := agent.New(agent.Options{
       Model:        adapter,
       Tools:        tools,
       AllowedTools: []string{(myTool{}).Name()},
       MaxSteps:     4,
       Policy:       policy.FuncHook(allow),
       Events:       event.FuncSink(logEvent),
   })
   ```

4. Run a session:

   ```go
   result, err := ag.Run(ctx, agent.Session{
       ID:          "demo",
       TenantID:    "local",
       WorkspaceID: "default",
   }, "Inspect the workspace and summarize it.")
   ```

The [Quickstart](quickstart.md) and [Recipes](../guides/recipes.md) cover runnable
variants.

This prototype remains pinned to `v2.14.0`. The legacy named `AllowedTools` form
is supported by both that package and current governed source; it names the
registered tool via the `tool.Tool` interface's `Name() string` method. The newer
`Scope` API is not available in the pinned package and is intentionally not used
here. Keep the explicit policy hook when moving to current governed defaults.

## 3. Map Your Integration

| Need | Seam | Starting point |
| --- | --- | --- |
| Model access | `pkg/model` | `adapters/openaicompat`, NOETIVELA SDK example |
| Memory | `pkg/memory` | `memory.MemoryStore`, Mnemovela Core example |
| Retrieval | `pkg/retriever` | GNOSIVELA Core example |
| Tools | `pkg/tool` | `tool.Registry`, `tool.Gateway`, MCP adapter |
| Events | `pkg/event` | `event.Sink`, Harmovela publisher |
| Authorization | `pkg/policy` | `policy.Hook`, AEGIVELA |
| Execution | `pkg/sandbox` | `sandbox.Sandbox`, product sandbox |
| Files | `pkg/vfs` | `localfs`, `vfstools` |
| Durability | `pkg/checkpoint` | product-owned checkpoint store |

## 4. Production Checklist

- Keep provider credentials, tenant policy, and trust roots outside the
  framework.
- Make policy fail closed and test a denial path.
- Put shell or network execution behind a sandbox.
- Persist checkpoints for long-running or side-effecting runs.
- Forward events to your observability pipeline.
- Verify plugin signatures, SBOMs, and trust before starting a host.
- Pin the framework version and run the compatibility checks in
  [Compatibility](../project/status/version-compatibility.md).
- Run `GOWORK=off go test -race ./...` in CI.
- Track the [benchmarks](../project/evaluation/benchmarks.md) for regressions.

## 5. Migration Notes

- From LangChainGo, Eino, or ADK: map concepts rather than copying code. PRAXO-
  CORE keeps the loop, provider abstraction, tools, memory, events, policy, and
  plugins as separate contracts.
- v1 consumers should follow the [v2 migration guide](../project/release/migration-v2.md).
- If you need AxisVela integration, start with the
  [ecosystem guide](../integrations/ecosystem.md) instead of adding product-specific code to
  a general-purpose framework.

## 6. Common Pitfalls

- **`model.Request.Model` is empty.** The agent does not set it. Derive provider
  or contract configuration from adapter state, run context, or messages.
- **NOETIVELA SDK is text-only.** Its `ChatResponse` does not expose tool calls.
  Use a custom HTTP adapter for tool calling.
- **MCP auth is session-level.** `tool.Gateway.Execute`'s token argument is
  ignored by the MCP adapter.
- **MCP tool lists are cached.** Call `Refresh` after the server changes tools.
- **GNOSIVELA has no `v3` semver tag yet.** The example pins a pseudo-version.
- **VFS containment is check-then-use.** Add OS-level confinement for high-risk
  workloads.

## 7. Where to Go Next

- [Quickstart](quickstart.md)
- [Recipes](../guides/recipes.md)
- [AxisVela ecosystem](../integrations/ecosystem.md)
- [Comparison](../project/evaluation/comparison.md)
- [Security model](../security/index.md)
- [Reference workspace agent](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/reference)
