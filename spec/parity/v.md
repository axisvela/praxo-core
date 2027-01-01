# V Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `v/v0.23.0` (version `0.23.0`, source tag not created yet; staged in source metadata) binds execution contract `0.4.0` for governance,
portable configuration/MCP and governed delegation; VPM publication is recorded
separately. `v/v0.20.0` shipped the native core loop plus the
released governed execution path bound to `SPEC_VERSION` 0.3.0; legacy 0.3.0
portable-config loaders remain bound to 0.3.0 and reject 0.4.0 documents. The
Core passes all eleven active vector groups, its native tests including the
named execution-contract regressions, contract04 suites, and its public API
snapshot (`api/0.23.0.txt`). The `candidate` module is part of the
`0.12.0` API snapshot: it adds required Policy and tool-scope controls, tool/model
middleware, batch outcome observation, cancellation ordering, effect certainty and
bounded metric labels over the permissive `praxo` entry point. `partial` marks a
surface that covers the vector behavior and common path but not every optional Go
hook or provider adapter; `n/a` marks a Go surface with no V equivalent claim.
Streaming wire encodings, built-in provider adapters and plugin hosts are not
provided. `praxo.callback_model` accepts a synchronous consumer function from
`Request` to `!Response`; errors propagate and can trigger
`praxo.fallback_model`.

| Go symbol | V symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.Message` | parity | P1 |
| `model.Request` | `praxo.Request` | parity | P1 |
| `model.Response` | `praxo.Response` | parity | P1 |
| `model.Usage` | `praxo.Usage` | parity | P1 |
| `tool.Tool` | `praxo.Tool` | parity | P1 |
| `tool.SpecProvider` | `praxo.tool_spec_for` | parity | P1 |
| `tool.Registry` | `praxo.AgentOptions` | partial | P1 |
| `event.Event` | `praxo.Event` | parity | P1 |
| `event.Sink` | `praxo.Sink` | parity | P1 |
| `policy.Decision` | `praxo.Decision` | parity | P1 |
| `policy.PathChecker` | `praxo.PathChecker` | parity | P1 |
| `memory.Store` | `praxo.MemoryStore` | parity | P1 |
| `memory.Record` | `praxo.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo.run_agent` | parity | P1 |
| `agent.Options` | `praxo.AgentOptions` | parity | P1 |
| `agent.New` | `praxo.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `praxo.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo.pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.interrupt_approve` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` / `on_interrupt_decision` | parity | P2 |
| `agent.Options.Scope` | `candidate.CandidateControls.tool_scope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `candidate.CandidateControls.allow_no_policy` | parity | P2 |
| `agent.Options.AllowedTools` | `candidate.CandidateControls.allow_all_tools` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `candidate.assemble_candidate` | parity | P2 |
| `agent.NewGoverned` | `candidate.assemble_candidate` | parity | P2 |
| `agent.Agent.Run` | `candidate.Candidate.run` | parity | P2 |
| `agent.Options.Policy` | `praxo.AgentOptions.policy` / `policy_action` | parity | P2 |
| `agent.Options.RequirePolicy` | `praxo.AgentOptions.require_policy` | parity | P1 |
| `agent.Options.ModelMiddleware` | `praxo.AgentOptions.model_middleware` | parity | P2 |
| `agent.ModelMiddleware` | `praxo.ModelMiddleware` | parity | P2 |
Tool-result observation hook: `praxo.AgentOptions.on_tool_result` (EXEC-03).

Released execution acceptance for requirements without an additional Go symbol:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allow_no_policy` is independently set. Status: parity. Phase: P1.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit `[]`
  allows zero tools. Status: parity. Phase: P1.
- GOV-03: `assemble_candidate` snapshots all-registered and explicit scope names
  at assembly. Status: parity. Phase: P2.
- GOV-04: every `Candidate.run` entry revalidates and copies the effective
  configuration; referenced service internals remain caller-owned. Status:
  partial. Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  Policy denial, approvals, cancellation or limits. Status: parity. Phase: P1.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after tool middleware replacement, HITL edit
  and HITL respond; the original proposal is not mutated. Status: parity. Phase:
  P2.
- EXEC-02: streaming and non-streaming calls compose the same declared
  `model_middleware` ordering around one base model call. Status: parity. Phase:
  P2.
- EXEC-03: every started batch outcome reaches `on_tool_result`, including an
  outcome after an earlier failure; the first error stays primary. Status:
  parity. Phase: P2.
- EXEC-04: pre-commit cancellation prevents completion with exactly one terminal
  event; a committed completion is not overwritten. Status: parity. Phase: P2.
- EXEC-05: the first primary tool error survives secondary cleanup and reporting
  failures. Status: parity. Phase: P2.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`. Status: parity. Phase: P2.
- ERR-01: boundaries expose stable catalog codes independent of message text.
  Status: parity. Phase: P1.
- ERR-02: native causes are retained locally and excluded from the default
  `code`/`category`/`operation` projection. Status: parity. Phase: P2.
- ERR-03: execution state, reason code and effect certainty stay independent;
  certainty defaults to `unknown` and a code never authorizes retry. Status:
  parity. Phase: P2.
- OBS-01: `candidate_metric_labels` accepts only `code`, `category` and
  `operation` and rejects correlation ids, messages, tool names, URLs, arguments
  and causes. Status: parity. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

## Execution Contract 0.3.0

V package `0.12.0` releases contract `SPEC_VERSION` 0.3.0. The `candidate` module
is part of the released API snapshot; `praxo.run_agent` remains the permissive
compatibility path. The default `python language/v/api-snapshot.py --check`
verifies `language/v/api/0.12.0.txt`, which includes the formerly candidate-only
governance and execution symbols. Migration notes and remaining boundaries are in
`language/v/CANDIDATE.md` and `language/v/CHANGELOG.md`.

Released public symbol inventory beyond the rows above:

- `candidate_released_spec_version` reports the `0.3.0` released contract binding;
  `candidate_target_spec_version` remains the target marker.
- `candidate_controls` builds the governed scope/opt-out controls. Omitted scope
  is `none`, explicit empty scope is `[]string{}`, and `allow_no_policy` and
  `allow_all_tools` are independent boolean opt-outs.
- `candidate_model_middleware`, `candidate_tool_middleware`,
  `candidate_on_tool_result`, `candidate_cancellation` and `candidate_after_run`
  bind the declared execution seams onto `praxo.AgentOptions`.
- `praxo.Tool.invoke_result` is the fallible tool invocation seam; it records
  `TOOL_INVOCATION_FAILED` at `tool.invoke` and continues the started batch.
- `candidate_effects`, `candidate_outcome`, `candidate_effect_certainties` and
  `candidate_execution_states` expose ERR-03 effect certainty as `committed`,
  `no-effect` or `unknown`. Certainty defaults to `unknown`; retry requires
  verified effect evidence plus explicit retry safety.
- `candidate_metric_labels` exposes OBS-01 bounded metric labels. Run/session
  identifiers, messages, tool names, URLs, arguments and causes are rejected.
- `CandidateError` retains a native `CandidateCause` locally; `candidate_classify`
  and `candidate_project` provide the finite boundary catalog and the allowlisted
  `code`/`category`/`operation` projection used for `run.failed` events.
  Unsupported streaming is distinct from provider stream and stream delivery
  failure.

Deterministic native protocol: `language/v/tests/run.v` covers GOV-01 through
GOV-05, ERR-01/02 and the named execution regressions
`exec01_effective_history`, `exec01_hitl_history`,
`exec01_hitl_respond_history`, `exec02_model_middleware_order`,
`exec03_batch_outcome_observation`,
`exec04_cancellation_commit_ordering`, `exec05_primary_error_precedence`,
`exec06_completion_delivery_failure`, `err03_effect_certainty` and
`obs01_metric_labels`. `language/v/conformance/run.v` runs the eleven
`SPEC_VERSION` 0.3.0 vector groups.

## Staged 0.4.0 Components

Public native entry points: `praxo.contract04_config` (`contract04_bindings`, `contract04_mcp_plan`, `contract04_assemble`, `contract04_assemble_bytes`, `Contract04AssemblyHandle`, `Contract04Bindings`, `Contract04McpPlan`, `Contract04ExtensionInstaller`), `praxo.contract04_config_schema` (`contract04_parse_contract04`, `contract04_validate_text`, `contract04_schema_diagnostics`, `contract04_semantic_diagnostics`), `praxo.contract04_json`, `praxo.contract04_lifecycle`, `praxo.contract04_delegation` (`contract04_new_delegation`, `contract04_new_delegation_config`, `admit`, `reserve`, `dispatch`, `release`, `call`, `cancel`, `launch_agent`, `contract04_run_delegated_agent`), `praxo.contract04_meta` (`contract04_spec_version`, `contract04_sdk_version`, `contract04_sha256_text`), and governance through `praxo.run_agent` approval snapshot integrity, final reauthorization and policy backend error classification.

- Governance `GOV4-01`..`GOV4-03`: 11 common `governance.json` vectors on real `praxo.run_agent` paths; Go-only seam skipped with declared reason (`language/v/praxo/spec04suite/spec04suite.v`).
- Portable configuration/MCP `CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`: 40 `config-manifest.json` cases, 8 `configuration.json` scenarios, strict numeric/non-finite rejection, preflight-before-open, owned/borrowed cleanup, revision pin, legacy 0.3.0 isolation, lifecycle/strictness=5.
- Governed delegation `DELEG4-01`..`DELEG4-06`: 17 `delegation.json` traces (46 steps), root/reservation edges=6, 11 real-Agent tests with shared budgets, inherited policy, scope/depth immutability, cancellation and concurrent admission admitted=4 denied=20.

Local no-exe workflow: `language/v/tests/run_spec04_local_noexe.py` compiles a shared library and runs it through Python ctypes with zero executable creation. Packaged-artifact acceptance: `language/v/tests/run_spec04_artifact_consumer.py` stages the canonical split package and performs omission negative control on the staged delegation module. Source tag `v/v0.23.0` is not created yet (staged in source metadata).

Packaged consumer: `language/v/packaged-consumer.py` stages the `praxo` and
`candidate` modules in an isolated temporary directory outside the checkout and
runs governed allow and Policy-deny scenarios from the staged artifact with no
checkout load path.

Remaining gaps stay `partial` or `n/a` rather than accepted: full exporter
privacy for arbitrary application sinks, durable effects or an effect ledger,
execution-deadline integration, remote framework code handling, secondary-error
storage, full Go hook parity, live provider verification and external registry
publication. The Go reference tests remain reference evidence; the native V tests
above establish the V behavior.
