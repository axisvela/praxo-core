# MATLAB Signal Trends Review

A native MATLAB/Octave reference application that computes fixed signal metrics and returns a structured review report with no mutating actions. GNU Octave is the local runtime; native MATLAB verification is not claimed.

## Workflow

1. Review the fixed ten-sample signal fixture.
2. Report mean, peak-to-peak, RMS, anomaly count, and first anomaly.
3. Deny another dataset before the tool runs.
4. Return `TOOL_ERROR` after one read when the signal source fails.

## Run

```bash
octave --no-gui --quiet language/matlab/application/signal-trends-review/run.m
```

## Limits

Fixed fixture and deterministic model. No live provider, production data, durable store, real device/actuator effect, independent consumer, or portfolio acceptance.
