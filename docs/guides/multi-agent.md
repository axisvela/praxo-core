# Multi-Agent Patterns

PRAXO-CORE has a single-agent execution loop and asynchronous subagent
delegation. The core does not ship a graph, handoff, supervisor, shared-state,
or agent-registry runtime; the optional module below provides in-process
supervisor and sequential composition without durable workflow semantics.

## What Is Built In

- `pkg/agent/governeddelegation` (`Node`, `Manager`, `Handle`): governed launch, wait, cancel and close with policy inheritance, narrowed scope, shared budgets and bounded depth
- `SubagentIsolated`: child receives only the request context
- `SubagentFork`: child receives the parent message history
- Terminal tasks are not changed by `Cancel`; only running tasks accept `Update`
- `SubagentRunner`: product-owned interface for executing a child run
- `flow.Chain` and `flow.Parallel`: generic runnable composition
- Parallel tool execution inside one agent step

## Application-Level Delegation Governance

The legacy ungoverned named `SubagentManager` managers were removed on 2026-12-30 from Go and the 14 implementations that exposed them (Python, TypeScript, Java, Rust, C#, PowerShell, PHP, Swift, D, Dart, Delphi, Elixir, Ruby, V); apart from each implementation's governed delegation entry point (see the delegation matrix; entry names and serial/threaded forms vary), shared `SubagentRunner` DTO contracts and bare `subagent_run` low-level helpers do not inherit or narrow authority by themselves. Before launching a child on such a low-level non-governed seam, the application must:

- compute the child tool scope as a subset of the parent's delegable scope;
- compose the parent policy with the child policy so both must allow;
- share one cumulative tool/effect budget across siblings;
- cap child count and depth;
- propagate cancellation and deadlines to child contexts;
- reauthorize final tool arguments after middleware, HITL edits, or hooks.

The Go `language/go/examples/multiagent/governance_test.go`, Python
`language/python/examples/advanced-delegation/test_governance.py`, TypeScript
`language/typescript/examples/advanced-delegation/governance.test.js`, Java
`language/java/examples/advanced-delegation/src/main/java/advanceddelegation/GovernanceSelfTest.java`,
C# `language/csharp/examples/advanced-delegation/GovernanceSelfTest.cs`, Rust
`language/rust/examples/advanced-delegation/src/governance_main.rs`, and R
`language/r/examples/advanced-delegation/test_governance.R` demonstrate these
negative checks. The implementations C, C++, Fortran, COBOL, PHP, Ruby,
Elixir, Erlang, and Lua add the same checks in their native test suites or
example directories, so all sixteen wired languages have application-level
negative checks. They are application-level examples, not a Core delegation
profile or a public API guarantee. Unknown effects, durable workers, and
cross-service budgets remain application responsibilities.

## What Is Not Built In

- graph and subgraph execution
- supervisor and handoff orchestration
- shared state or blackboards
- agent registry and dynamic routing
- durable workflow recovery and graph-level interrupts

For durable graph execution, use RHEOVELA or the product runtime. The core keeps
the agent-node/session/stream boundary and does not grow a competing graph
engine.

## Example

[`language/go/examples/multiagent`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/multiagent)
runs two subagents asynchronously, aggregates their outputs, and cancels a slow
task.

```go
root, err := governeddelegation.New(ctx, model, tools, delegable, ceiling, policyHook, governeddelegation.Limits{
    ChildRuns: 4, ModelCalls: 8, ToolCalls: 2, MaxDepth: 1,
})
manager, err := governeddelegation.NewManager(root, 2, 4)
handle, err := manager.Launch(manager.Root(), "find the status", []string{"research"}, nil)
done, err := manager.Wait(ctx, handle)
```

The framework owns scope narrowing, policy inheritance, shared budgets, depth
and task state; the product owns the model, tools, policy hook and runner.

[`language/go/examples/representative-chain`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/representative-chain)
runs a real local model through an MCP tool, final-argument authorization,
governed child delegation, OTel spans, and Harmovela events, then checks a
denied edit for zero effects. It skips when `PRAXO_OLLAMA_MODEL` is unset.
Deterministic counterparts exist for the other Core SDK languages under their
representative-chain examples or native test suites.

## Optional Composition Module

[`adapters/multiagent`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/multiagent)
manages runner workers without the removed legacy manager:

- `Supervisor.Run` launches workers in parallel and aggregates outputs.
  `MaxConcurrency` caps how many run at once.
- `Supervisor.Sequential` passes each output to the next worker as
  `Context["previous"]`.
- Completion is event-driven through worker results; the supervisor
  does not poll.
- Timeouts cancel outstanding child contexts and return `ErrTimeout`.

It is not a graph or durable workflow runtime and does not change the core API.

## Durable Orchestration with RHEOVELA

Use RHEOVELA when the workflow needs durable graph/subgraph execution, recovery,
leases, or graph-level interrupts. PRAXO-CORE supplies the agent session and
stream boundary; RHEOVELA owns the graph.

[`language/go/examples/ecosystem-sdk`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/rheovela)
contains a `rheovela.Runner` recipe:

```go
runner := rheovela.Runner{
    Client:    rheovela.NewClient("http://127.0.0.1:8080"),
    Workflow:  "agent",
    ProjectID: "proj",
    Actor:     "agent-1",
}

instance, err := runner.Start(ctx, session)
err = runner.Step(ctx, instance.InstanceID, "advance", "review")
audit, err := runner.Audit(ctx, instance.InstanceID)
```

### Boundary Checklist

- PRAXO-CORE does not define graph nodes, edges, subgraphs, or graph interrupts.
- RHEOVELA owns graph execution, durable recovery, leases, and routing.
- PRAXO-CORE exposes the agent node/session/stream contract only.
- The product owns task stores, credentials, authorization, and audit retention.
- Use `adapters/multiagent` only for in-process supervisor/sequential delegation.
- Do not claim durable execution for legacy delegation managers or `adapters/multiagent`.

## Choosing a Pattern

| Need | Pattern |
| --- | --- |
| Small number of async child tasks | `contract04` governed delegation (Go: `pkg/agent/governeddelegation`) |
| Parent history inherited by child | `SubagentFork` |
| Isolated child context | `SubagentIsolated` |
| Generic sequential/parallel functions | `flow` |
| Durable graph, recovery, interrupts | RHEOVELA |

## Boundaries

- Subagents are child runs, not a multi-agent graph runtime.
- The example is a deterministic demonstration, not production validation.
- PII, credentials, policy, and event sinks remain product-owned per child run.
- Cancellation and failure must be handled by the caller; the manager records
  state and cancels the child context.
