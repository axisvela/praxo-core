# Workspace Session Contract (Evaluation)

This module is an evaluation spike for a provider-neutral workspace/session
contract. It is not part of `pkg/...` and must not be promoted until at least
two provider adapters fit without provider-specific fields.

## Packages

- `contract`: candidate `Provider`, `Session`, optional `Pauser` and
  `Snapshotter` interfaces.
- `profile`: evaluation-only runtime profiles for state, local, and sandbox
  composition. Tools are selected from explicit capabilities, not from backend
  type assertions. `Tools` validates the profile and returns an error instead of
  producing a partial or executable tool set for invalid configuration.
- `fake`: in-memory provider and session for offline tests. It does not execute
  host commands and is not an isolation boundary.
- `conformance`: reusable checks for adapters and fakes.
- `remote/cmd/workspace-fake`: runnable in-memory reference service for client
  conformance. It is not a production service and does not prove isolation.
- `remote`: candidate HTTP/JSON remote workspace protocol with a deterministic
  in-memory service, a Go client, session-scoped file read/write/list/delete
  with POSIX relative path containment, expected-version conditional writes,
  a config-driven create/attach entrypoint, capability-filtered tool assembly
  with run cleanup, and a `vfs.Backend`, `vfs.Executor`, and `sandbox.Sandbox`
  adapter over a bound session, optional file-backed idempotency and operation
  stores, plus a language-neutral candidate fixture in
  `remote/testdata/protocol.json` and shared client scenarios in
  `remote/testdata/client-scenarios.json`. `NewServiceWithProvider` bridges an
  existing `contract.Provider` for session create/close, file operations, and
  commands; it is fake-tested, per-command stop is unsupported, attach remains
  local-only, and live providers are not verified. Terminal operation results survive restart;
  interrupted running operations become `outcome_unknown` and queued operations
  become `canceled`. Closing refuses while an operation is non-terminal.
  Sessions and files are not restored. Includes
  regression tests for idempotency, ownership isolation, cancellation, unknown
  outcomes, and `vfstools` integration. It is not a core API, has no live
  provider binding, and does not replace provider isolation checks.

## Test

```bash
cd adapters/workspace
GOWORK=off go test ./...
GOWORK=off go vet ./...
GOWORK=off go build ./...
```

## Adapters

- `e2b`: E2B platform REST and envd adapter, with an in-process fake server test.
- `daytona`: Daytona Go SDK adapter, with an in-process fake client test.
- `opensandbox`: OpenSandbox Go SDK adapter, with an in-process fake client test.
- `cubesandbox`: CubeSandbox Go SDK adapter, with an in-process fake client test.

## Status

The shared contract, fake, conformance checks, and offline E2B, Daytona,
OpenSandbox, and CubeSandbox adapters exist. None has been run against a live
provider in this environment. CubeSandbox is E2B-compatible, so the E2B adapter
may still be evaluated as a compatibility profile before keeping a separate
implementation. Provider SDKs stay in their own adapter modules, and live tests
must be opt-in.
