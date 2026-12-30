# Dart Governed Execution

Current source `0.22.0` targets contract `0.4.0` at pushed tag `dart/v0.22.0`.
`candidateVersion`, `targetSpecVersion` and `releasedSpecVersion` retain the
historical `0.3.0` path binding; the public `SPEC_VERSION` is now `0.4.0`.
See [README.md](README.md) and [CHANGELOG.md](CHANGELOG.md)
for native governance, `Contract04Config` and `Contract04Delegation` migration
and Windows-only verification. The legacy portable loader remains `0.3.0`.
The remainder records the original `0.3.0` migration, not current release metadata.

## Historical Execution Contract 0.3.0

This document records the Dart migration to execution contract `0.3.0`. The
release is Dart package `0.11.0`, `SPEC_VERSION` is `0.3.0`, source tag
`dart/v0.11.0`, and `api/0.11.0.txt` is the released public API snapshot.

`package:praxo_core/candidate.dart` remains the stable entry for governed
execution. The name is retained for compatibility; it is no longer an unreleased
opt-in. Missing Policy and omitted scope are rejected, explicit empty scope
authorizes zero tools, and assembly snapshots registered tool names and binds
the corresponding tool instances. Later same-name replacement does not change
advertised specs or execution, and later names do not widen scope.

## Migrate From 0.10.0

The legacy path is unchanged:

```dart
import 'package:praxo_core/praxo_core.dart';

void main() {
  final result = Agent(AgentOptions(StaticModel('done')))
      .run(const Session(id: 'legacy'), 'go');
  print(result.output);
}
```

That path keeps permissive defaults. To adopt required governance and execution
classification, start with `CandidateOptions` and `CandidateRunner`:

```dart
import 'package:praxo_core/candidate.dart';
import 'package:praxo_core/praxo_core.dart';

void main() {
  final options = CandidateOptions(
    StaticModel('No tools are available.'),
    scope: const <String>[],
  );
  options.policy = (_) => const Decision(allowed: true);
  final result =
      CandidateRunner(options).run(const Session(id: 'example'), 'Hello');
  print(result.output);
}
```

Set `scope` to `null` for omitted scope, `const <String>[]` for explicit empty
scope, and a name list for a bounded scope. Set `allowWithoutPolicy = true` or
`allowAllRegisteredTools = true` only as independent explicit opt-outs. Neither
disables a configured Policy, cancellation, approval, or the other control.

`CandidateRunner` snapshots registry entries at assembly. Every
`CandidateRunner.run` entry repeats validation and copies the effective
configuration before callbacks.

## Execution Behavior

- EXEC-01 rewrites the recorded assistant `toolCalls` to final authorized names,
  ids and arguments after middleware and approval edits. Tool results pair by
  the final id, and the original proposal is not mutated.
- EXEC-02 applies one declared `modelMiddleware` chain to both streaming and
  non-streaming calls. Each entry receives `(kind, request, onDelta, next)`.
- EXEC-03 observes every started parallel batch outcome through `onToolResult`,
  including after an earlier tool failure, and keeps the first error primary.
- EXEC-04 checks `cancellation` before the terminal commit. Pre-commit
  cancellation prevents completion; committed completion is not overwritten,
  and exactly one terminal event is delivered.
- EXEC-05 keeps the first primary error through `afterRun` cleanup, reporting,
  and event sink failures.
- EXEC-06 reports a `run.completed` delivery failure without emitting
  `run.failed` or claiming rollback.

`onToolResult(call, value, error)` observes batch outcomes. When
`maxParallelTools > 1`, the release runs its bounded batch observer so all
started entries are attempted; the Core still does not create threads.

## Errors, Effects And Metrics

`CandidateError` extends `PraxoError` with local `category`, `operation`, an
optional native `cause`, and `projection`. The allowlist is only `code`,
`category` and `operation`; raw messages, causes and credentials are not
projected. Covered unclassified failures receive stable catalog codes at Policy
evaluation, model generation/provider streaming, tool resolution, tool
invocation, tool-result serialization, event-sink emission, stream-consumer
delivery, hooks and cleanup.

`effects` and `outcome` keep execution state, reason code and effect certainty
independent. Effect certainty is `committed`, `no-effect` or `unknown`; it is
never inferred from a code. Cancellation, deadline and generic timeout leave
effects `unknown`. Retry is authorized only with verified effect evidence and
explicit `retrySafe`.

`metricLabels` accepts only `code`, `category` and `operation`. Run/session ids,
messages, tool names, URLs, arguments and causes are rejected. These are bounded
projection helpers, not an exporter implementation.

An optional run `deadline` enters a Zone-scoped deadline context, propagates
remaining time and ownership to nested calls, and maps expiry to
`AGENT_DEADLINE_EXCEEDED`. An optional `outcomeLedger` records exactly one
terminal `OutcomeRecord` per run; ledger failures and after-run/reporting
failures are retained locally as secondary errors without replacing the primary
result or error.

## Verification And Gaps

```powershell
& D:/dev/dart/dart-sdk/bin/dart.exe run test/run.dart
& D:/dev/dart/dart-sdk/bin/dart.exe run conformance/run.dart
python api-snapshot.py --check
```

The named EXEC/ERR/OBS tests run inside `language/dart/test/run.dart`. Default
`--check` verifies the released `api/0.11.0.txt`; `--candidate` is a compatibility
alias because `CANDIDATE_VERSION` now equals the released `VERSION`.

The isolated packaged consumer in `language/dart/examples/consumer` stages the
package through `dart pub` and checks allow and deny governance.

Outstanding boundaries: models, tools, policies, middleware, hook handlers and
sinks remain caller-owned service objects. Parallel tools are a bounded batch
observer. The Core does not provide durable execution, exactly-once effects, a
durable effect ledger, exporter-specific metrics emission, native remote-code
handling, or full Go hook parity. No retries or zero-effects guarantee can be
inferred from any code.
