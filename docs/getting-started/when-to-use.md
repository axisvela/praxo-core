# When to Use PRAXO-CORE

PRAXO-CORE (praxo-core, praxocore) is an embeddable, MIT-licensed agent framework.
Use it to add model reasoning and controlled tool execution to an application
without building the agent loop yourself. Choose the Framework Implementation
for your language; Go is the reference implementation, not a required runtime
for the other native implementations.

## A Good Fit

| Your task | Why it fits | Start here |
| --- | --- | --- |
| A local assistant or a first agent prototype | Start with a model, a small tool set, and explicit policy; no separate agent platform required | [Quickstart](quickstart.md) |
| Add an agent to an existing web service | Reuse application services, authentication, and persistence as tool boundaries | [Reference applications](reference-applications.md) |
| Draft a ticket resolution, content update, or maintenance proposal | The agent prepares work while tools and approvals control what can happen | [Application catalog](reference-applications.md#web-and-business-applications) |
| Build a knowledge assistant or structured report | Combine retrieval/tools with model output, validation, and event tracing | [Examples](examples.md), [structured output](../guides/structured-output-tutorial.md) |
| Add AI to a native, scientific, or legacy application | Keep computation and domain tools in the existing runtime instead of moving the whole application | [Framework Implementations](../languages/index.md), [native and scientific applications](reference-applications.md#native-scientific-and-existing-hosts) |
| Use models and tools from different services | Provider-neutral contracts and optional adapters let the host choose integrations | [Adapter directory](../integrations/index.md) |
| Build a reusable product foundation | MIT licensing and explicit execution boundaries support application-owned deployment and domain logic | [Adoption guide](adoption.md) |

You do not need every feature. A read-only helper can use one model and one tool;
add streaming, retrieval, delegation, or persistence when the task calls for them.
Check the selected [Framework Implementation](../languages/index.md) for the
features and package version you need.

## You Can Also Use It With Other Systems

Needing a larger system does not automatically rule out the framework:

| Existing system | Where PRAXO-CORE can fit | What stays outside the framework |
| --- | --- | --- |
| Workflow or graph engine | Execute a bounded agent task in one step | Graph state, scheduling, and workflow recovery |
| Search, vector store, or memory service | Use application tools/retrieval adapters to query it | Indexing, data lifecycle, and service operation |
| MCP server or business API | Expose selected operations as policy-controlled tools | Remote server operation and business authorization |
| Sandbox/workspace provider | Connect isolated execution through the available adapter or host binding | Isolation infrastructure and deployment controls |
| Web application or internal platform | Embed agents behind existing routes and services | User interface, identity, domain data, and operations |

The boundary is practical: framework controls cover its own execution path;
external systems retain their own permissions and behavior. See
[integration](../guides/integration.md) and [when another starting point helps](when-not-to-use.md).

## Start Small, Harden to Match the Risk

For a first run, choose a deterministic starter, register one low-risk tool, and
verify one allowed and one denied call. You do not need a vector database,
sandbox fleet, approval service, or distributed recovery system for that exercise.

When the application reaches real users or sensitive effects, add the identity,
approval, persistence, and operational controls relevant to that task. The
[application integration checklist](../guides/application-integration-checklist.md)
helps select them; it is not a requirement to implement every platform feature.

## Choose Your Next Step

- [Quickstart](quickstart.md): run your first agent.
- [Reference applications](reference-applications.md): see complete application-shaped source paths and their scope.
- [Framework comparison](../project/evaluation/comparison.md#compare-within-your-language): compare within your language ecosystem.
- [When not to use it](when-not-to-use.md): choose a different starting point when the main requirement lies elsewhere.
