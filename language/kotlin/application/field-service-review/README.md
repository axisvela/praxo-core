# Kotlin Android Field Service Review

A Kotlin/JVM Android host example over the Java Core. The agent reads an
application-owned inspection, answers a technician question, and drafts a
review-only field action. Dispatch and work-order execution stay outside the
agent path.

## Workflow

1. The Android host opens an inspection.
2. The agent calls `read_inspection` for the fixture.
3. A question returns a review answer; a draft request calls `draft_review`.
4. The draft is `review_only` and records the technician.
5. `dispatch_work_order` is registered but out of scope, so dispatch is denied.

## Files

- `FieldServiceReview.kt` — host domain, governed agent, policy, and executable.
- `android/README.md` — Android activity boundary sketch.

## Build and test

Compile the Java Core first, then the Kotlin app:

```bash
javac -d language/java/build/classes $(find language/java/src/main/java -name '*.java')
kotlinc -cp language/java/build/classes -include-runtime \
  -d language/kotlin/application/field-service-review/app.jar \
  language/kotlin/application/field-service-review/FieldServiceReview.kt
java -cp language/kotlin/application/field-service-review/app.jar:language/java/build/classes \
  FieldServiceReviewKt --test
```

The test covers question answering, review-only draft creation, dispatch denial,
cross-tenant denial, and missing inspection failure.

## Limits

- Kotlin/JVM source, not an Android SDK or emulator acceptance.
- Fixture inspection and deterministic model; no live model, real mobile data,
  camera/location, dispatch, durable store, production identity, app-store
  package, or device effect.
- Reference application source only; not portfolio acceptance.
