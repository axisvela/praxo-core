# COBOL Parity

- Tier: core
- SPEC_VERSION: 0.4.0

Source tag `cobol/v0.21.0` (version `0.21.0`, staged tag not created on origin;
registry unpublished) ships the native GnuCOBOL Core bound to contract `SPEC_VERSION` 0.4.0.
Recorded checks cover all 65 normative vectors in the eleven active `0.4.0` groups,
plus native agent, candidate, behavior, execution-contract, JSON,
contract-boundary, SPEC 0.4.0 governance (11 common vectors plus 1 recorded Go-only
seam skip), portable configuration/MCP (40 manifest cases, 8 scenarios, isolated
legacy `0.3.0` loader `praxo-contract04-legacy`), governed delegation (17 traces and
11 real-Agent groups with documented serial admission/execution), adapter and
tooling tests, the released public API snapshot,
and an isolated packaged consumer. The governed `praxo-run-candidate` entry and
its validation, model-middleware, tool-observation, execution-outcome and
metric-label helpers are part of the released API snapshot; `praxo-run` remains
the permissive compatibility path. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter. `n/a` marks a Go surface with no COBOL equivalent claim.
`language/cobol/README.md` records bounded JSON, pattern, path-policy, plugin,
middleware, and capacity behavior.

| Go symbol | COBOL symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | model callback program | partial | P1 |
| `model.Message` | `px-messages` in `history.cpy` | partial | P1 |
| `model.Request` | `px-session` callback input | partial | P1 |
| `model.Response` | `px-response` | partial | P1 |
| `model.Usage` | `px-input-tokens`, `px-output-tokens` | partial | P1 |
| `tool.Tool` | tool dispatcher callback, `px-call`, `px-tool-result` | partial | P1 |
| `tool.SpecProvider` | `praxo-registry` spec operation and `px-reg-entry-parameters` | parity | P1 |
| `event.Event` | `px-event` | partial | P1 |
| `event.Sink` | event callback program | partial | P1 |
| `event.FilterSink` | `praxo-event` filter operation | partial | P1 |
| `event.MultiSink` | `praxo-event` multi operation | partial | P1 |
| `policy.Hook` | policy callback program, `px-action` | partial | P1 |
| `policy.Decision` | policy callback status | partial | P1 |
| `policy.PathChecker` | `praxo-policy`, `praxo-path-normalize` | partial | P1 |
| `memory.Record` | `px-mem-record` fields | partial | P1 |
| `memory.Store` | `praxo-memory` | partial | P1 |
| `checkpoint.Allowlist` | `praxo-checkpoint` | partial | P1 |
| `agent.Agent` | `praxo-run`, `praxo-run-candidate` | partial | P1 |
| `agent.Options` | `px-options`, `px-candidate-controls` | partial | P1 |
| `agent.Options.AllowedTools` | `px-allowed-tool-count`, `px-allowed-tools`, `px-cand-scope-*` | partial | P2 |
| `agent.StatusCancelled` | `px-cancel-program`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.OnStream` | `px-stream-program`, `px-stream-part` | partial | P2 |
| `agent.Options.MaxParallelTools` | `px-tool-batch-program`, `px-max-parallel-tools`, `tool-batch.cpy` | partial | P2 |
| `agent.Middleware` | `px-before-run-program*`, `px-before-tool-program`, `px-after-run-program*` | partial | P2 |
| `agent.Result` | `px-result` | partial | P1 |
| `agent.Session` | `px-session` | partial | P1 |
| `agent/context.ContextBudget` | `praxo-context` | partial | P1 |
| `agent/context.EstimateTokens` | `praxo-context` estimate operation | partial | P1 |
| `agent/stream.StreamPart` | `praxo-stream`, `stream.cpy` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo-toolcall` parse operation | partial | P1 |
| `toolcall.ParseInputJSON` | `praxo-toolcall` parse-input operation | partial | P1 |
| `toolcall.StripToolCallMarkup` | `praxo-toolcall` strip operation | partial | P1 |
| `tool/jsonschema.Schema` | `praxo-jsonschema`, `praxo-schema-scalar`, `praxo-schema-visit` | partial | P1 |
| `plugin.ParseManifest` | `praxo-plugin` | partial | P1 |
| `pkg/plugin/host/process.Host` | C `px_plugin_process_*_simple` ABI integration | partial | P3 |
| `agent/middleware.CallLimitMiddleware` | `praxo-middleware` call-limit operation | partial | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo-middleware` tool-selection operation | partial | P1 |
| `agent/middleware.FallbackModel` | `praxo-middleware` fallback operation | partial | P1 |
| `agent/middleware.StructuredOutput` | `praxo-middleware` structured operation | partial | P1 |
| `agent/middleware.PIIMiddleware` | `praxo-middleware` pii and pii-json operations | partial | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo-event` pii operation | parity | P1 |
| `tool.Registry` | `praxo-registry`, `praxo-registry-scoped` | partial | P1 |
| `agent/hitl.Interrupt` | `praxo-run` interrupt options | parity | P2 |
| `agent/hitl.InterruptDecision` | `px-interrupt` callback record | parity | P2 |
| `agent/hitl.InterruptHandler` | `px-interrupt-program` | parity | P2 |
| `agent.Options.OnInterrupt` | `px-interrupt-program`, `px-interrupt-count` | parity | P2 |

## Execution Contract 0.3.0

COBOL 0.12.0 releases the governed `praxo-run-candidate` entry and includes its
symbols in `api/0.12.0.txt`. The default `api-snapshot.py --check` verifies the
released snapshot; `--candidate` stays coherent at the same version. The
`praxo-run` entry remains the permissive compatibility path.

Released requirement status (native COBOL evidence):

- GOV-01 parity P2: missing Policy rejects with `AGENT_POLICY_REQUIRED` before
  any event, Policy, model access or tool access unless independently and
  explicitly opted out.
- GOV-02 parity P2: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; an
  explicit empty scope is valid and advertises and permits zero tools.
- GOV-03 parity P2: `px-cand-allow-all-tools` snapshots registered names at each
  run entry; later registration cannot widen permission.
- GOV-04 parity P2: every governed entry revalidates and copies effective
  configuration, including direct construction.
- GOV-05 parity P2: Policy and tool-scope opt-outs are independent and do not
  disable each other, Policy denial, cancellation, or resource checks.
- EXEC-01 parity P2: recorded effective call id/name/arguments and tool-result
  ids follow the final authorized values after middleware and HITL edits; the
  original proposal is not mutated. The bounded `px-effective-calls` record
  retains the latest authorized turn.
- EXEC-02 parity P2: the declared model middleware chain wraps the single model
  call used for both streamed and non-streamed delivery.
- EXEC-03 parity P2: every started batch outcome reaches the tool observer,
  including an outcome after an earlier failure, while the first error stays
  primary.
- EXEC-04 parity P2: accepted pre-commit cancellation prevents completion and
  emits exactly one terminal event; a committed completion is not overwritten.
- EXEC-05 parity P2: the first primary error survives secondary cleanup and
  reporting failures.
- EXEC-06 parity P2: a failed `run.completed` delivery reports
  `SINK_DELIVERY_FAILED` at `sink.emit` without rollback or an opposite
  `run.failed`.
- ERR-01 parity P2: covered boundaries expose stable catalog codes without
  parsing messages.
- ERR-02 parity P2: native causes stay local; the default projection carries only
  `code`, `category` and `operation`.
- ERR-03 parity P2: `praxo-execution-outcome` keeps state, reason and effect
  certainty independent; certainty defaults to `unknown`, and no code infers an
  effect or authorizes retry.
- OBS-01 parity P2: `praxo-execution-metric-label` accepts only `code`,
  `category` and `operation`; correlation ids, messages, tool names, URLs,
  arguments and causes are rejected.
- SPEC-01 partial P3: optional capability claims remain narrower than complete
  declared behavior.

Released execution symbols beyond the base table:

- `praxo-run-candidate`, `praxo-candidate-validate` and `px-effective-options`
  provide the governed entry, per-entry validation, and effective configuration
  copy.
- `px-cand-model-mw-count`, `px-cand-model-mw-programs`, `px-cand-model-mw-request`
  and `praxo-candidate-model-call` declare and execute the ordered model
  middleware chain.
- `px-cand-tool-observer-program`, `px-candidate-tool-observation` and
  `px-cand-after-run-program` provide outcome observation and cleanup.
- `px-effective-call-count` and `px-effective-calls` retain the final authorized
  call id, name, arguments and length for the current turn.
- `praxo-execution-outcome`, `px-execution-outcome` and
  `px-out-effect-certainty`, `px-out-retry-authorized`, `px-out-valid` expose
  ERR-03.
- `praxo-execution-metric-label`, `praxo-execution-metric-labels` and
  `px-metric-labels` expose OBS-01.
- `praxo-candidate-boundary`, `praxo-candidate-classify` and
  `praxo-candidate-project` retain the finite boundary table, stable
  classification and allowlisted projection.

Deterministic native protocol: `language/cobol/tests/candidate.cob` covers
GOV-01 through GOV-05 and ERR-01/ERR-02.
`language/cobol/tests/execution.cob`, run by
`python language/cobol/run-tests.py`, adds named native tests
`exec01-edit`, `exec01-hitl`, `exec02-order`, `exec03-batch`,
`exec04-precommit`, `exec04-committed`, `exec05-precedence`,
`exec06-delivery`, `err03-certainty` and `obs01-labels`.

Packaged consumer: `language/cobol/packaged-consumer.py` stages the shipped
`copy/` and `src/` trees in an isolated temporary directory outside the
checkout, compiles the governed entry against the staged copybooks, and runs
allow and Policy-deny scenarios against that artifact.

Structural limits are explicit, not silent gaps:

- BLOCKED: native exception unwrapping and structured cause chains. COBOL has no
  raise channel; failures are returned status values and the retained native
  cause is a status string.
- BLOCKED: native parallel worker execution and thread-atomic cancellation or
  commit. COBOL has no native threads; deterministic single-thread ordering and
  caller-delegated batch dispatch through `px-tool-batch-program` and
  `px-max-parallel-tools` are the reachable contract.

Remaining gaps stay partial rather than claimed: exporter-native metrics
emission, a durable effect ledger, execution-deadline integration, remote
framework code handling, full Go hook parity, live provider verification, and
external registry publication. The Go reference tests remain reference evidence;
the native COBOL tests above establish the COBOL behavior.

### Registry, runner, and persistence boundary

The COBOL registry is an in-process fixed-capacity store (up to 32 entries,
duplicate names replace, list order is sorted) with no concurrency or durable
storage semantics. `praxo-registry-scoped` and `registry-state.cpy` keep state
caller-owned per agent, replacing the legacy shared process-local
`praxo-registry`; both are ephemeral to the program invocation. The governed
runner and legacy entry are one-shot synchronous calls with callback-program
dispatch, not a persistent runner, daemon, queue, or async worker manager.
Callers must initialize and retain registry state for the lifetime of callback
use and must not assume persistence or cross-process sharing.

## SPEC 0.4.0 component entry points

- **Governance (`SPEC 0.4.0`)**: COBOL entry points: `praxo-run` (`src/agent.cob`); Public layouts: `api.cpy`, `inputs.cpy`, `interrupt-hooks.cpy`; Scope: 11 common vectors native; Go-only `on-tool-call` seam skipped with reason
- **Portable configuration / MCP**: COBOL entry points: `praxo-contract04-config`, `praxo-contract04-validate`, `praxo-contract04-preflight`, `praxo-contract04-lifecycle`, `praxo-contract04-sha256`; Public layouts: `contract04.cpy`, `contract04-hook.cpy`, `contract04-sha256.cpy`; Scope: `0.4.0` `contractVersion`; 40 manifest cases, 8 scenarios; legacy `0.3.0` isolated to `praxo-contract04-legacy`
- **Governed delegation**: COBOL entry points: `praxo-contract04-delegation`, `praxo-contract04-dlg-agent` (`contract04-dlg-*` model/tool/gate/cancel wrappers); Public layouts: `contract04-delegation.cpy`, `contract04-dstate.cpy`; Scope: 17 traces, 11 real-Agent groups; native serial admission and serial task execution
