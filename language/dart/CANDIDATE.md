# Dart Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Dart acceptance of spec 0.3.0. The package
version remains 0.10.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

The candidate lives in a separate library entry point so the shipped
`package:praxo_core/praxo_core.dart` surface is unchanged.

```dart
import 'package:praxo_core/candidate.dart';
import 'package:praxo_core/praxo_core.dart';

void main() {
  final options = CandidateOptions(
    StaticModel('No tools are available.'),
    scope: const <String>[],
    allowWithoutPolicy: true,
  );
  final result =
      CandidateRunner(options).run(const Session(id: 'example'), 'Hello');
  print(result.output);
}
```

For normal governed execution, provide `policy` and an explicit
`scope: ['read_document']`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; an omitted scope (`scope == null`) rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `run` entry before
events, Policy, model calls or tools. Building a `CandidateRunner` is not
validation; every call revalidates the current options.

`scope: const <String>[]` is valid and advertises and permits no tools, even
when `requireToolScope` is set. `allowWithoutPolicy` and
`allowAllRegisteredTools` are independent explicit opt-outs. Neither disables a
configured Policy approval, selector, cancellation or resource limit.
`requirePolicy` still prevents a missing Policy even with the Policy opt-out.

`allRegisteredTools()` snapshots registry names when it is called. Later
registrations do not expand that runner's authority, even if the snapshot was
empty. Build new options to refresh the snapshot. A scope and the all-tools
opt-out cannot be combined. Scope names must be nonempty strings; an
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used.

## Compatibility And Freeze

`Agent(AgentOptions(...))` remains the shipped compatibility path: missing
Policy and empty `allowedTools` are permissive. Candidate controls are separate
from the legacy `allowedTools` field; a nonempty legacy list does not infer
candidate scope.

At candidate run entry the model, Policy, sink, callbacks, tool registry
membership, scope names, system prompt, tool choice, context budget, step and
token limits, and streaming handler are copied into an internal plan. Mutating
the source options during a run cannot swap those references, widen scope,
replace registry entries or change the copied request configuration. Later runs
take a new plan and repeat validation.

Models, tools, policies, callbacks and sinks remain caller-owned service
objects. Their internal mutable state is not deep-cloned or made thread-safe;
these dependencies must enforce their own invariants. This limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`CandidateError` extends `PraxoError` and adds local `category`, `operation`,
an optional native `cause`, and `projection`. The projection allowlist is only
`code`, `category` and `operation`; raw messages, causes and credentials are not
projected. Candidate `run.failed` events use this projection.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool resolution, tool invocation,
tool-result serialization, event-sink emission, stream-consumer delivery, hooks
and cleanup. Unsupported streaming uses `MODEL_OPERATION_UNSUPPORTED`, distinct
from `STREAM_DELIVERY_FAILED`. Native timeouts and arbitrary properties do not
establish deadline or cancellation identity.

Existing framework errors with known codes retain identity and their owning
operation through wrapping rather than message parsing. The boundary vocabulary
is finite; unknown operations fall back to `EXECUTION_INTERNAL` at
`run.execute`. Failure-reporting sink errors do not replace an existing primary
failure. Failure delivering `run.completed` does not emit an opposite
`run.failed` event.

## Verification And Gaps

```powershell
& D:/dev/dart/dart-sdk/bin/dart.exe run test/run.dart
& D:/dev/dart/dart-sdk/bin/dart.exe run conformance/run.dart
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

`language/dart/test/run.dart` includes the deterministic candidate regressions.
The existing conformance command still runs exactly the eleven 0.2.0 fixture
groups; no new fixture groups or published release declarations are implied.
Candidate API metadata in `language/dart/CANDIDATE_VERSION` selects the additive
`api/0.11.0.txt` snapshot, leaving released snapshots intact. Regenerate and
check it with `python api-snapshot.py --candidate` and
`python api-snapshot.py --candidate --check`.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, streaming model-middleware ordering, full batch result
observation, atomic cancellation/commit ordering, secondary-failure storage,
uniform middleware/hook/error propagation, complete legacy and adapter mappings,
and separate execution/delivery/effect outcomes. No retries or zero-effects
guarantee can be inferred from any code. Default error projection alone does
not establish metrics/exporter conformance or full ERR/OBS acceptance.
