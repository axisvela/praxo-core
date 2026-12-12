# Portable Configuration Transcript Comparison

**Status: proposal-stage, on-demand harness; not wired into default CI.**

This directory compares the proposed portable configuration behavior across two
native implementations: the Go internal prototype (`internal/portableconfig`) and
the Python SDK. It reads the same proposal configs and emits a normalized
transcript per scenario.

It is not an active contract, conformance suite, product integration, or
production-readiness claim. It adds no public API. See
[the design](../../docs/reference/portable-configuration.md) and
[the proposal schema](../spec/proposals/portable-config/README.md).

## Scenarios

| Scenario | Config | Expected normalization |
| --- | --- | --- |
| `named-allow` | `example.catalog-read.json` | `outcome=ok`, output `done`, one declared tool invocation |
| `policy-deny` | `example.catalog-read.json` | `outcome=error`, zero tool invocations |
| `late-registration` | `valid/all-registered.json` | `outcome=error`, zero invocations (late tool excluded) |

## Transcript

Both programs print one JSON object with stable fields:

```json
{"scenario":"named-allow","outcome":"ok","output":"done","invocations":["catalog.lookup"]}
```

Only `outcome`, `output`, and sorted `invocations` are compared. Errors are
normalized to `outcome=error` with empty output, so the comparison does not
depend on native exception classes or message text.

## Run

Requires a Go toolchain and Python with this repository's Python SDK source.
From the repository root:

```text
go run ./tests/portable-config/go-transcript -scenario named-allow
python tests/portable-config/python-transcript.py named-allow
python tests/portable-config/compare.py
```

`compare.py` runs both implementations for every scenario and exits non-zero on
a mismatch.

## CI

`comparison_test.go` (`TestTranscriptsMatchPython`) runs the same scenarios and
invokes the Python transcript when a `python3` or `python` interpreter is
available, skipping otherwise. This runs inside the Go core test job
(`go test ./...`) without adding or regenerating a workflow.

`spec/proposals/**` remains documentation-only in CI routing, so editing only
proposal fixtures does not trigger the core Go job. The docs job still runs the
Python static validator. Cross-language runtime comparison is therefore CI-gated
for core changes, not for proposal-only changes. The separate `compare.py` entry
below remains available for on-demand runs.
