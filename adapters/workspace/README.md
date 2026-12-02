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

## Test

```bash
cd adapters/workspace
GOWORK=off go test ./...
GOWORK=off go vet ./...
GOWORK=off go build ./...
```

## Adapters

Provider adapters have moved to the KELIVELA service. This module retains the
shared contract, fake, conformance checks, profile composition, and Agent
integration tests. No live provider has been verified in this environment.
