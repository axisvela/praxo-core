# Delphi / Free Pascal Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `delphi/v0.8.0` ships a native Core implementation verified
with Free Pascal 3.2.2 on Windows i386. It passes all eleven vector groups, native
tests, and the public API snapshot. The commercial Delphi compiler and other
targets are not independently verified. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter. Runtime and middleware helpers are provided; the callback-based agent
loop is synchronous and does not automatically apply every opt-in helper.

| Go symbol | Delphi/Free Pascal symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `PraxoMessageWire` | parity | P1 |
| `model.Request` | `PraxoRunAgent` | partial | P1 |
| `model.Response` | `PraxoRunAgent` | partial | P1 |
| `model.Usage` | `PraxoRunAgent` | partial | P1 |
| `tool.Tool` | `PraxoRunAgent` | partial | P1 |
| `tool.Registry` | `PraxoSelectTools` | partial | P1 |
| `event.Event` | `PraxoEventEmit` | parity | P1 |
| `event.Sink` | `PraxoEventNew` | parity | P1 |
| `policy.Decision` | `PraxoPathCheck` | parity | P1 |
| `policy.PathChecker` | `PraxoPathChecker` | parity | P1 |
| `memory.Store` | `PraxoMemoryNew` | parity | P1 |
| `memory.Record` | `PraxoMemoryPut` | parity | P1 |
| `checkpoint.Allowlist` | `PraxoCheckpointNew` | parity | P1 |
| `agent/context.ContextBudget` | `PraxoCompactContext` | parity | P1 |
| `agent/context.EstimateTokens` | `PraxoEstimateTokens` | parity | P1 |
| `agent.Agent` | `PraxoRunAgent` | parity | P1 |
| `agent.Options` | `PraxoRunAgent` | partial | P1 |
| `agent.New` | `PraxoRunAgent` | partial | P1 |
| `agent/stream.StreamPart` | `PraxoStreamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `PraxoParseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `PraxoStripToolCallMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `PraxoParseJSON` | partial | P1 |
| `tool/jsonschema.Schema` | `PraxoValidateSchema` | partial | P1 |
| `plugin.ParseManifest` | `PraxoValidateManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `PraxoCallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `PraxoFallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PraxoPiiRedact` | parity | P1 |
| `agent/middleware.StructuredOutput` | `PraxoStructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `PraxoSelectTools` | parity | P1 |

| `agent/hitl.Interrupt` | `PraxoRunAgentSession` | parity | P2 |
| `agent/hitl.InterruptAction` | `PraxoAgentOptionsNew` | parity | P2 |
| `agent/hitl.InterruptDecision` | `PraxoRunAgentSession` | parity | P2 |
| `agent/hitl.InterruptHandler` | `PraxoAgentOptionsNew` | parity | P2 |
| `agent.Options.OnInterrupt` | `PraxoAgentOptionsNew` | parity | P2 |

## Unreleased Execution 0.3.0 Candidate

The `language/delphi/praxo_candidate*.pas` units are an opt-in, unreleased
integration toward execution contract 0.3.0. It is not Delphi/Free Pascal
acceptance of 0.3.0. The shipped `PraxoSpecVersion`, `PraxoSdkVersion`, `VERSION`,
released API snapshot, and permissive default
`PraxoRunAgent`/`PraxoRunAgentSession` behavior remain unchanged.

Candidate surface (opt-in, unreleased):

- Options and effective controls: `PraxoCandidateOptionsNew`, `PraxoCandidateEffectiveOptions`.
- All-registered snapshot: `PraxoCandidateAllRegisteredTools`.
- Governed run entry: `PraxoCandidateRun`.
- Error projection: `PraxoCandidateProject`.

The candidate record adds `AllowWithoutPolicy` and `AllowAllRegisteredTools` as
independent explicit opt-outs, a distinct `HasToolScope` flag so an omitted scope
is not mistaken for an explicit empty scope, `RegisteredTools` for the
all-registered name snapshot, and `StreamingSupported` for the unsupported-stream
boundary. `EPraxoCandidateFailure` is a candidate-only exception carrying stable
`Code`, `Category`, `Operation`, a locally retained native cause, and an
allowlisted `Projection`.

Run entry revalidates missing Policy (`AGENT_POLICY_REQUIRED`) and omitted scope
(`AGENT_TOOL_SCOPE_REQUIRED`), allows an explicit empty scope with zero tools, and
copies the effective scope, hooks and callbacks so later source mutation cannot
widen authority. Policy, approval, scope and other safety checks remain
independent; neither opt-out disables the other. `PraxoCandidateAllRegisteredTools`
copies registry names at assembly so later registrations do not add permission.

Failures are classified through a finite trusted boundary table into a stable
code/category/operation. Covered boundaries include Policy evaluation and denial,
model generation and provider streaming, unsupported streaming (distinct from
stream delivery), stream-consumer delivery, tool scope, invocation and result
serialization, event-sink emission, completion delivery and step/token limits.
Candidate `run.failed` events carry only `code`, `category` and `operation`;
native messages and causes remain local. A failure while reporting an existing
primary failure does not replace it, and a failed `run.completed` delivery does not
emit an opposite `run.failed` event.

Deterministic protocol: `language/delphi/tests/candidate_tests.lpr`, compiled and
run by `python language/delphi/run-tests.py`, covers GOV-01 through GOV-05,
effective-copy isolation, trusted identity preservation, unknown-remote fallback,
native cause retention, projection allowlisting, stream unsupported/delivery
separation, and primary-failure precedence. The eleven conformance vector groups
remain the shipped 0.2.0 baseline. Outstanding evidence includes final packaged
artifacts, complete ERR-01/02/03 and EXEC-01 through EXEC-06 acceptance, metrics
and exporter privacy, and full 0.3.0 acceptance records. Service hooks remain
caller-owned dependencies rather than deeply frozen runtime state.
