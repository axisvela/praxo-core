# Zig Gateway Health Review

A native Zig reference application that reads one fixed gateway health snapshot through an application-owned adapter and drafts a review-only operator action. It does not implement MQTT, OPC UA, sockets, or a device write.

## Workflow

1. Read the fixed `gateway-100` health fixture.
2. Draft a `draft_only` restart request with `device_writes=0`.
3. Deny `gateway-200` before the adapter runs.
4. Fail after one read on a gateway error or a tight scratch budget.

## Compile Check

```bash
zig build-obj --dep praxo -Mroot=language/zig/application/gateway-health-review/main.zig -Mpraxo=language/zig/src/praxo.zig -femit-bin=build/gateway-health-review.o
```

This repository does not generate an executable. Build and run the host-owned
binary outside the repository when needed.

## Limits

Source/object compile only; the workflow is not executed in this repository.
Fixed fixture and deterministic model. No live provider, production data, durable
store, real device/actuator effect, independent consumer, or portfolio acceptance.
