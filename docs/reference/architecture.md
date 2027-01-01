# PRAXO-CORE Architecture

For the active execution contract, see [Execution Contract Evolution](contract-evolution.md).
It defines governed defaults and per-SDK adoption; each SDK claims support only
through its own conformance and release binding.

[Portable Configuration Design](portable-configuration.md) proposes a separate,
language-neutral assembly layer with experimental loaders, not a supported config
format or runtime-selection CLI. [Configured Service Design](configured-service.md)
places an optional HTTP boundary above that assembly; its unified API and
independent UI are long-term, post-1.0 proposals, not shipped interfaces. The
participating implementations must first meet their applicable 1.0/stable baseline;
Go stays on v2. No new service or UI implementation is part of current stabilization.

The existing primary path is embeddable: an application constructs and injects
native framework instances and host-owned dependencies through idiomatic APIs.
Neither portable configuration, an HTTP host, nor a shared UI is required.

## Configuration And Service Boundary

One portable definition describes one Agent. A host-owned catalog can select
multiple definitions in one backend process; single-service hosting is a catalog
with one entry, using the same proposed API and explicit `serviceId`. Deployment
settings, tenant authorization, binding sets, and credentials remain outside the
portable definition. Do not add `agents` or `services` to its current schema.

Each run pins an immutable effective configuration revision. Assemblies isolate
bindings and owned resources; candidate preflight precedes extension installation,
activation, and publication. Reload changes only new runs for the selected
service; old resources drain after in-flight users finish. In-process separation
is not a tenant sandbox or a guarantee of rollback of remote effects.

A versioned service adapter maps common HTTP requests, results, errors, and events
to each native Framework Implementation. It does not route every language through
Go. The reusable UI belongs in an independent client project; neither Core nor
backend startup depends on its build. Product-specific administration stays in
the product. See the service design for proposed interfaces and acceptance limits.

## Layers

```text
Agent loop
  -> model abstraction
  -> tool registry
  -> runtime plugin plane (manifest, hosts, bridges, TCK)
  -> policy hook
  -> event sink
  -> memory store
  -> checkpoint store
  -> sandbox
  -> scheduler contract
  -> HTTP client
```

The agent loop depends only on the interfaces it needs. Plugin hosts, HTTP
clients, schedulers, and sandboxes are adapters supplied by the product or an
external integrator.

## Agent Loop

The kernel keeps [Standard Embedding and execution profiles](execution-profiles.md)
separate from implementation layers. Governed and embodied requirements are
integration acceptance designs, not alternate agent loops. Product assembly must
enforce mandatory controls before model/tool access; actual Effect PEPs own
business commit and remote revocation constraints. Existing `agent.Profile`,
model provider profiles and workspace profiles do not attest to these requirements.

1. Start a run, apply run middleware, and emit `run.started`.
2. Build the prompt from the system prompt, recalled memory, skills, session
   messages, and the user prompt.
3. Per step:
   - authorize model generation;
   - compact the prompt when a `ContextBudget` is configured;
   - run model middleware and call the model with retry;
   - enforce the token budget;
   - append the assistant message.
4. If the model requests tools:
   - authorize each tool call;
   - run approval/interrupt handling and tool middleware;
   - invoke tools (optionally in parallel) and append results;
   - emit tool events and continue.
5. On a final answer, write the memory record, emit `run.completed`, and return.
6. Fail closed on policy denial.
7. Stop at `MaxSteps`, `MaxTokens`, or `ErrContextBudget`.

## Context Management

Context is managed in layers:

- `Options.MemoryFiles` loads `AGENTS.md` content into the system prompt at
  construction time, bounded by `MaxAgentsMDBytes`.
- `Options.Recall` is opt-in. Supplying `Options.Memory` without `Recall: true`
  performs memory writes but does not inject records into the prompt. Recalled
  records are labeled as untrusted historical data, never system instructions.
  Other Core SDKs currently expose memory stores without automatic recall.
- `ContextBudget` deterministically keeps recent turns and tool-call/result
  pairs under an estimated token bound.
- `ContextCompactor` can summarize older turns before the deterministic pass;
  `ModelSummarizer` is the built-in model-backed implementation.
- `Offloader` replaces tool results above `OffloadThresholdBytes` with a
  caller-owned reference before they enter the prompt.
- `Options.PromptCache` supplies a provider-neutral `model.CacheHint` for stable
  prefixes; providers may translate it to their cache-control mechanism.

Compaction and offload are observable through `Hooks.OnCompaction` and
`Hooks.OnOffload`.

## Harness Profiles and Evaluation

- `model.ProviderProfile`/`ProfileRegistry` describe context windows, output
  limits, tool/stream/cache support, and tool-call format by model prefix.
- `agent.RubricMiddleware` evaluates a completed run with an `Evaluator` and
  fails the run below `Rubric.PassScore`.
- `sandbox.Interpreter` is the optional in-process script seam; products supply
  the runtime (for example QuickJS) when they need one.

## Agent Package Layout

- `pkg/agent` keeps `Agent`, `Options`, `New`, `Run`, and compatibility aliases.
- Capability subpackages: `types`, `context`, `delegation`, `evaluation`,
  `hitl`, `stream`, and `middleware`.
- The root aliases preserve `agent.*` source compatibility; new capabilities
  live in the matching subpackage.

## Agent Middleware Parity

- `StructuredOutput` binds a JSON schema through provider response format or a
  virtual tool, validates the final output, and optionally repairs it.
- `ToolSelectionMiddleware` narrows advertised tools per run;
  `ModelToolSelector` is the built-in model-backed selector.
- `PIIMiddleware` redacts message content, historical tool-call arguments, and
  tool results before they enter the prompt. Live invocation arguments, errors,
  and event payloads remain product-owned.
- `FallbackModel` retries a failed primary model call on a fallback model.
- `CallLimitMiddleware` bounds per-run model and tool calls.
- `ContextEditingMiddleware` clears old tool results without dropping
  message pairs.
- `TodoTool`/`TodoMiddleware` provide `write_todos` planning state and prompt
  injection.
- `pkg/tool.Retry` retries failed tool invocations with the same policy shape.

## Human-in-the-Loop Decisions

- `InterruptDecision` supports approve, edit, reject, and respond.
- `Options.OnInterruptDecision` takes precedence over the legacy boolean
  `OnInterrupt`; edit replaces tool arguments, respond skips execution and
  feeds the human response back to the model.
- Shell sessions, execution policies, and MCP elicitation remain product-owned
  responsibilities; the core only owns the decision contract.

## Runtime Interoperability

- `OnStream` emits typed `StreamPart` projections: values, updates, messages,
  tasks, debug, and checkpoints.
- Stream consumers can persist or forward projections without parsing the
  event sink.
- Session-level resume is expressed by pre-populating `Session.Messages`;
  durable checkpoint storage remains a product concern.
- Graph execution remains RHEOVELA-owned; the core stream is the agent-node
  boundary, not a LangGraph-compatible projection runtime.

## Delegation

- `pkg/agent/governeddelegation` is the public governed delegation engine
  (`Node`, `Manager`, `Handle`): launch, wait, cancel and bounded close with
  inherited policy, narrowed tool scope, shared count budgets and bounded depth.
- `contract04` re-exports the same governed facade for contract `0.4.0`.
- Shared delegation data contracts remain in `pkg/agent/delegation`; the legacy
  ungoverned `SubagentManager` symbols were removed in Go on 2026-12-30 under
  the named compatibility exception and remain only in other language
  implementations.
- `SubagentIsolated` starts a child with only the request context;
  `SubagentFork` carries the parent message history.

## Virtual Filesystem

- `pkg/vfs` defines the backend contract (`Stat`, `Read`, `Write`, `List`,
  `Delete`, `Glob`, `Grep`) and an optional `Executor`.
- `pkg/vfs/localfs` confines all paths to one root and rejects traversal,
  sibling prefixes, and symlink escapes.
- `pkg/vfs/vfstools` exposes the backend as `fs.*` tools for the agent loop.

## Plugin Plane

The plugin plane is split at a contract boundary:

- `pkg/plugin` owns Manifest v1, contract kinds, lifecycle, guarded registry,
  scope, limits, and telemetry.
- `pkg/plugin/host/{process,wasm}` own the host implementations and platform
  supervisors.
- `pkg/plugin/bridge` maps a host to `tool.Tool`, `model.Model`, `policy.Hook`,
  `memory.Store`, and `sandbox.Sandbox`.
- `pkg/plugin/tck` asserts lifecycle, registry, framing, timeout, cancellation,
  capability denial, and the not-active gate.

Products own materialization, signature trust, SBOM/evidence, and rolling
updates. The framework never imports product governance.

## Design Rules

- Interfaces first; concrete integrations are adapters.
- No provider credentials in the framework.
- No tenant data in logs.
- No AGPL imports.
- Every exported behavior has a test.
- Event and policy errors propagate; they are not silently dropped.

## Language Boundary and Shared Contract

Go remains the reference implementation. The contract is defined in `spec/` and
enforced by a shared conformance suite. Go, Python, TypeScript, and Java have
full twenty-scenario behavior coverage; Rust, R, and C# are also
scenario-isolated Core implementations:

```text
spec/                    normative contract and vectors
  wire/                  JSON field names, events, errors, plugin envelopes
  vectors/               language-neutral behavior fixtures
  parity.md              Go symbol -> Core symbol inventory
        |
        +-- Go reference implementation (pkg/..., immutable surface)
        +-- Python Core
        +-- TypeScript Core
        +-- Java Core
        +-- Rust Core
        +-- R Core
        +-- C# Core
```

The contract has four layers:

| Layer | Identical across languages | Enforced by |
| --- | --- | --- |
| Wire | yes, byte-for-byte | wire fixtures and snapshot tests |
| Behavior | yes, observably | conformance vectors |
| API surface | one-to-one, idiomatic names | parity linter |
| Conformance | one suite | each Core implementation's CI job |

Source APIs are mapped, not copied. Go interfaces become language-native
interfaces and protocols; `context.Context` becomes the language cancellation
primitive; sentinel errors become stable exception classes. Concrete adapters,
helpers, and package internals are not part of the contract.

Behavior evidence is separate from contract delivery form and has no capability
tier. The wired set runs the twenty Behavior Lab scenarios. Some implementations
provide scenario-isolated evidence; others use native-suite coverage. Missing
coverage is recorded as `unsupported`, not as parity. Other declared
implementations remain outside the current lab program.

A wire rename, event change, stream-kind change, or plugin envelope change is
breaking for every Core implementation, even if only one Core implementation ships it. See
[Multilingual Core design](../contributing/core-design.md) and the
[Core support policy](../languages/support.md).

## Concurrency

The framework is stateless per run. Callers may run multiple agents
concurrently. Shared adapters must provide their own synchronization. Tool
calls within one model response may run concurrently when `MaxParallelTools > 1`
while preserving message order.
