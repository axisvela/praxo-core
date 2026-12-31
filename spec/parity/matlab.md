# MATLAB/Octave Parity

- Tier: core
- SPEC_VERSION: 0.5.0

`matlab/v0.24.0` ships the core loop plus the governed execution path bound to
active `SPEC_VERSION` 0.4.0. The source release (source tag not created yet (staged in source metadata)) adds the three public
`0.4.0` component surfaces in the shared MATLAB/Octave Core: approval-integrity
governance on the public Agent path, strict portable configuration/MCP
preflight and lifecycle, and governed delegation with shared root budgets,
frozen scope, inherited policy, cancellation, and real Agent execution. The
Core passes all eleven vector groups, its native tests, the active `0.4.0`
governance vectors, the 40-case configuration manifest, 8 shared configuration
scenarios, MCP lifecycle/transport-seam cases, the 17 delegation traces, real
Agent tests, and native serial admission boundary tests. `partial` marks a
surface that covers the vector behavior and common path but not every optional
Go hook or provider adapter. Runtime verification uses GNU Octave 11.3.0;
native MATLAB itself is not independently verified. The published source
release remains `matlab/v0.11.0` and File Exchange remains `0.10.0` until the
`matlab/v0.24.0` tag is created.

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

- **`agent/hitl.InterruptAction`**: `praxo.agent_run`: `praxo.agent_run`; parity: parity; P2: P2
- **`agent/hitl.InterruptDecision`**: `praxo.agent_run`: `praxo.agent_run`; parity: parity; P2: P2
- **`agent/hitl.InterruptHandler`**: `praxo.agent_run`: `praxo.agent_run`; parity: parity; P2: P2
- **`agent.Options.OnInterrupt`**: `praxo.agent_run`: `praxo.agent_options`; parity: parity; P2: P2
- **`agent.Options.Scope`**: `praxo.agent_run`: `praxo.candidate_options`; parity: parity; P2: P2
- **`agent.Options.AllowNoPolicy`**: `praxo.agent_run`: `praxo.candidate_options`; parity: parity; P2: P2
- **`agent.ToolScopeAllRegistered`**: `praxo.agent_run`: `praxo.candidate_all_registered_tools`; parity: parity; P2: P2
- **`agent.Options.ModelMiddleware`**: `praxo.agent_run`: `praxo.candidate_options`; parity: parity; P2: P2
- **`agent/types.ModelMiddleware`**: `praxo.agent_run`: `praxo.candidate_options`; parity: parity; P2: P2
- **`agent/types.Hooks.OnToolResult`**: `praxo.agent_run`: `praxo.candidate_options`; parity: partial; P2: P2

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

## Active Execution Contract 0.4.0

The MATLAB layer shares the public `0.4.0` entry points implemented in
`language/matlab-octave-core/+praxo` with GNU Octave. MATLAB source-layer
checks run under GNU Octave 11.3.0; native MATLAB execution remains unverified.

Public entry points beyond the rows above (not additional Go symbols):

- Governance: `praxo.contract04_governance` drives the 11 common active
  governance vectors through the public MATLAB candidate Agent path
  (`praxo.candidate_options`, `praxo.candidate_run`); the Go-only
  `on-tool-call` seam is explicitly skipped with reason.
- Configuration/MCP: `praxo.config04_validate`, `praxo.config04_validate_file`,
  and `praxo.config04_load` provide strict UTF-8 JSON parsing, schema/semantics
  validation, preflight binding resolution, MCP lifecycle ownership and
  idempotent teardown.
- Delegation: `praxo.delegation04_limits`, `praxo.delegation04_root`,
  `praxo.delegation04_manager`, and `praxo.delegation04_trace` provide explicit
  root budgets, frozen scope, inherited policy, admission/reservation/
  dispatch/release/cancel boundaries, and real Agent child runs.

Acceptance evidence (status `parity` on the shared native core, Phase P2):
`GOV4-01`..`GOV4-03`, `CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`, and
`DELEG4-01`..`DELEG4-06` are covered by native tests in
`language/matlab-octave-core/tests/test_contract04_*.m` and
`language/matlab/tests/`. The legacy `portable_config` `0.3.0` loader accepts
only `0.3.0` documents and rejects `0.4.0`. Native MATLAB/Octave execution is
single-threaded; delegation verifies the native serial admission boundary
rather than claiming concurrent threads. MCP lifecycle/transport tests use
caller-supplied loopback transport seams and real MCP client framing; they do
not claim native socket interoperability. Native MATLAB runtime and artifact
installation remain unverified.

## Optional Process Host

The shared `praxo.PluginProcess` Java-backed implementation has been tested only
under Octave. MATLAB runtime verification is pending. It is not full process-host
parity: cancellation, binary payloads, and concurrent calls remain unsupported.
