# Python API Reference

Normative contract: [`spec/`](../../spec/README.md). This page lists the public
Python surface. The checked-in snapshot is `api/<version>.txt`.

## `praxo.model`

| Symbol | Purpose |
| --- | --- |
| `Model` | Async `generate(request) -> Response` protocol |
| `StreamingModel` | Adds `generate_stream(request, on_delta)` |
| `Provider` | Chat-oriented `chat` / `chat_stream` contract |
| `ChatModel` | Adapts a `Provider` to `Model` |
| `Message`, `ContentBlock`, `ToolCall`, `ToolSpec` | Wire-compatible model types |
| `Request`, `Response`, `Usage` | Request/response envelopes |
| `ResponseFormat`, `CacheHint` | Provider-neutral structured output and cache hints |

## `praxo.tool`

| Symbol | Purpose |
| --- | --- |
| `Tool` | `name`, `description`, async `invoke(args)` |
| `FuncTool` | Function-backed tool |
| `Registry` | Name-indexed tool registry with sorted specs |
| `Gateway`, `GatewayInfo`, `GatewayTool` | External tool gateway seam |

## `praxo.event`

| Symbol | Purpose |
| --- | --- |
| `Event` | Lifecycle event envelope |
| `Sink` | Async `emit(event)` |
| `MultiSink` | Fail-fast fan-out |
| `FilterSink` | Predicate-filtered forwarding |

## `praxo.policy`

| Symbol | Purpose |
| --- | --- |
| `Hook`, `FuncHook` | Async authorization hook |
| `Action`, `Decision` | Authorization input/output |
| `PathGrant`, `PathChecker` | Deny-by-default filesystem containment |

## `praxo.memory`

| Symbol | Purpose |
| --- | --- |
| `Store` | Async `put` / `search` contract |
| `Record`, `Frame` | Typed memory record |
| `MemoryStore` | In-memory store, newest-first search |
| `ContextAssembler` | Query-relevant memory retrieval |

## `praxo.checkpoint`

| Symbol | Purpose |
| --- | --- |
| `Checkpoint`, `Message`, `RunSnapshot`, `EffectCursor` | Durable snapshot types |
| `Store` | Async checkpoint store contract |
| `Allowlist` | Typed envelope marshal/unmarshal allowlist |

## `praxo.context`

| Symbol | Purpose |
| --- | --- |
| `ContextBudget` | Deterministic prompt compaction |
| `estimate_tokens` | Provider-neutral token estimate |
| `ContextCompactor`, `ModelSummarizer` | Optional summarization pass |
| `Offloader`, `OffloadFunc` | Large tool-result offload seam |
| `load_agents_md` | Bounded `AGENTS.md` loading |
| `MaxAgentsMDBytes` | Combined AGENTS.md limit |

## `praxo.middleware`

| Symbol | Purpose |
| --- | --- |
| `Middleware`, `ModelCall`, `ToolCall`, `ToolResult`, `RunState` | Middleware contracts |
| `call_limit_middleware` | Per-run model/tool call budgets |
| `fallback_model` | Fallback model middleware |
| `PIIRedactor`, `PIIRule`, `default_pii_rules`, `pii_middleware` | PII redaction |
| `StructuredOutput` | JSON schema binding, validation, repair |
| `ToolSelector`, `ModelToolSelector`, `tool_selection_middleware` | Per-run tool narrowing |

## `praxo.agent`

| Symbol | Purpose |
| --- | --- |
| `Agent` | Governed async agent loop |
| `AgentOptions` | Model, tools, events, policy, context, middleware, limits |
| `Session`, `Result` | Run scope and outcome |

## `praxo.hitl`

| Symbol | Purpose |
| --- | --- |
| `Interrupt`, `InterruptDecision` | Tool call awaiting approval and the human decision |
| `INTERRUPT_APPROVE`, `INTERRUPT_EDIT`, `INTERRUPT_REJECT`, `INTERRUPT_RESPOND` | Supported decision actions |
| `InterruptHandler`, `InterruptApproval` | Decision and boolean approval callbacks |

## `praxo.toolcall`

| Symbol | Purpose |
| --- | --- |
| `parse_tool_call` | Parse supported model tool-call formats |
| `strip_tool_call_markup` | Remove recognized tool-call markup |
| `parse_input_json` | Tolerant JSON object parsing |

## `praxo.jsonschema`

| Symbol | Purpose |
| --- | --- |
| `Schema`, `ValidationError` | Documented JSON Schema subset |
| `from_json`, `validate` | Parse and validate helpers |

## `praxo.plugin`

| Symbol | Purpose |
| --- | --- |
| `parse_manifest` | Strict Manifest v1 parse and validation |
| `validate_trust` | Signed/unsigned trust profile |
| `KINDS`, `STATES`, `EVENT_KINDS`, `CALL_ERROR_CODES` | Frozen enums |

## `praxo.correlation`

| Symbol | Purpose |
| --- | --- |
| `validate_snapshot`, `validate_ref`, `validate_link`, `validate_id`, `project_ref` | Strict SPEC 0.5.0 snapshot/ref/causal validation with untrusted handling |
| `start_run`, `start_action`, `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`, `add_domain_ref`, `resolve_context`, `project` | Identity transitions, retry authorization, typed links, context conflict resolution and projection |
| `validate_traceparent`, `format_traceparent`, `validate_tracestate`, `encode_observation`, `decode_observation` | Strict W3C trace context helpers; baggage is excluded |
| `encode_envelope`, `decode_envelope`, `encode_worker`, `decode_worker`, `encode_mcp_meta`, `decode_mcp_meta`, `encode_snapshot`, `decode_snapshot` | Bounded cross-process codecs; decoded references are untrusted |
| `adopt_context`, `adopt_worker_context`, `adopt_mcp_context` | Mint local run identity and link propagated run without inheriting trust |
| `map_ref`, `map_nomivela_evidence`, `map_eidovela_context`, `map_symbivela_record`, `map_rheovela_record`, `map_aegivela_record`, `map_harmovela_envelope`, `map_ontovela_assertion`, `map_ontovela_effect`, `map_kelivela_record` | Product-neutral mapping with authority separation and untrusted evidence defaults |
| `CorrelationError`, `error_code`, `current_snapshot`, `use_snapshot`, `ExecutionCorrelation`, `current_correlation` | Bounded `AGENT_CORRELATION_INVALID`/`CONFLICT` errors, native context storage, and preserved legacy run correlation exports |
| `praxo.correlation_conformance` | Native runner for all 56 contract vectors and COR-01..24 scenarios |

## `praxo.lifecycle`

| Symbol | Purpose |
| --- | --- |
| `LifecycleObserver`, `LifecycleObserverFunc` | Optional execution lifecycle observation contract |
| `LifecycleEvent`, `LifecycleError` | Bounded start/end observation and error classification |
| `LIFECYCLE_*` | Kind, phase, outcome, mode, span-name, metric and privacy constants |
| `TraceContext`, `current_trace_context`, `use_trace_context` | W3C trace context carrier and ambient scope |

## `praxo.adapters.otel`

| Symbol | Purpose |
| --- | --- |
| `OtelSink`, `OtelMetrics` | Legacy event-projection sink and bounded failure metrics |
| `Lifecycle`, `OtelLifecycle`, `LifecycleOptions`, `new_lifecycle` | Explicit `lifecycle-v1` observer with real spans, links, bounded lifecycle metrics and legacy event projection dedup |
| `W3CPropagator`, `new_w3c_propagator`, `InvalidTraceParentError` | Strict W3C `traceparent`/`tracestate` inject/extract; baggage excluded by default |
| `parse_trace_parent`, `parse_trace_state` | Strict lowercase W3C header validation |

`Lifecycle` exports `agent.run`, `policy.evaluate`, `model.generate`,
`model.attempt`, `tool.invoke` and `tool.attempt` spans with real start/end
times and nested parent-child topology. Correlation identifiers are omitted
unless `include_correlation_ids=True`; prompts, arguments, outputs, results,
grants, tokens, credentials, provider bodies and raw error messages are never
collected. Lifecycle metrics are `praxo.execution.runs`,
`praxo.execution.run.duration` and `praxo.execution.attempts` with bounded
labels only, and lifecycle mode does not record `praxo.execution.failures`.
Pass the observer as both `events` and `lifecycle` to suppress duplicate legacy
event-projection spans in lifecycle mode. Call `await observer.flush()` to send
buffered spans and metrics through the injected OTLP/HTTP transport.

## `praxo.adapters.openaicompat`

| Symbol | Purpose |
| --- | --- |
| `OpenAIConfig` | Base URL, key, model, timeout, headers |
| `OpenAICompatibleModel` | Non-streaming and SSE streaming adapter |

## Snapshot

```bash
python api-snapshot.py
python api-snapshot.py --check
python api-signatures.py
python api-signatures.py --check
```

`api/<version>.txt` records exported names and top-level function signatures.
`api/<version>.signatures.txt` adds class constructors, dataclass fields and
defaults, methods, properties, functions, and exported constants. The signature
snapshot was added after `0.2.0`; it does not rewrite the historical name
snapshot or imply that the released package already contained this gate. It is a
source-API check, not a runtime, serializer, or ABI guarantee.
