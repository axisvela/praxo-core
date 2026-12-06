# Delphi/Free Pascal Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Delphi/Free Pascal acceptance of spec 0.3.0.
`PraxoSpecVersion` remains `0.2.0`, `PraxoSdkVersion` and `VERSION` remain
`0.11.0`, the released API snapshot is unchanged, and the shipped `0.2.0`
permissive default is preserved.

The candidate lives in `praxo_candidate.pas`, with `praxo_candidate_types.pas`,
`praxo_candidate_errors.pas`, and `praxo_candidate_controls.pas` for options,
classification, and execution controls. It is not part of the released core
interface and is not exported by `praxo.pas`, `praxo_agent.pas`, or the released
API snapshot.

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

## Verification And Gaps

```powershell
cd language/delphi
fpc -Mobjfpc -Scghi -O2 -Fu. -FEbuild praxo_candidate.pas
fpc -Mobjfpc -Scghi -O2 -Fu. -Futests -FEbuild tests/candidate_tests.lpr
./build/candidate_tests.exe
python run-tests.py
python api-snapshot.py --check
```

`tests/candidate_tests.lpr`, also compiled and run by `run-tests.py`, covers
GOV-01 missing Policy, GOV-02 omitted versus explicit empty scope, GOV-03
assembly-time name snapshots, GOV-04 per-entry revalidation and configuration
copies, and GOV-05 independent opt-outs. It also exercises trusted identity
preservation, unknown-remote fallback, native cause retention, projection
allowlisting, unsupported-versus-delivery streaming, completion-delivery
safeguards, and primary-failure precedence.

The released conformance command still runs exactly eleven `0.2.0` fixture
groups. Candidate regressions run separately; no new fixture groups or published
release declarations are implied. Outstanding evidence includes final packaged
artifact consumers and complete `0.3.0` acceptance records. Outstanding behavior
includes final authorized tool history reconciliation, stream model-middleware
ordering, full batch result observation, atomic cancellation/commit ordering,
secondary-failure storage, uniform middleware/hook/error propagation, complete
legacy and adapter mappings, and separate execution/delivery/effect outcomes. No
retry or zero-effects guarantee can be inferred from any code.
