# Adoption Guide

This guide is for teams evaluating or integrating PRAXO-CORE. It covers the
evaluation path, a minimal prototype, production checks, and common pitfalls.

## 1. Evaluate

PRAXO-CORE is a good fit when you need:

- an agent framework with explicit policy, sandbox, checkpoint, memory, and
  event boundaries
- provider-neutral contracts with optional in-tree adapters; your product still
  owns credentials, routing, and external services
- an MIT-licensed framework you can embed without AGPL obligations
- reusable integration boundaries for your own services or optional AxisVela integrations

Choose a Framework Implementation for your language. Available adapters and
examples reduce the wiring for models, tools, MCP, and telemetry. You can also
combine the framework with a database, workflow runtime, or sandbox service;
it does not need to replace them. See [when to use it](when-to-use.md),
[scope boundaries](when-not-to-use.md), and [reference applications](reference-applications.md).

## 2. Build a 30-Minute Prototype

Start with Standard Embedding: one model, one low-risk tool, explicit policy and
tool scope, and an allow/deny test. The prototype does not require a full platform
or an advanced profile. When the task needs stricter governance or embodied
integration, review the [integration levels](../reference/execution-profiles.md)
and their separate acceptance criteria.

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
   go get github.com/axisvela/praxo-core-go/v2@v2.22.0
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

This prototype uses the legacy named `AllowedTools` form, which is supported by
the current `v2.22.0` package and names the registered tool via the `tool.Tool`
interface's `Name() string` method. Current governed source also provides the
explicit `Scope` API; this minimal example keeps the legacy form and the explicit
policy hook. Replace `AllowedTools` with an explicit `Scope` when adopting current
governed defaults.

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
