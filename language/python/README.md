# PRAXO-CORE Python Framework Implementation

PRAXO-CORE is a dependency-free Python framework for building tool-using AI
agents. It provides the agent runtime, not a model or hosted service, so you
keep control of your models, tools, storage, and sandboxing.

It is for teams that want a small, explicit agent loop instead of a large
orchestration platform:

- Async-first models, tools, events, and sessions.
- Policy hooks, approvals, path checks, PII redaction, and call limits.
- Context budgets, checkpoints, middleware, and fallback models.
- Streaming, cancellation, and OpenAI-compatible, Anthropic, and Gemini
  adapters.
- No runtime dependencies; Python 3.11 or newer.

Current source is `0.29.0`, bound to `SPEC_VERSION` `0.5.0` with governed
defaults. Local candidate checks do not establish PyPI publication or `1.0`
acceptance; see [governance migration](../../docs/project/release/migration-governance.md)
and [SDK stability evidence](../../docs/project/evaluation/sdk-stability-evidence.md).

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Python, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Get started

Install the published package:

```bash
pip install praxo-core
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [Python documentation](https://axisvela.github.io/praxo-core/languages/python/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/python/examples`](https://github.com/axisvela/praxo-core/tree/main/language/python/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/service) |
| Run behind HTTP with verified identity | [service-auth](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/service-auth) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/event-sink) |

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/python/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/python/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/python/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/python/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/python/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/python/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [PyPI](https://pypi.org/project/praxo-core/)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-python) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- X: <https://x.com/axisvela>
- Weibo: <https://weibo.com/u/1936025761>
- LinkedIn: <https://www.linkedin.com/company/axisvela/>
- Facebook: <https://www.facebook.com/profile.php?id=61596905732406>
- YouTube: <https://www.youtube.com/@axisvela>
- Discord: <https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions: <https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues: <https://github.com/axisvela/praxo-core/issues>
- Documentation: <https://axisvela.github.io/praxo-core/>
- Architect: <https://axisvela.architect.pub>


## Install

```bash
pip install praxo-core
```

For a source checkout:

```bash
pip install ./language/python
```

## Quickstart

For a complete application with explicit tool scope, policy denial tests, and
virtual-environment package checks, use the
[independent Python consumer](../../docs/getting-started/consumer-python.md).

The assembly below uses named `allowed_tools` and a `FuncHook` policy supported
by the current source. The deterministic model returns text without
invoking the registered tool; this is not an allow/deny test.

```python
import asyncio

from praxo.agent import Agent, AgentOptions, Session
from praxo.event import Event
from praxo.model import Message, Response, Usage
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry


class EchoModel:
    async def generate(self, request):
        return Response(message=Message(role="assistant", content="hello"))


class LogSink:
    async def emit(self, event: Event) -> None:
        print(event.to_wire())


async def main() -> None:
    tools = Registry()
    tools.register(FuncTool("echo", "Echo input", lambda args: args))
    policy = FuncHook(lambda action: Decision(
        allowed=action.kind == "model.generate"
        or (action.kind == "tool.invoke" and action.tool_name == "echo")
    ))
    agent = Agent(
        AgentOptions(
            model=EchoModel(), tools=tools, events=LogSink(),
            allowed_tools=["echo"], policy=policy,
        )
    )
    result = await agent.run(Session(id="session-1"), "hi")
    print(result.output, result.steps, result.usage)


asyncio.run(main())
```

## Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices. Reference applications are
portfolio integrations whose end-to-end acceptance remains in the roadmap.

### Scenario Tutorials

| Scenario | Tutorial |
| --- | --- |
| Audiobook production | [audiobook-production](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/audiobook-production) |
| AE-05 Biodiversity alerts | [biodiversity-alerts](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/biodiversity-alerts) |
| SE-02 Bug repair | [bug-repair](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/bug-repair) |
| HC-05 CBT exercise | [cbt-exercise](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/cbt-exercise) |
| HC-01 Clinical guidelines | [clinical-guidelines](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/clinical-guidelines) |
| FC-03 Credit diligence | [credit-diligence](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/credit-diligence) |
| MD-04 Dubbing plan | [dubbing-plan](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/dubbing-plan) |
| Education tutoring | [education-tutoring](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/education-tutoring) |
| Insurance claims | [insurance-claims](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/insurance-claims) |
| Legal compliance | [legal-compliance](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/legal-compliance) |
| Literature review | [literature-review](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/literature-review) |
| Litigation timeline | [litigation-timeline](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/litigation-timeline) |
| Marketing segments | [marketing-segments](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/marketing-segments) |
| SC-02 Molecule screen | [molecule-screen](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/molecule-screen) |
| Negotiation interpretation | [negotiation-interpretation](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/negotiation-interpretation) |
| Office Q&A | [office-qa](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/office-qa) |
| Order review | [order-review](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/order-review) |
| LJ-02 Patent FTO | [patent-fto](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/patent-fto) |
| Pentest lab review | [pentest-lab-review](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/pentest-lab-review) |
| CY-04 Phishing awareness | [phishing-awareness](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/phishing-awareness) |
| CT-05 Pollution tracing | [pollution-tracing](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/pollution-tracing) |
| LJ-04 Precedent outline | [precedent-outline](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/precedent-outline) |
| OP-05 Recruiting match | [recruiting-match](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/recruiting-match) |
| Threat hunting | [threat-hunting](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/threat-hunting) |
| HC-03 Trial screening | [trial-screening](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/trial-screening) |
| OG-07 Virtual PI | [virtual-pi](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial/virtual-pi) |

Index: [language/python/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/python/Tutorial).

### Reference Applications

The [Django service desk](application/django-service-desk/README.md) has source
and scoped tests for authenticated, tenant-bound draft creation and review,
policy-denied remediation, transactional audit writes, and loopback provider
integration. These are host-integration checks, not external-production or
end-to-end portfolio acceptance; no accepted end-to-end reference application
is recorded for Python yet. Candidate goals are tracked in the
[reference application portfolio](https://github.com/axisvela/praxo-core/blob/main/docs/project/planning/roadmap.md#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## What you get

| Area | Included |
| --- | --- |
| Agent loop | Tool calls, multi-step runs, parallel tools, structured output |
| Governance | Policy hooks, tool selection, PII middleware, call limits, HITL interrupts |
| Runtime | Context budgets, checkpoints, events, streaming, cancellation |
| Integration | OpenAI-compatible (OpenAI, DeepSeek, Kimi), Anthropic, and Gemini adapters; bring your own model and tools |

## Harmovela event sink

`HarmovelaSink` posts lifecycle events to `{base_url}/events` as JSON envelopes
with `spec_version`, `id`, `type`, `source`, `created_at`, and a payload that
merges the event data with `session_id` and `run_id` when present.

Inside the Quickstart's `main()`, replace the agent construction with this,
reusing its named tool registry and policy on either version:

```python
from praxo.adapters.harmovela import HarmovelaSink

sink = HarmovelaSink("http://127.0.0.1:8790/aep/api")
agent = Agent(AgentOptions(
    model=EchoModel(), tools=tools, events=sink,
    allowed_tools=["echo"], policy=policy,
))
```

Pass `transport` to run without network access; it receives
`(method, url, headers, body)` and returns `(status, body)`. Limits: the sink
adds no authentication, retries, buffering, acknowledgements, ordering, or
exactly-once delivery. Filter sensitive event data at the caller, and use HTTPS
for remote endpoints.

## OpenTelemetry lifecycle observer

`praxo.adapters.otel.Lifecycle` consumes Core lifecycle hooks and records real
`agent.run`, `policy.evaluate`, `model.generate`, `model.attempt`, `tool.invoke`
and `tool.attempt` spans with durations, nested topology, optional links,
bounded outcome/error attributes and the `praxo.execution.runs`,
`praxo.execution.run.duration` and `praxo.execution.attempts` metrics. Pass it
as `AgentOptions.lifecycle`; call `await observer.flush()` to send buffered
OTLP/HTTP JSON through a caller-supplied transport. Correlation identifiers are
omitted by default, and prompts, arguments, results, grants, approval tokens,
credentials, provider bodies and raw error messages are never collected.

`W3CPropagator` injects and extracts strict lowercase `traceparent`/`tracestate`
headers; `baggage` is excluded by default and invalid headers fail closed.
Passing the same `Lifecycle` as both `events` and `lifecycle` deduplicates the
legacy event projection.

## MCP client (stdio)

`MCPClient` connects to a local MCP server over newline-delimited JSON-RPC 2.0,
runs the `initialize` / `notifications/initialized` handshake, lists tools with
pagination checks, and calls tools through the Core registry seam.

The stdio example below demonstrates the client seam, not an agent run.
Direct `client.call_tool()` calls do not run agent policy checks; the caller
must authorize them. Registering tools alone neither grants nor enforces an
agent's tool scope.

```python
from praxo.adapters.mcp import MCPClient, MCPServerConfig
from praxo.tool import Registry

config = MCPServerConfig(command="my-mcp-server", args=["--stdio"])
async with MCPClient(config) as client:
    tools = await client.list_tools()
    result = await client.call_tool("search", {"query": "praxo"})

    registry = Registry()
    await client.register_tools(registry)
```

`list_tools()` follows `nextCursor`, preserves `inputSchema` on each `MCPTool`,
and rejects repeated cursors and duplicate names. `call_tool()` returns
`structuredContent` when present, otherwise a text string or an ordered list of
text blocks; `isError` results raise `MCPToolError`. For agent-mediated calls,
pass the populated registry to `AgentOptions` with explicit names such as
`allowed_tools=["search"]` and a `FuncHook` policy allowing `model.generate`
and only the intended `tool.invoke` actions. Keep the client open for the run.
The agent applies scope and policy before invoking the registered adapter;
discovery is not authorization.

Current source also provides
`praxo.adapters.mcp_http.StreamableHTTPConfig` and `StreamableHTTPTransport`,
passed as `MCPClient(transport=StreamableHTTPTransport(config))`. This supports
JSON or SSE POST responses, caller-supplied headers, session IDs, and best-effort
session DELETE; it is not a persistent GET/SSE listener or resumable stream.
Non-loopback endpoints require HTTPS. Credentials and server trust remain the
caller's responsibility; the adapter does not provide a hosted service,
authentication management, or sandboxing. Resources, prompts, sampling, and
server-initiated requests are not supported.

Tool output is untrusted. Timeouts send `notifications/cancelled`, but
local cancellation does not prove remote work stopped. MCP failures use `MCP_*`
codes such as `MCP_PROTOCOL`, `MCP_TRANSPORT`, `MCP_HANDSHAKE`, `MCP_TIMEOUT`,
`MCP_PAGINATION`, `MCP_DUPLICATE_TOOL`, `MCP_TOOL_ERROR`, `MCP_RPC`, and
`MCP_CLOSED`. `MCPTool.input_schema` is propagated by `MCPToolAdapter.spec()`
through `Registry.specs()` as `ToolSpec.parameters`; schema exposure does not
itself validate arguments or authorize execution.

## Contract and status

The normative contract is [`spec/`](../../spec/README.md); Go remains the
reference implementation. Current `0.29.0` source binds to `SPEC_VERSION`
`0.5.0` with governed defaults. Run the version-matched conformance and parity
checks below for the checkout being evaluated. Local source checks do not establish publication,
external-production acceptance, or SDK `1.0` acceptance. See
[CHANGELOG.md](CHANGELOG.md) and the
[governance migration](../../docs/project/release/migration-governance.md) for
upgrade notes.
VFS is not yet implemented; see the support policy for current scope.
PII middleware redacts model-bound content strings, content-block text,
historical tool-call arguments, and tool results. By default, content-block
`image_url`/`data` fields and event-sink payloads remain unchanged;
`PIIBlockPolicy` applies explicit `keep`/`drop`/`reject` decisions to those
structured fields, and `PIIRedactedSink` rejects or redacts copies of emitted
event data without mutating the original event or execution arguments. Regex
rules are not a complete DLP system. Provider and HTTP MCP JSON responses are
limited to 16 MiB, error bodies to 64 KiB, and cumulative provider/MCP SSE
input to 64 MiB.

OpenAI-compatible streaming requests `stream_options.include_usage` by default
(`OpenAIConfig.include_usage`). Omitted or invalid usage is reported as
`Usage.measured == False`, while measured zero keeps `measured == True`; with a
configured `max_tokens` budget, unknown usage fails closed. JSON Schema
`pattern` uses the documented `praxo-re2-portable-v1` subset and `enum` applies
even without `type` with JSON-aware composite equality.

## Requirements

- Python 3.11 or newer
- No runtime dependencies

## Contract Surface

| Module | Contract |
| --- | --- |
| `praxo.model` | `Model`, `Request`, `Response`, messages, tool specs, usage |
| `praxo.tool` | `Tool`, `Registry`, `FuncTool` |
| `praxo.event` | `Event`, `Sink`, `MultiSink`, `FilterSink` |
| `praxo.policy` | `Hook`, `Action`, `Decision`, `PathChecker` |
| `praxo.memory` | `Store`, `Record`, `MemoryStore`, `ContextAssembler` |
| `praxo.checkpoint` | `Checkpoint`, `Allowlist` |
| `praxo.agent` | `Agent`, `AgentOptions`, `Session`, `Result` |
| `praxo.hitl` | `Interrupt`, `InterruptDecision`, approve/edit/reject/respond handlers |
| `praxo.context` | `ContextBudget`, `ModelSummarizer`, `Offloader`, `load_agents_md` |
| `praxo.middleware` | call limits, fallback, PII, structured output, tool selection |
| `praxo.toolcall` | `parse_tool_call`, `strip_tool_call_markup` |
| `praxo.jsonschema` | `Schema`, `ValidationError` |
| `praxo.plugin` | Manifest v1 parsing and validation |
| `praxo.adapters.openaicompat` | OpenAI-compatible adapter and provider presets |
| `praxo.adapters.anthropic` | Anthropic Messages adapter |
| `praxo.adapters.gemini` | Gemini generateContent adapter |
| `praxo.adapters.harmovela` | Harmovela HTTP event sink |
| `praxo.adapters.mcp` | MCP client, stdio transport, tool listing, and registry registration |
| `praxo.adapters.mcp_http` | Streamable HTTP transport with JSON or SSE POST responses |
| `praxo.adapters.kelivela` | Optional KELIVELA sandbox session and `fs.*` tools; requires the official `kelivela-open` Python SDK |

Wire codecs preserve the Go names, including `image_url`, `runId`,
`contentBlocks`, and plugin `plugin_id`.

## Conformance

From this directory:

```bash
python conformance/run.py
python -m unittest discover -s tests -v
```

Run these checks from the matching source checkout, not as installed-package
smoke tests. The conformance runner defaults to the SDK's `SPEC_VERSION` and
selects its vector directory through `../../spec/contract-versions.json`:
current source uses `0.5.0` vectors in `../../spec/vectors/`; supported `0.3.0`
and `0.2.0` contracts resolve to `../../spec/vectors-0.3.0/` and
`../../spec/vectors-0.2.0/`. Do not evaluate
an older contract pin against `0.4.0` vectors or treat a manually selected older
contract as current-source acceptance. The unit suite covers runtime behavior
as well as conformance selection; `conformance/run.py` also checks Python parity.
A released Core implementation must pass every vector for its bound contract
and keep `spec/parity.md` current.

## API Reference and Build

See [API.md](API.md). Refresh the checked-in symbol snapshot after a public API
change:

```bash
python api-snapshot.py
python api-snapshot.py --check
python api-signatures.py --check
python -m build --wheel --sdist .
```

The name snapshot and signature snapshot are checked independently. The
signature baseline covers class constructors, dataclass fields/defaults,
methods, properties, functions, and exported constants. Both are source-API
gates, not runtime or ABI guarantees.

CI installs the built wheel and sdist into separate clean virtual environments
and runs `tests/installed_smoke.py` from outside the source tree. This verifies
the packaged artifacts, not the checkout. It does not prove PyPI publication or
installation from a package registry.


## Process plugin host

`praxo.ProcessHost` speaks the framework JSON-Lines process plugin contract
with token authentication, health handshake, invocation timeout, cancellation,
and typed call errors. See `docs/guides/plugins.md`.

## License

MIT. See [LICENSE](../../LICENSE).
