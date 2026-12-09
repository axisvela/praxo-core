# Octave Signal Trends Review

A GNU Octave reference application that runs the shared MATLAB/Octave signal review fixture and returns metrics with no mutating actions. It does not establish native MATLAB behavior or device integration.

## Workflow

1. Run the shared signal review on the fixed fixture.
2. Report metrics with an empty `mutating_actions` list.
3. Deny out-of-scope datasets and report a source failure after one read.

## Run

```bash
octave --no-gui --quiet language/octave/application/signal-trends-review/run.m
```

## Limits

Fixed fixture and deterministic model. No live provider, production data, durable store, real device/actuator effect, independent consumer, or portfolio acceptance.
