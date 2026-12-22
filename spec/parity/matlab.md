# MATLAB/Octave Parity

- Tier: core
- SPEC_VERSION: 0.3.0

`matlab/v0.19.0` ships the core loop plus the governed execution path bound to
released `SPEC_VERSION` 0.3.0. It adds model middleware shared by streaming and
non-streaming calls, tool middleware with final authorized call-history
reconciliation, complete batch outcome observation, atomic cancellation and
terminal ordering, primary-error precedence, completion-delivery separation,
explicit effect certainty, and bounded metric labels. The Core passes all eleven
vector groups, its native tests, the released candidate and execution-contract
tests, and its released public API snapshot, which now includes the governed
symbols previously candidate-only. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter. The agent integrates opt-in PII redaction, structured output, call
limits, and tool selection; fallback models are supported. Runtime verification
uses GNU Octave 11.3.0; MATLAB itself is not independently verified. The
published source release remains `matlab/v0.11.0` and File Exchange remains
`0.10.0` until the `matlab/v0.19.0` tag is created.

| Go symbol | MATLAB/Octave symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.message` | parity | P1 |
| `model.Request` | `praxo.request` | parity | P1 |
| `model.Response` | `praxo.response` | parity | P1 |
| `model.Usage` | `praxo.usage` | parity | P1 |
| `tool.Tool` | `praxo.tool` | parity | P1 |
| `tool.SpecProvider` | `praxo.provided_spec` | parity | P1 |
| `tool.Registry` | `praxo.agent_options` | partial | P1 |
| `event.Event` | `praxo.event` | parity | P1 |
| `event.Sink` | `praxo.event_new` | parity | P1 |
| `policy.Decision` | `praxo.decision` | parity | P1 |
| `policy.PathChecker` | `praxo.path_checker` | parity | P1 |
| `memory.Store` | `praxo.memory_store` | parity | P1 |
| `memory.Record` | `praxo.memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.checkpoint_new` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo.agent_run` | parity | P1 |
| `agent.Options` | `praxo.agent_options` | parity | P1 |
| `agent.New` | `praxo.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `praxo.validate_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo.pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.tool_selection` | parity | P1 |

| `agent/hitl.Interrupt` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.agent_run` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo.agent_options` | parity | P2 |
| `agent.Options.Scope` | `praxo.candidate_options` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `praxo.candidate_options` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `praxo.candidate_all_registered_tools` | parity | P2 |
| `agent.Options.ModelMiddleware` | `praxo.candidate_options` | parity | P2 |
| `agent/types.ModelMiddleware` | `praxo.candidate_options` | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `praxo.candidate_options` | partial | P2 |

## Execution Contract 0.3.0

The governed entry point is released against `SPEC_VERSION` 0.3.0.
`language/matlab/api/0.12.0.txt` is the released API snapshot and includes the
governed symbols; `language/matlab/api/candidate-0.12.0.txt` remains coherent at
the same source version. The permissive `0.2.0` `praxo.agent_run` path remains the
legacy compatibility entry and is not the governed default. Runtime verification
uses GNU Octave only; native MATLAB execution remains unverified.

Released governed surface (not additional Go symbols):

- Options and scope: `praxo.candidate_options`, `praxo.candidate_scope_omitted`, `praxo.candidate_tool_names`.
- All-registered snapshot: `praxo.candidate_all_registered_tools`.
- Governed entry: `praxo.candidate_run`, `praxo.candidate_runner`.
- Classification and projection: `praxo.candidate_classify`, `praxo.candidate_project`, `praxo.candidate_error`.
- Outcome and effect certainty (ERR-03): `praxo.candidate_outcome` exposes `state`, `reason`, `effectCertainty` in `committed`, `no-effect` or `unknown`, and `retryAuthorized`.
- Bounded metric labels (OBS-01): `praxo.candidate_metric_labels` allows only `code`, `category` and `operation`.

Requirement acceptance is asserted by named native tests in
`language/matlab/tests/candidate_tests.m`. These are requirement rows, not Go
contract symbols:

- EXEC-01 Final authorized tool calls: middleware replacement, middleware
  in-place edit, middleware skip, approval edit, and approval respond rewrite the
  recorded assistant tool calls to the final authorized name/id/arguments, pair
  tool results by the effective id, execute the effective arguments, and leave
  the original proposal unmutated.
- EXEC-02 Shared model middleware ordering: the declared ordered wrappers run
  around the same base handler for both streaming and non-streaming model calls.
- EXEC-03 Batch outcome observation: both started tools execute once and every
  outcome is observed through `onToolResult` after an earlier failure, while the
  first tool error stays primary.
- EXEC-04 Cancellation and commit ordering: accepted pre-commit cancellation
  prevents completion and emits only `run.failed`; a committed completion emits
  only `run.completed`; exactly one terminal event is produced.
- EXEC-05 Primary error precedence: the first tool error survives a secondary
  cleanup failure and a failing reporting sink.
- EXEC-06 Completion delivery failure: a failed `run.completed` sink delivery is
  reported as `SINK_DELIVERY_FAILED` and emits no opposite `run.failed`.
- ERR-03 Effect certainty: execution state, reason code and effect certainty stay
  independent; cancellation and deadline failures remain `unknown` and never
  authorize retry; certainty changes only from explicit evidence.
- OBS-01 Bounded metric labels: metric labels are limited to
  `{code, category, operation}` and ignore correlation ids, messages, tool names,
  URLs, arguments and causes.

GOV-01 through GOV-05, ERR-01 and ERR-02 remain covered by the same candidate
tests. `language/matlab/tests/package_consumer.py` builds a ZIP of the merged
`+praxo` package, extracts it to a clean directory, and runs allow and
Policy-deny against the extracted package with no checkout load path under GNU
Octave. The MATLAB `.mltbx` install artifact remains unverified because MATLAB is
not installed.

### Tool binding boundary and native runtime

The shared MATLAB/Octave candidate surface binds assembled tool instances by
name and snapshots all-registered names at assembly; later replacement or late
registration cannot widen authority or change advertised specs. Tool binding and
sorted registry specs are exercised by `language/matlab/tests/tool_binding_tests.m`
and the shared Octave binding suite. GNU Octave 11.3.0 is the verified local
runtime; native MATLAB execution and packaging remain unverified, so those
Octave results do not establish native MATLAB parity or artifact acceptance. Remaining documented gaps stay `partial`: full exporter privacy for
arbitrary application sinks, execution-deadline integration, remote framework
code handling, secondary-error storage beyond the first cleanup result, native
MATLAB verification, and external registry publication. No code authorizes retry
or proves zero effects.

## Optional Process Host

The shared `praxo.PluginProcess` Java-backed implementation has been tested only
under Octave. MATLAB runtime verification is pending. It is not full process-host
parity: cancellation, binary payloads, and concurrent calls remain unsupported.
