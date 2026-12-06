# Dart Consumer

This example uses the source Dart Core with a deterministic model, one registered
`record` tool, an explicit tool scope, and a policy that permits only the
`public` target. It does not use a network or a live model.

The legacy entry (`consumer.dart`) uses `Agent`/`runAgent`. The governed
`0.3.0` entry (`candidate_consumer.dart`) uses `CandidateOptions` and
`CandidateRunner` with required Policy and explicit tool scope.

Run the legacy entry from the repository root:

```bash
dart language/dart/examples/consumer/consumer.dart
```

Run the governed packaged consumer from `language/dart`:

```bash
dart run examples/consumer/candidate_consumer.dart
```

The isolated packaged artifact check stages `pubspec.yaml` and `lib/` into a
temporary `praxo_core` package, creates a separate `dart pub` consumer with a
path dependency, and runs both governance scenarios against the staged package:

```bash
python examples/consumer/packaged_test.py
```

Expected output:

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
dart packaged consumer passed
```

The allowed call invokes the tool once. The denied call is rejected before
`invoke`, so the in-memory counter stays at zero. The examples print a failure
line and exit nonzero when either check does not hold.

This verifies a deterministic allow/deny path only. It does not prove live-model
quality, authentic identity, durable approvals, isolation, or effect
reconciliation.
