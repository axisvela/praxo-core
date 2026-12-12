# Framework Comparison

PRAXO-CORE (praxo-core, praxocore) is an MIT-licensed, multi-language agent
framework for embedding model/tool execution in applications. Go is its reference
Framework Implementation, not the boundary of the project. Python, TypeScript,
Java, Rust, C#, and the other declared languages provide Framework Implementations
with their own packages, native APIs, and supported scope.

This page first compares architectural choices, then gives language-specific
selection paths. The [Go comparison](#go) applies to the Go implementation only.
Use the [implementation directory](../../languages/index.md) and
[adapter status](../../languages/adapter-status.md) for the language you will run.

## Positioning

Choose PRAXO-CORE when you want an agent inside your application, with explicit
control over tools, policy, approvals, and execution events. You can start with
a small local assistant and reuse the same framework in a service or product.
AxisVela products are optional, not prerequisites.

| Decision | PRAXO-CORE approach | When another approach helps |
| --- | --- | --- |
| Where the agent runs | Embed a Framework Implementation in your existing language/runtime | A managed service when you want someone else to operate the runtime |
| Models and tools | Provider-neutral interfaces, OpenAI-compatible/Anthropic/Gemini adapters, and optional MCP integration | An integration-heavy framework when its existing connectors match most of your work |
| Execution controls | Policy hooks, explicit tool scope, HITL, checkpoints, and event tracing | A workflow runtime when durable graph state and orchestration are the primary requirement |
| Business integration | Call existing application services and keep their identity and transaction boundaries | A ready-made application when you do not want to build the domain workflow |
| Language choice | Native Framework Implementations plus explicitly identified shared-runtime samples and bridges | A remote agent service when process separation is preferable to embedding |
| Distribution | MIT framework packages with optional adapters | A hosted platform when deployment, administration, and billing are the desired product |

These are complementary choices. A workflow can call an embedded PRAXO-CORE
agent, and that agent can use an existing retrieval or MCP service. Combining
them does not require replacing the rest of your application.

## Compare Within Your Language {#compare-within-your-language}

There is no useful single winner across all runtimes. Compare the Framework
Implementation you would actually install with alternatives in the same
ecosystem. Official project links below were reviewed on 2026-12-12 for
orientation; this is not a performance or security ranking.

| Language/runtime | Selection path | PRAXO-CORE starting point |
| --- | --- | --- |
| Go | [Go comparison](#go): LangChainGo, Eino, Google ADK, Microsoft Agent Framework | [Go Framework Implementation](../../languages/go/index.md) |
| Python | [Python comparison](#python): LangChain/LangGraph and Google ADK | [Python Framework Implementation](../../languages/python/index.md) |
| TypeScript / JavaScript | [TypeScript comparison](#typescript): LangChain/LangGraph and Google ADK | [TypeScript Framework Implementation](../../languages/typescript/index.md); JavaScript consumes it |
| Java / JVM | [Java comparison](#java): LangChain4j, Spring AI, and Google ADK | [Java Framework Implementation](../../languages/java/index.md); Kotlin, Scala, Groovy, and Clojure have shared-runtime samples |
| C# / .NET | [.NET comparison](#dotnet): Microsoft Agent Framework | [C# Framework Implementation](../../languages/csharp/index.md); PowerShell uses the C# runtime, VB/F# have samples |
| Rust, C, C++, Zig, D, Nim, V | [Native-host comparison](#native-hosts): in-process execution versus an external agent service | [Framework Implementation directory](../../languages/index.md#native-implementations) |
| PHP, Ruby, Elixir, Erlang, Perl, Lua, Delphi, Objective-C, Swift, Dart, Haskell, OCaml | [Existing-host comparison](#existing-hosts): native application integration versus a sidecar or service | [Reference applications](../../getting-started/reference-applications.md) |
| R, Julia, MATLAB, Octave, Fortran, COBOL | [Scientific and batch comparison](#scientific-and-batch): local computation with agent review versus remote orchestration | [Framework Implementation directory](../../languages/index.md#native-implementations) |

### Go {#go}

The Go Framework Implementation provides the model/tool loop, middleware,
bounded parallel tools, local subagent delegation, `flow` composition, policy,
HITL, checkpoints, VFS, and process/WASM plugin hosts. Optional adapters include
OpenAI-compatible, Anthropic, Gemini, MCP, and OpenTelemetry. In particular,
`adapters/mcp` provides stdio and Streamable HTTP clients; consumers do not have
to write an MCP client from scratch.

| Framework | Focus to evaluate | Prefer PRAXO-CORE when |
| --- | --- | --- |
| [LangChainGo](https://github.com/tmc/langchaingo) | LangChain-style LLM application composition and integrations in Go | You want explicit policy/tool execution controls in an application-owned loop |
| [Eino](https://github.com/cloudwego/eino) | Go AI application composition, graph/workflow and agent patterns | Embedding a governed agent is the immediate task; a durable graph is not required |
| [Google ADK](https://google.github.io/adk-docs/) | Agent development, tooling, and Google ecosystem deployment paths; check the Go documentation | You want your current application to own runtime assembly and provider selection |
| [Microsoft Agent Framework](https://learn.microsoft.com/en-us/agent-framework/overview/) | Agents and workflow integrations; check Go-specific availability and preview limits | You prefer an MIT embedding boundary with independently selected integrations |

Local delegation and Chain/Parallel composition are useful without a graph
engine. When you do need durable graph orchestration, add a workflow runtime;
checkpoints alone are not durable step execution. See
[multi-agent patterns](../../guides/multi-agent.md).

### Python {#python}

[LangChain](https://docs.langchain.com/oss/python/langchain/overview) is a useful
comparison for agent composition and model/tool integrations;
[LangGraph](https://docs.langchain.com/oss/python/langgraph/overview) emphasizes
stateful graph orchestration and durable execution. [Google ADK](https://google.github.io/adk-docs/)
is another agent development and deployment path.

Choose the Python Framework Implementation when you want policy-controlled
tools, HITL, streaming, retrieval, and MCP inside an existing Python application.
The [Django service desk](../../getting-started/reference-applications.md) shows
that embedding direction. Existing LangChain components can also be reused
through [explicit interoperability boundaries](../../integrations/langchain-interop.md).

### TypeScript / JavaScript {#typescript}

Compare [LangChain](https://docs.langchain.com/oss/javascript/langchain/overview)
and its LangGraph orchestration path, or [Google ADK](https://google.github.io/adk-docs/),
with the TypeScript Framework Implementation for your Node application.
PRAXO-CORE is a good fit for policy-controlled tools, streaming responses, MCP,
and application-owned authentication in a service or BFF. The
[Next.js storefront](../../getting-started/reference-applications.md) is an
application starting point. JavaScript uses the TypeScript package rather than
a separate implementation.

### Java / JVM {#java}

[LangChain4j](https://docs.langchain4j.dev/) provides Java-oriented AI Services,
tools, RAG, and agents. [Spring AI](https://docs.spring.io/spring-ai/reference/)
emphasizes Spring integration with models, data, tools, and MCP.
[Google ADK](https://google.github.io/adk-docs/) has a Java path as well.

Choose the Java Framework Implementation when explicit agent execution controls
should sit beside your existing Spring Boot services, identity, and database
transactions. Start with the [Spring Boot service desk](../../getting-started/reference-applications.md).
You do not need to move business services to Python to embed an agent.

### C# / .NET {#dotnet}

Compare [Microsoft Agent Framework](https://learn.microsoft.com/en-us/agent-framework/overview/)
for its .NET agent and workflow integrations. Choose the C# Framework
Implementation when you want PRAXO-CORE's execution contracts, tools, HITL, and
events inside your .NET application. The ASP.NET Core industrial-maintenance
application and PowerShell examples provide native host starting points.

### Native Hosts {#native-hosts}

For Rust, C, C++, Zig, D, Nim, and V, compare native embedding with calling a
separately operated agent service. Embedding keeps tool integration, lifecycle,
and policy in the host language; a service separates deployment and model access.
Choose on the basis of the actual transport, threading, memory, and toolchain
requirements. A native implementation is an integration option, not by itself
a performance or isolation claim.

### Existing Application Hosts {#existing-hosts}

For PHP, Ruby, Elixir/Erlang, Perl, Lua, Delphi, Objective-C, Swift, Dart,
Haskell, and OCaml, the first comparison is often architectural: use the native
Framework Implementation in an existing application, or call an external agent
service. Native embedding is useful when tools need the host's services, types,
supervision, or transaction context. A sidecar can be simpler when model work
must deploy independently. See the [application catalog](../../getting-started/reference-applications.md)
for Laravel, Rails, OTP, mobile-domain, and other examples and their runtime scope.

### Scientific and Batch Hosts {#scientific-and-batch}

For R, Julia, MATLAB/Octave, and Fortran, keep numerical work in tested local
functions and let the agent select tools and interpret computed evidence. For
COBOL, keep the primary batch deterministic and review exceptions separately
when deadlines must not depend on a model. Compare this native integration with
a Python/remote orchestrator on deployment and data movement, not language count.
The [reference applications](../../getting-started/reference-applications.md)
show bounded examples of both numerical and batch-review work.

## AxisVela Ecosystem Fit

PRAXO-CORE can be used independently. Optional model, memory, event, retrieval,
policy, workspace, and sandbox integrations also make it a reusable framework
for AxisVela products. Existing applications can use their own implementations
at those same boundaries. See [ecosystem integration](../../integrations/ecosystem.md)
for the concrete mappings; ecosystem membership is not required for adoption.

## When to Choose PRAXO-CORE

Start with it when native embedding, explicit execution controls, provider choice,
and MIT licensing match your application. Read [when to use it](../../getting-started/when-to-use.md)
for practical tasks, including combinations with other systems.

## When to Choose Another Framework

Start elsewhere when a managed service, visual builder, a particular connector
catalog, or durable graph orchestration is the main deliverable. PRAXO-CORE can
still serve as an embedded component where useful. The
[scope guide](../../getting-started/when-not-to-use.md) explains those boundaries
without requiring every application to build a whole platform.

## Notes

Capabilities vary by implementation and release. Compare a normal tool call,
a denied call, streaming/cancellation if needed, and the host integration using
the versions you plan to install. This page does not rank performance, maturity,
or security, and an upstream framework's advertised capability is not assumed
to exist in every one of its languages.
