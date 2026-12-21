# Objective-C Parity

- Tier: core
- SPEC_VERSION: 0.3.0

Released source tag `objc/v0.18.0` releases the `0.3.0` execution contract.
Local validation uses clang 21.1.8 with GNUstep Base 1.31.1 on Windows and the
macOS CI job runs the same suite. Both cover all eleven vector groups, native
and execution tests, the public declaration snapshot, and an isolated packaged
allow/deny consumer. The agent integrates opt-in PII redaction, structured
output, call limits, and tool selection; fallback models are supported.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter. `n/a` marks a Go surface with no
Objective-C equivalent claim.

| Go symbol | Objective-C symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `PXRMessageCreate` | parity | P1 |
| `model.Request` | `PXRRequestCreate` | parity | P1 |
| `model.Response` | `PXRResponseCreate` | parity | P1 |
| `model.Usage` | `PXRUsageCreate` | parity | P1 |
| `tool.Tool` | `PXRToolCreate` | parity | P1 |
| `tool.SpecProvider` | `PXRToolSpecProvider` | parity | P1 |
| `tool.Registry` | `PXRAgentOptionsCreate` | partial | P1 |
| `event.Event` | `PXREventCreate` | parity | P1 |
| `event.Sink` | `PXREventSink` | parity | P1 |
| `policy.Decision` | `PXRDecisionCreate` | parity | P1 |
| `policy.PathChecker` | `PXRPathCheckerCreate` | parity | P1 |
| `memory.Store` | `PXRMemoryStoreCreate` | parity | P1 |
| `memory.Record` | `PXRMemoryRecordCreate` | parity | P1 |
| `checkpoint.Allowlist` | `PXRCheckpointAllowlistCreate` | parity | P1 |
| `agent/context.ContextBudget` | `PXRContextBudgetCreate` | parity | P1 |
| `agent/context.EstimateTokens` | `PXREstimateTokens` | parity | P1 |
| `agent.Agent` | `PXRAgentRun` | parity | P1 |
| `agent.Options` | `PXRAgentOptionsCreate` | parity | P1 |
| `agent.New` | `PXRAgentOptionsCreate` | parity | P1 |
| `agent/stream.StreamPart` | `PXRStreamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `PXRParseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `PXRStripToolCallMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `PXRParseInputJSON` | parity | P1 |
| `tool/jsonschema.Schema` | `PXRValidateSchema` | partial | P1 |
| `plugin.ParseManifest` | `PXRParseManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `PXRCallLimitCreate` | parity | P1 |
| `agent/middleware.FallbackModel` | `PXRModelCreateFallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PXRPIIRedact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PXRPIIRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `PXRStructuredOutputCreate` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `PXRToolSelectionCreate` | parity | P1 |

The JSON, path, pattern, and policy helpers are implementation utilities. See
`language/objc/README.md` for runtime, Unicode, regex, and security limits.

| `agent/hitl.Interrupt` | `PXRInterruptCreate` | parity | P2 |
| `agent/hitl.InterruptAction` | `PXRInterruptApprove` | parity | P2 |
| `agent/hitl.InterruptDecision` | `PXRInterruptDecisionCreate` | parity | P2 |
| `agent/hitl.InterruptHandler` | `PXRInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `PXRInterruptApproval` | parity | P2 |
| `agent.Options.Scope` | `PXRCandidateOptions.toolScope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `PXRCandidateOptions.allowWithoutPolicy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `PXRCandidateOptions.allRegisteredTools` (assembly-time name snapshot) | parity | P2 |
| `agent.Agent.Run` | `PXRCandidateRunner.runSession:prompt:error:` (revalidated, frozen effective configuration) | parity | P2 |

Released execution acceptance (not additional Go symbols):

- EXEC-01 effective call history: `PXRCandidateRunner.runSession:prompt:error:`
  rewrites recorded `toolCalls` to the final authorized ids, names and arguments
  and pairs results by final id. HITL and middleware edits do not mutate the
  original proposal.
- EXEC-02 model middleware ordering: `PXRCandidateOptions.modelMiddleware`
  applies one declared chain to both streaming and non-streaming calls.
- EXEC-03 batch outcome observation: `PXRCandidateOptions.onToolResult` plus
  `maxParallelTools` attempt every started entry and keep the first error primary.
- EXEC-04 cancellation/terminal ordering: `PXRCandidateOptions.cancellation` is
  checked before model access and before terminal commit; pre-commit cancellation
  prevents completion and exactly one terminal event is delivered.
- EXEC-05 primary error precedence: `PXRCandidateRunner` keeps the first primary
  error through `afterRun` cleanup and sink reporting failures.
- EXEC-06 completion delivery: `PXRCandidateRunner` reports
  `SINK_DELIVERY_FAILED` without emitting an opposite terminal event or claiming
  rollback.
- ERR-03 effect certainty: `PXRCandidateAssessEffects` and
  `PXRCandidateOutcomeCreate` keep execution state, reason code and effect
  certainty independent. Effect certainty is `committed`, `no-effect` or
  `unknown`; no code proves zero effects or authorizes retry without verified
  evidence and explicit retry safety.
- OBS-01 bounded metric labels: `PXRCandidateMetricLabels` accepts only `code`,
  `category` and `operation`; run/session ids, messages, tool names, URLs,
  arguments and causes are rejected.
- Exporter-specific metrics emission, durable effects, an effect ledger,
  execution-deadline integration, remote-code handling, SPEC-01 and
  secondary-error storage remain documented gaps, not accepted here.

## Execution 0.3.0 Release

Objective-C Core `0.12.0` releases contract `SPEC_VERSION` `0.3.0`. The stable
governed entry is `PraxoCandidate.h`, with coherent metadata in
`language/objc/CANDIDATE_VERSION`, `PXRCandidateVersion`,
`PXRCandidateTargetSpecVersion` and the released
`language/objc/api/0.12.0.txt` snapshot. Migration and remaining boundaries:
`language/objc/CHANGELOG.md` and `language/objc/CANDIDATE.md`.

Released public symbol inventory beyond the rows above:

- `PXRCandidateOptions` carries the legacy option dictionary, with omitted scope
  represented by `nil`, explicit empty scope by `@[]`, and independent
  `allowWithoutPolicy` and `allowAllRegisteredTools` boolean opt-outs.
- `PXRCandidateRunner.runSession:prompt:error:` revalidates and copies the
  effective configuration at every entry, including direct construction. It
  snapshots model, Policy, sink, middleware, model middleware, cancellation and
  tool-result callback references, scoped tool bindings, advertised names,
  budgets and request configuration. Referenced service internals remain
  caller-owned.
- `PXRCandidateOptions.modelMiddleware` applies the same declared ordering to
  streaming and non-streaming calls. `afterRun`, `cancellation`, `onToolResult`
  and `maxParallelTools` expose cleanup precedence, pre-commit cancellation,
  bounded batch outcome observation and a sequential batch observer. The Core
  does not create threads.
- `PXRCandidateCategoryKey` and `PXRCandidateOperationKey` extend the existing
  `PXRCodeKey` classification. `PXRExecutionProjection` contains only
  `code`, `category`, and `operation`; candidate `run.failed` events use it.
- `PXRExecutionFailureAtBoundary`, `PXRExecutionClassify`,
  `PXRExecutionBoundaryExists`, `PXRExecutionProjection`,
  `PXRExecutionCategory`, and `PXRExecutionOperation` provide the finite
  boundary table and stable catalog codes without message parsing.
- `PXRCandidateAssessEffects`, `PXRCandidateOutcomeCreate`,
  `PXRCandidateEffectCertaintyValues`, `PXRCandidateExecutionStateValues`,
  `PXRCandidateEffectAssessment` and `PXRCandidateExecutionOutcome` expose
  ERR-03 effect certainty. `PXRCandidateMetricLabels` exposes OBS-01 bounded
  metric labels.

Deterministic protocol: `language/objc/tests/candidate.m` covers GOV-01 through
GOV-05 and ERR-01/ERR-02. `language/objc/tests/execution.m` adds named native
tests for EXEC-01 through EXEC-06, ERR-03 and OBS-01, included by
`language/objc/run-tests.py`. The conformance runner and API generator target
`0.3.0`; default `python language/objc/api-snapshot.py --check` verifies the
released `api/0.12.0.txt`. The isolated packaged consumer in
`language/objc/examples/consumer` stages the pod source set outside the checkout
and checks allow and deny governance.

Honest gaps: the Objective-C Core does not create threads and runs parallel
tools as a bounded batch observer. It does not implement an exporter-specific
metrics pipeline, durable effects, an effect ledger, exactly-once execution,
secondary-error storage, execution-deadline integration, native remote-code
handling, or full Go hook parity. These remain documented gaps rather than
accepted. `objc/v0.18.0` is source-prepared; CocoaPods publication is a separate
step.
