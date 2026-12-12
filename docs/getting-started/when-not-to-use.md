# When Not to Use PRAXO-CORE

PRAXO-CORE is an embeddable, MIT-licensed agent framework. It is a good starting
point for model/tool execution inside an application. This page helps identify
tasks where another starting point is simpler; it is not a requirement to build
an entire platform before using the framework.

See [when to use PRAXO-CORE](when-to-use.md) for direct use cases and combinations,
or the [framework comparison](../project/evaluation/comparison.md) for alternatives
in your language ecosystem.

## Current Scope

Framework Implementations provide native agent execution with explicit policy,
tool scope, HITL, checkpoints, and events according to their declared scope.
OpenAI-compatible, Anthropic, Gemini, MCP, and telemetry integrations are available
across multiple implementations. Go is the reference, not the only framework
implementation. Check [your implementation](../languages/index.md) for adapters
and platform support.

## It Is Not a Fit If You Need

Choose another starting point if the main deliverable is:

- a fixed calculation or deterministic script that does not need model reasoning;
- a hosted agent service or visual builder with no application development;
- durable graph orchestration, scheduling, or cross-service transaction management;
- model hosting, a vector database, or an isolation infrastructure product;
- a particular ready-made connector catalog that already solves the task.

This means PRAXO-CORE is not a replacement for those systems. It can still be
used inside them for bounded agent work. A need for a database, workflow, sandbox,
or user interface is not by itself a reason to reject an embeddable framework.

## Choose Another Direction First

| If your primary need is | Start with | Where PRAXO-CORE can still help |
| --- | --- | --- |
| Fixed business rules or numerical computation | Ordinary functions, rules, or batch programs | Interpret results or review exceptions when model reasoning adds value |
| Durable graph/workflow state | A workflow runtime, such as LangGraph in a supported language | Embed a controlled agent in a workflow step |
| A large connector/RAG catalog | An integration-focused framework in your language | Keep an explicit policy/tool execution boundary around selected operations |
| Hosted deployment and administration | A managed agent service; distinguish it from its framework/client libraries | Embed in a host you operate if you later need that control |
| Isolated code execution | A dedicated sandbox/workspace provider | Connect the provider through a supported adapter or binding |
| Long-term memory and retention policy | A memory/data service | Query it through tools or retrieval interfaces |
| A non-Go application | The matching Framework Implementation, not automatically a Go bridge | Run agents natively without migrating the application's business logic |
| A hard-deadline batch | Deterministic processing, with separate exception review | Review exceptions without putting model latency on the primary batch path |

Frameworks such as Google ADK or Microsoft Agent Framework are not automatically
hosted services. Evaluate their deployment options separately. For named
language-specific alternatives, use the [comparison](../project/evaluation/comparison.md#compare-within-your-language).

## What You Must Build

Usually, only the pieces your application needs. The framework supplies the agent
loop and controls; existing adapters, application services, and examples supply
much of the integration wiring.

| Stage | Typical application work |
| --- | --- |
| Local prototype | Select a model or fixture, define a tool, set policy/scope, run allow/deny |
| Read-only application | Bind authenticated users and data access to existing services; choose logging and timeouts |
| Sensitive writes or approvals | Bind approval to the final operation and add the required audit/idempotency checks |
| Durable or multi-tenant deployment | Add storage, recovery, tenant isolation, quotas, and operational controls needed by that deployment |
| Code execution | Select a real isolated runtime and verify its filesystem, network, and resource boundaries |

Do not implement every row for a small helper. The
[integration checklist](../guides/application-integration-checklist.md) and
[security model](../security/index.md) explain when the additional controls matter.
Like other application frameworks, PRAXO-CORE does not by itself guarantee
exactly-once external effects or certify the resulting deployment.

## Migration and Exit Costs

Framework Implementations have their own native APIs and compatibility promises;
shared contracts do not mean source-code or checkpoint interchangeability.
Review the selected implementation's package version, tool bindings, persisted
data, and policy integration when upgrading or switching runtimes. See
[compatibility](../project/status/compatibility-policy.md).

For an existing working agent stack, keep it unless PRAXO-CORE solves a concrete
embedding or execution-control need. You can evaluate one bounded task without
committing to a whole-system migration.

## Decision Checklist

- Does this task benefit from model reasoning or tool selection?
- Do we want agent execution inside our application's language/runtime?
- Does the chosen Framework Implementation provide the adapters and behavior we need?
- Can existing application services provide the required data and permissions?
- Which extra controls are needed for the actual effects, rather than hypothetical platform features?

## If It Is Still a Fit

Run the [quickstart](quickstart.md), then use the [reference application catalog](reference-applications.md)
or [adoption guide](adoption.md). Start small and add the controls appropriate to
the application rather than treating every advanced capability as a prerequisite.
