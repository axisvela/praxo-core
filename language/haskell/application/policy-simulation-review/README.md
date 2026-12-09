# Haskell Policy Simulation Review

A native Haskell reference application that summarizes a fixed synthetic population and drafts a review-only policy sensitivity report. It does not run a calibrated model, predict policy outcomes, or claim population scale.

## Workflow

1. Read the fixed `scenario-100` population fixture.
2. Draft a `draft_only` sensitivity report with three runs.
3. Deny `scenario-200` before the population tool runs.
4. Return `POPULATION_INDEX_UNAVAILABLE` after one read when the fixture fails.

## Run

```bash
runghc -ilanguage/haskell/src language/haskell/application/policy-simulation-review/app.hs --test
```

## Limits

Fixed fixture and deterministic model. No live provider, production data, durable store, real device/actuator effect, independent consumer, or portfolio acceptance.
