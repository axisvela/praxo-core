# Haskell Core Release Notes

## Unreleased Candidate - execution contract 0.3.0 target

Opt-in, unreleased integration toward `SPEC_VERSION` 0.3.0. The package version
remains 0.12.1, the released `api/0.12.1.txt` snapshot is untouched, and the
shipped conformance binding remains 0.2.0. This is not Haskell acceptance of
0.3.0 and must not be published as the existing release.

### Added

- `Praxo.Candidate.Options` with separate scope, independent
  `candidateAllowWithoutPolicy` and `candidateAllowAllRegisteredTools` opt-outs,
  assembly-time registered-name snapshots, and a candidate `run.failed`
  projection sink.
- `Praxo.Candidate.Runner` with per-entry revalidation, effective-configuration
  copying, direct run-entry governance, tool-scope gating, and wrapped
  model/tool/middleware/hook/sink/stream boundaries.
- `Praxo.Candidate.Errors` with finite boundary classifications, trusted
  identity preservation, local native causes, and allowlisted
  code/category/operation projection.
- Candidate regressions in `tests/Main.hs`, run by `run-tests.py`, covering
  GOV-01/02/03/04/05 and boundary error classification.

### Compatibility

- No change to `A.runAgent`, `A.AgentOptions`, the eleven 0.2.0 vector groups,
  the released API snapshot, or `SPEC_VERSION`. The candidate path is explicit;
  legacy permissive defaults remain.

## 0.12.1 - 2026-12-04

Source tag `haskell/v0.12.1`; Hackage publication follows.

- Include the plugin-process fixture in the Cabal source distribution so the
  packaged test suite runs outside the checkout. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-12-04

Source tag `haskell/v0.12.0`; Hackage publication follows.

- Include the KELIVELA sandbox adapter in the Cabal source distribution. No
  shared wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.11.0 - 2026-11-30

Source tag `haskell/v0.11.0`; Hackage publication pending.

- Use an OS CSPRNG for plugin tokens and bound plugin process reads.

## 0.10.0 - 2026-11-29

Source tag `haskell/v0.10.0`; Hackage publishes `0.10.0`. The shared wire
contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Resolve links component-by-component and reject empty roots or exhausted
  resolution budgets.

- Resolve policy roots and targets through `canonicalizePath` so symlinks cannot
  escape an allowed root.

### Breaking

- `pathChecker`, `pathCheck`, and `pathAllowed` now run in `IO` because
  filesystem resolution can fail. This is a pre-1.0 minor release change; call
  sites must bind `pathChecker` and `pathCheck` inside `IO`, then handle their
  `Either` results; bind `pathAllowed` to obtain its `Bool`. Do not wrap the old
  pure calls in `pure`, since filesystem resolution must actually execute.
- Restore the published pure signatures in `api/0.9.0.txt`; the effectful
  signatures are recorded separately in `api/0.10.0.txt`.

## 0.9.0 - 2026-11-26

Source tag `haskell/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `haskell/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.1 - 2026-11-18

Source tag `haskell/v0.7.1`; Hackage publication follows the release workflow.

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.7.0 - 2026-11-15

Source tag `haskell/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.



## 0.6.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.6.0 - 2026-11-15

Source tag `haskell/v0.6.0`.

### Added

- `AgentOptions.requirePolicy` rejects `runAgent` when no policy hook is
  configured.
- `AgentOptions.requireToolScope` rejects `runAgent` when `allowedTools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.5.0 - 2026-11-13

Source tag `haskell/v0.5.0`; Hackage publishes `praxo-core==0.5.0` from that tag.

### Added

- OpenTelemetry transport-seam sink with caller-supplied delivery.
- Retriever seam with `Document`, `Retriever`, and synchronous delegation helpers.

### Changed

- Kept all eleven shared vector groups, native regression tests, and source
  API/parity checks green for the release.
