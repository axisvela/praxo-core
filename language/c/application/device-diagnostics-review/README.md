# C Device Diagnostics Review

A native C reference application that reads one fixed device snapshot through an application-owned function-pointer adapter and drafts a review-only operator action. It computes degraded health and disk pressure, keeps device writes at zero, and denies out-of-scope devices and direct writes.

## Workflow

1. Read the fixed `device-100` snapshot through `read_device`.
2. Draft a `draft_only` operator notification with `device_writes=0`.
3. Deny `device-200` before the adapter runs.
4. Return `DEVICE_READ_FAILED` after one read when the adapter fails.

## Compile Check

```bash
cc -std=c11 -I language/c/include -c language/c/application/device-diagnostics-review/main.c -o build/c-device-review.o
```

This repository does not generate an executable. Build and run the host-owned
binary outside the repository when needed.

## Limits

Source/object compile only; the workflow is not executed in this repository.
Fixed fixture and deterministic model. No live provider, production data, durable
store, real device/actuator effect, independent consumer, or portfolio acceptance.
