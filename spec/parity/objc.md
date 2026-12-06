# Objective-C Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `objc/v0.7.0`. Local validation uses clang 21.1.8 with
GNUstep Base 1.31.1 on Windows and the macOS CI job runs the same suite. Both
cover all eleven vector groups, native tests, and the public declaration
snapshot. The agent integrates opt-in PII redaction, structured output, call
limits, and tool selection; fallback models are supported. `partial` marks a
surface that covers the vector behavior and common path but not every optional
Go hook or provider adapter.

| Go symbol | Objective-C symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `PXRMessageCreate` | parity | P1 |
| `model.Request` | `PXRRequestCreate` | parity | P1 |
| `model.Response` | `PXRResponseCreate` | parity | P1 |
| `model.Usage` | `PXRUsageCreate` | parity | P1 |
| `tool.Tool` | `PXRToolCreate` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `PXRStructuredOutputCreate` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `PXRToolSelectionCreate` | parity | P1 |

The JSON, path, pattern, and policy helpers are implementation utilities. See
`language/objc/README.md` for runtime, Unicode, regex, and security limits.

| `agent/hitl.Interrupt` | `PXRInterruptCreate` | parity | P2 |
| `agent/hitl.InterruptAction` | `PXRInterruptApprove` | parity | P2 |
| `agent/hitl.InterruptDecision` | `PXRInterruptDecisionCreate` | parity | P2 |
| `agent/hitl.InterruptHandler` | `PXRInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `PXRInterruptApproval` | parity | P2 |
| `agent.Options.Scope` | `PXRCandidateOptions.toolScope` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `PXRCandidateOptions.allowWithoutPolicy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `PXRCandidateOptions.allRegisteredTools` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `PXRCandidateRunner.runSession:prompt:error:` (candidate entry validation and configuration copy) | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Objective-C candidate API
version 0.11.0 is opt-in through `PraxoCandidate.h`, with coherent metadata in
`language/objc/CANDIDATE_VERSION` and the additive `language/objc/api/0.11.0.txt`
snapshot. It is not a release or full acceptance. Migration and remaining gaps:
`language/objc/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

- `PXRCandidateOptions` carries the legacy option dictionary, with omitted scope
  represented by `nil`, explicit empty scope by `@[]`, and independent
  `allowWithoutPolicy` and `allowAllRegisteredTools` boolean opt-outs.
- `PXRCandidateRunner.runSession:prompt:error:` revalidates and copies the
  effective configuration at every entry, including direct construction. It
  snapshots model, Policy, sink and callback references, scoped tool bindings,
  advertised names, budgets and request configuration. Referenced service
  internals remain caller-owned.
- `PXRCandidateCategoryKey` and `PXRCandidateOperationKey` extend the existing
  `PXRCodeKey` classification. `PXRExecutionProjection` contains only
  `code`, `category`, and `operation`; candidate `run.failed` events use it.
- `PXRExecutionFailureAtBoundary`, `PXRExecutionClassify`,
  `PXRExecutionBoundaryExists`, `PXRExecutionProjection`,
  `PXRExecutionCategory`, and `PXRExecutionOperation` provide the finite
  boundary table and stable catalog codes without message parsing.

Deterministic candidate protocol: `language/objc/tests/candidate.m`, included by
`language/objc/run-tests.py`, covers GOV-01 missing Policy before access; GOV-02
omitted versus explicit empty scope; GOV-03 assembly-time name snapshot; GOV-04
per-entry validation and configuration freezing; GOV-05 independent opt-outs,
configured denial, and retained safety checks. ERR-01/02 coverage exercises
boundary identity independent of message, native causes, framework identity
propagation, untrusted code properties, provider timeout handling, and privacy
projection. This is implementation evidence only, not requirement acceptance or
final-artifact consumer evidence.

The API generator supports `--candidate` for the additive snapshot; default
`--check` still verifies the untouched released snapshot. EXEC-01 through
EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy, execution deadline
integration, remote-code handling, secondary-error storage, and final-artifact
consumers remain incomplete or unverified. No 0.3.0 vector groups or release
bindings were added or changed.
