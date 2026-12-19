# Delphi/Free Pascal Execution Contract

This is the released Delphi/Free Pascal implementation of execution contract
0.3.0 for praxo-core (praxocore). `PraxoSpecVersion` is `0.3.0`,
`PraxoSdkVersion` and `VERSION` are `0.12.2`, and `api/0.12.2.txt` is the
current API snapshot for the prepared packaging patch. Its public API is unchanged
from `0.12.0`. The legacy permissive `PraxoRunAgent` and
`PraxoRunAgentSession` default is preserved for callers that have not adopted the
governed surface.

The governed surface lives in `praxo_candidate.pas`, with
`praxo_candidate_types.pas`, `praxo_candidate_errors.pas`,
`praxo_candidate_controls.pas`, `praxo_candidate_model.pas`,
`praxo_candidate_context.pas`, and `praxo_candidate_runtime.pas` for options,
classification, controls, model middleware, run state, and the execution loop.
`praxo_execution.pas` adds outcome and bounded metric-label helpers. The released
`api/0.12.0.txt` snapshot includes this execution surface.

## Opt In

```pascal
uses SysUtils, fpjson, praxo, praxo_agent, praxo_candidate;

var
  Host: TPraxoAgentHost;
  Options: TPraxoCandidateOptions;
  Scope: TPraxoAgentStringArray;
  Result: TPraxoAgentResult;
begin
  SetLength(Scope, 0);
  Options := PraxoCandidateOptionsNew;
  Options.AllowWithoutPolicy := True;
  Options.HasToolScope := True;
  Options.AllowedTools := Scope;
  Result := PraxoCandidateRun(Host, 'Hello', Options);
  if Result.Messages <> nil then
    Result.Messages.Free;
end;
```

For normal governed execution, assign `Options.Policy` or `Options.Authorize`,
set `HasToolScope := True`, and provide an explicit `AllowedTools` list. A
missing Policy rejects with `AGENT_POLICY_REQUIRED`; an omitted scope rejects
with `AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `PraxoCandidateRun`
entry, before events, Policy, model calls, or tools. Construction alone is not
validation.

`HasToolScope := True` with an empty `AllowedTools` array is valid and permits no
tools, including when `RequireToolScope` is set. `AllowWithoutPolicy` and
`AllowAllRegisteredTools` are independent explicit opt-outs. Neither disables an
existing Policy, approval, selector, cancellation, or resource limit.
`RequirePolicy` and `RequireToolScope` still reject a missing Policy or scope even
with their respective opt-out enabled.

## Scope Snapshot

`PraxoCandidateAllRegisteredTools(Registered, Scope)` copies registry names at
assembly. Later registrations do not expand this scope, even when the snapshot was
empty; build another snapshot to refresh it. Alternatively, set
`AllowAllRegisteredTools := True` and `RegisteredTools`; run entry copies the
current names. A scope and the all-tools opt-out cannot be combined. Scope names
must be nonempty strings. An explicitly scoped but unregistered name still fails
`AGENT_TOOL_NOT_ALLOWED` when a call attempts to use it.

At run entry the governed path also snapshots tool bindings by calling
`TPraxoAgentHost.ResolveTool(Name)` for every effective scope name. Invocation
uses `TPraxoAgentHost.InvokeTool(Instance, Name, Arguments)` and the captured
instance, so later same-name registry replacement on the host does not change
the executed tool. The default `ResolveTool` returns `nil` and the default
`InvokeTool` delegates to legacy `Invoke(Name, Arguments)`, preserving existing
hosts. Host-owned tool objects remain caller-owned service dependencies and are
not deep-cloned.

## Compatibility And Freeze

`PraxoRunAgent` and `PraxoRunAgentSession` remain the shipped compatibility path:
missing Policy and an empty `AllowedTools` list are still permissive, and legacy
error identities are unchanged. Adopting `PraxoCandidateRun` is explicit and can
introduce earlier rejections.

At candidate run entry, the effective options record, resolved scope, callbacks,
and streaming flag are copied before dispatch. Mutating the source record after
validation cannot swap callbacks, widen scope, or change the copied limits or
session identity within that run. A later run takes a new copy and repeats
validation. Models, tools, Policy hooks, approval hooks, and delta consumers
remain caller-owned service references; their internal mutable state is not
deep-cloned or made thread-safe.

## Candidate Errors

`EPraxoCandidateFailure` is a candidate-only exception with `Code`, `Category`,
`Operation`, a locally retained `NativeCause`, and `Projection`. It is not a
subclass of `EPraxoAgent`. Candidate consumers can catch it directly or catch
`Exception`.

Trusted framework identities are preserved through wrapping. Boundary
classification uses a finite table rather than message parsing. `PraxoCandidateProject`
returns only `code`, `category`, and `operation`; unknown or ambiguous legacy
identities project as `EXECUTION_INTERNAL` while the native exception remains
available locally. Unsupported streaming reports `MODEL_OPERATION_UNSUPPORTED`
and is distinct from `STREAM_DELIVERY_FAILED`. Policy denial, Policy evaluation
failure, scope denial, approval denial, tool invocation failure, tool result
failure, event-sink failure, and model failure stay distinct.

Candidate `run.failed` events use this projection, never raw exception messages.
A reporting-sink failure does not replace an existing primary failure. A failure
delivering `run.completed` does not emit an opposite `run.failed` event. These are
limited safeguards, not a complete execution outcome or effect-certainty
protocol.

## Execution Behavior

- EXEC-01: the loop records the final authorized name, id and arguments for each
  tool call into the assistant proposal in conversation history, and tool result
  messages pair with those effective ids. The original model proposal is not
  mutated.
- EXEC-02: `TPraxoModelMiddlewareHook` entries are applied in declared order around
  one base handler; streaming and non-streaming calls share the same ordering.
- EXEC-03 and EXEC-05: every started batch outcome is reported through
  `TPraxoToolResultHook`, including outcomes after an earlier failure. The first
  primary error is preserved over secondary cleanup and reporting failures.
- EXEC-04: cancellation is checked before and after completion cleanup and before
  completion delivery. A pre-commit cancellation prevents `run.completed`; a
  committed `run.completed` is not overwritten by a later `run.failed`. Exactly
  one terminal event is delivered.
- EXEC-06: a failed `run.completed` delivery is classified as
  `SINK_DELIVERY_FAILED` and reported through `TPraxoDeliveryFailureHook` without
  an opposite `run.failed`.
- ERR-03: `TPraxoExecutionOutcome` keeps state, reason and effect certainty
  separate. Certainty is `committed`, `no-effect` or `unknown`; it is never
  inferred from a reason code. Retry is authorized only with a verified effect,
  explicit retry safety, and a certainty other than `unknown`.
- OBS-01: `PraxoMetricLabels` accepts only `code`, `category` and `operation`.
  Run/session identifiers, messages, tool names, URLs, arguments and causes are
  rejected.

## Verification And Gaps

```powershell
cd language/delphi
fpc -Mobjfpc -Scghi -O2 -Fu. -FEbuild praxo_candidate.pas
fpc -Mobjfpc -Scghi -O2 -Fu. -Futests -FEbuild tests/candidate_tests.lpr
./build/candidate_tests.exe
fpc -Mobjfpc -Scghi -O2 -Fu. -Futests -FEbuild tests/execution_behavior_tests.lpr
./build/execution_behavior_tests.exe
fpc -Mobjfpc -Scghi -O2 -Fu. -Futests -FEbuild tests/execution_outcome_tests.lpr
./build/execution_outcome_tests.exe
python run-tests.py
python api-snapshot.py --check
```

`tests/candidate_tests.lpr`, also compiled and run by `run-tests.py`, covers
GOV-01 missing Policy, GOV-02 omitted versus explicit empty scope, GOV-03
assembly-time name snapshots, GOV-04 per-entry revalidation and configuration
copies, and GOV-05 independent opt-outs. It also exercises trusted identity
preservation, unknown-remote fallback, native cause retention, projection
allowlisting, unsupported-versus-delivery streaming, completion-delivery
safeguards, and primary-failure precedence. `tests/execution_behavior_tests.lpr`
covers the named EXEC-01 through EXEC-06 behaviors, and
`tests/execution_outcome_tests.lpr` covers ERR-03 and OBS-01.

The released conformance command still runs exactly eleven `0.2.0` fixture
groups. Execution-contract regressions run separately; no new fixture groups are
implied. `tests/candidate_tests.lpr` includes `TestToolBinding`, which replaces
the host's current same-name tool during model generation and verifies that the
assembly-resolved original instance is invoked. Remaining gaps stay explicit:
there is no framework-owned registry class; binding is supplied by the host
through `ResolveTool` / `InvokeTool`. Service hooks and tool objects remain
caller-owned dependencies rather than deeply frozen runtime state, and full
exporter privacy, execution deadlines, secondary-error storage, live provider
verification and registry publication remain outside this release. No retry or
zero-effects guarantee can be inferred from any code.
