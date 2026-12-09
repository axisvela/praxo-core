# Dart Cross-Platform Field Service Review

A cross-platform mobile domain example for Flutter/iOS/Android hosts. The agent
reads an application-owned inspection, answers a technician question, and drafts a
review-only field action. It never dispatches a work order.

## Workflow

1. The mobile host opens the inspection.
2. The agent calls `read_inspection` for the app-owned fixture.
3. A question returns a review answer; a draft request calls `draft_review`.
4. The draft is `review_only` and records the technician.
5. `dispatch_work_order` is registered but out of scope, so dispatch is denied.

## Files

- `lib/field_service_review.dart` — host store, governed agent, policy, and draft.
- `bin/field_service_review.dart` — deterministic CLI demo.
- `test/run_tests.dart` — dependency-free checks.
- `mobile/README.md` — Flutter host boundary sketch.

## Run

From this directory:

```bash
dart pub get
dart run bin/field_service_review.dart
dart run test/run_tests.dart
```

Expected: `dart field service review tests passed`.

## Limits

- Fixture inspection and deterministic model; no live model or real mobile data.
- No dispatch, work-order write, camera/location/device integration, durable
  store, production identity, app-store package, or cross-platform UI runtime
  acceptance. The shared Dart domain is the tested layer.
- Reference application source only; not portfolio acceptance.
