# Fortran Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Native Core source tag `fortran/v0.5.0`. All 63 vectors in eleven
groups, native regression tests, and the API declaration snapshot pass locally;
the remote `fortran-conformance` job runs the same suite. `partial` marks a
surface that covers the vector behavior and common path but not every optional Go
hook, provider integration, or full wire/model surface. See
`language/fortran/README.md` for bounded JSON, pattern, path-policy, and stream
limitations. Version `0.5.0` adds cancellation, stream callbacks, a native SSE
parser, and caller-provided batch tool dispatch.

Since `0.3.0`, the Fortran pattern entry point
uses pinned upstream RE2 with UTF-8 and builtin Unicode tables through an
original C ABI library. RE2/Unicode native tests pass locally. This closes the
ASCII-only pattern limitation, not every JSON Schema or Go runtime difference;
the Schema row remains partial. Native C++ build/runtime requirements are new.

| Go symbol | Fortran symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `praxo_interfaces.model` | parity | P1 |
| `model.Message` | `praxo_types.message`, `text_message` | parity | P1 |
| `model.Request` | `praxo_types.request` | parity | P1 |
| `model.Response` | `praxo_types.response` | parity | P1 |
| `model.Usage` | `praxo_types.usage` | parity | P1 |
| `tool.Tool` | `praxo_interfaces.tool` | parity | P1 |
| `tool.Registry` | `praxo_interfaces.registry` | parity | P1 |
| `event.Event` | `praxo_types.event` | parity | P1 |
| `event.Sink` | `praxo_interfaces.event_sink` | parity | P1 |
| `event.FilterSink` | `praxo_runtime.filter_sink` | parity | P1 |
| `event.MultiSink` | `praxo_runtime.multi_sink` | parity | P1 |
| `policy.Hook` | `praxo_interfaces.policy`, `praxo_types.action` | parity | P1 |
| `policy.Decision` | `praxo_types.decision` | parity | P1 |
| `memory.Record` | `praxo_runtime.memory_record` | parity | P1 |
| `memory.Store` | `praxo_runtime.memory_store` | parity | P1 |
| `agent/context.ContextBudget` | `praxo_context.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo_context.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo_agent.run_agent` | parity | P1 |
| `agent.Options` | `praxo_agent.agent_options` | parity | P1 |
| `agent.Result` | `praxo_types.run_result` | parity | P1 |
| `agent.Session` | `praxo_types.session` | parity | P1 |
| `checkpoint.Allowlist` | `praxo_checkpoint.checkpoint_allowlist` | parity | P1 |
| `policy.PathChecker` | `praxo_policy.path_checker`, `path_grant` | parity | P1 |
| `agent/stream.StreamPart` | `praxo_stream.stream_part`, `stream_kinds` | parity | P1 |
| `agent.StatusCancelled` | `agent_options%cancelled` | partial | P2 |
| `agent.Options.OnStream` | `agent_options%on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `agent_options%parallel`, `max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `praxo_toolcall.parse_tool_call`, `parsed_tool_call` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo_toolcall.parse_input_json` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo_toolcall.strip_markup` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo_schema.schema`, `validate_schema` | partial | P1 |
| `tool/jsonschema.ValidationError` | `praxo_schema.validation_error` | parity | P1 |
| `tool/jsonschema.FromJSON` | `praxo_schema.schema_from_json` | parity | P1 |
| `plugin.ParseManifest` | `praxo_plugin.parse_manifest`, `plugin_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo_middleware.call_limit`, agent options hook (run-scoped) | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo_middleware.tool_selection`, agent options hook | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo_middleware.fallback_model` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo_middleware.structured_output`, `structured_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo_middleware.redact_pii`, `redact_json_pii`, agent options hook | parity | P1 |
| `agent/hitl.Interrupt` | `agent_options` interrupt fields | parity | P2 |
| `agent/hitl.InterruptDecision` | `agent_interrupt_hook` decision outputs | parity | P2 |
| `agent/hitl.InterruptHandler` | `on_interrupt` procedure pointer | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options.on_interrupt` | parity | P2 |

Core-local utilities do not add new normative contract symbols:
`praxo_json` provides native JSON documents, node traversal, encoding, exact
decimal equality, and numeric access. `praxo_unicode` provides UTF-8 validation,
JSON quoting/decoding, and Unicode length. `praxo_pattern.match_pattern` uses
upstream RE2 within documented byte and memory budgets in current source.
`praxo_sse.parse_sse_stream` parses OpenAI-compatible SSE text and rejects
truncated or half-packet streams with `MODEL_STREAM`. `praxo_types.sdk_error`,
`string_item`,
`string_value`, and `same_string` support these native APIs.

## Candidate (unreleased, opt-in)

These symbols are an unreleased opt-in integration toward execution contract
0.3.0. They do not change the released contract binding above, `SPEC_VERSION`,
the 0.14.0 release, or its API snapshot. The candidate target is declared only as
`PRAXO_CANDIDATE_TARGET_SPEC_VERSION '0.3.0'` with candidate API version
`PRAXO_CANDIDATE_VERSION '0.15.0'`. Evidence is `tests/candidate.f90`, run by
`python language/fortran/run-tests.py`; the additive API snapshot is
`api/candidate-0.15.0.txt`.

Candidate surface (opt-in, unreleased):

- GOV-01: `candidate_run`, `candidate_runner`, `AGENT_POLICY_REQUIRED`.
- GOV-02: `candidate_options`, `AGENT_TOOL_SCOPE_REQUIRED`, explicit empty scope.
- GOV-03: `candidate_options.all_registered_tools`, `candidate_runner.init` assembly snapshot.
- GOV-04: `candidate_run` entry revalidation and effective-configuration copy.
- GOV-05: `candidate_options%allow_no_policy`, `allow_all_tools` independent opt-outs.
- ERR-01: `candidate_boundary`, `candidate_classify`, boundary code/category/operation table.
- ERR-02: `candidate_failure%cause`, `candidate_projection`, `candidate_run_failed_event`.
- Streaming distinction: `MODEL_OPERATION_UNSUPPORTED`, `MODEL_STREAM`, `STREAM_DELIVERY_FAILED`.

The candidate validates missing Policy and omitted scope on every run entry,
preserves explicit empty scope, snapshots all-registered names at assembly, and
copies the effective option record. `candidate_classify` preserves known code
identity, rejects missing multi-operation context, and maps otherwise unknown
boundaries to `EXECUTION_INTERNAL`. Projection is limited to
`code`/`category`/`operation`; the local cause is retained separately.

Gaps: `sdk_error` has no trusted native type or cause chain, so it is a bounded
code-string cause and arbitrary known-code strings cannot be distinguished from
trusted identities. Policy callbacks have no error channel, event sinks cannot
raise, and registry tool entries are private, so tool/sink/middleware/hook
failures are classification-only for callers that own those boundaries. The
legacy loop advertises all registry specs because the concrete registry pointer
has no tool getter; candidate scope gates authorization but does not filter the
advertised spec list. The model type always provides a default streaming path, so
unsupported streaming is not represented at runtime even though its
classification stays distinct. No
deadline mapping, full EXEC-01 through EXEC-06 protocol, secondary-failure
storage, metrics/exporter privacy, or packaged-artifact consumer evidence is
added. See `language/fortran/CANDIDATE.md`.
