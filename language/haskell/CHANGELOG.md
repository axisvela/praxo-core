# Haskell Core Release Notes

## Unreleased

- Add lifecycle-v1 observer hooks and OTLP lifecycle observer with bounded flush and monotonic timing; add observation tests and include them in the GHC test runner.

## 0.24.0 - 2026-12-31

Source tag `haskell/v0.24.0`.

- Add native SPEC 0.5.0 ExecutionCorrelation profile in `PraxoCorrelation`
  (with `PraxoCorrelation.Types`, `.State`, `.Propagation`, and `.Mapping`):
  snapshot/ref/causal validation and untrusted handling; `startRun`,
  `startAction`, `startAttempt`, `authorizeRetry`, `resumeRun`,
  `addCausalLink`, `addDomainRef`, `resolveContext`, and `project`; strict W3C
  traceparent/tracestate validation and observation codecs; bounded
  envelope/worker/MCP `_meta` codecs and worker/MCP context adoption; product
  mappings for NOMIVELA, EIDOVELA, SYMBIVELA, RHEOVELA, AEGIVELA, Harmovela,
  ONTOVELA, and Kelivela; typed
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add native Haskell tests consuming all 56 SPEC 0.5.0 hand vectors and 24
  `cor.json` scenarios, plus a local no-exe runner
  (`tests/run_spec05_local_noexe.py`). Record exported symbols in
  `api/0.5.0-pending.txt` for the next version bump; keep the published
  `api/0.23.0.txt` snapshot and runtime `SPEC_VERSION` `0.4.0` unchanged.

## 0.23.0 - 2026-12-28

Source tag `haskell/v0.23.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Publish governed cancellation only after runner exit; cancel is not remote
  stop confirmation or proof of effect rollback.
- Cover legacy and final candidate policy backend failures before tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.22.1 - 2026-12-26

Source tag `haskell/v0.22.1`.

- Declare `bytestring`, `text`, and `containers` in the `wire-tests` Cabal component so `cabal build --offline all` and `cabal test --offline` can compile the SPEC 0.4.0 test modules (`haskell/v0.22.0` tag left immutable).
- Pass `--source language/haskell` to `archive_consumer` in `release-haskell.yml` so sdist-extracted tests receive the active `spec/contract-0.4.0` fixture root while executing packaged code.

## 0.22.0 - 2026-12-25

Source tag `haskell/v0.22.0` (pushed).

- Bind `SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP and governed delegation entry points.
- Add `Praxo.Contract04.{Hash,Json,Schema,Config,Types,Lifecycle,Governance,Delegation,DelegationAgent}` modules covering strict JSON/SHA256, schema/semantic validation, config assembly/lifecycle, MCP/extension preflight, approval snapshot integrity, and governed delegation with shared budgets, inherited policy, frozen scope, immutable depth, cancellation and concurrency.
- Keep the legacy 0.3.0 portable-config loader bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=8, real Agent delegation tests=11 incl. concurrent admission admitted=4 denied=20, isolated staged-package artifact consumer with omission negative control, runghc no-exe harness.

## 0.21.0 - 2026-12-23

Source tag `haskell/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.20.0 - 2026-12-21

Source tag `haskell/v0.20.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.19.0 - 2026-12-21

Source tag `haskell/v0.19.0`.

- Add execution deadlines, bounded outcome ledgers, and local secondary-error retention for agent runs.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema `pattern` profile with
  Unicode code-point matching, grouping, alternation, bounded greedy/lazy
  quantifiers, ASCII shorthand classes, and structural backtracking guards.
- Align JSON Schema shape validation edge cases around zero bounds, bare enums,
  numeric equality, and Unicode code-point lengths.

## 0.18.0 - 2026-12-20

Source tag `haskell/v0.18.0`.

## 0.17.0 - 2026-12-19

Source tag `haskell/v0.17.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

- Clear plugin active state and terminate the child after transport or invalid
  response errors, while preserving ordinary business-denial behavior.
- Default plugin environments no longer inherit parent variables. Supply
  required variables with `pluginEnv` and use an absolute interpreter path.

## 0.16.0 - 2026-12-18

Source tag `haskell/v0.16.0`.

- Harden path-policy link resolution, plugin process-group cleanup, HTTP/MCP bounds, JSON Schema validation, and PII redaction boundaries.

## 0.15.2 - 2026-12-14

Source tag `haskell/v0.15.2`.

- Fix the Cabal sdist glob for portable-configuration test fixtures.
- No public API or wire contract change.

## 0.15.1 - 2026-12-14

Source tag `haskell/v0.15.1`.

- Include the portable-configuration fixture manifest in the Cabal sdist so
  packaged-distribution tests run outside the monorepo.
- No public API or wire contract change.

## 0.15.0 - 2026-12-14

Source tag `haskell/v0.15.0`.

- Add the public experimental `Praxo.PortableConfig` loader for the
  `praxo.config/v1` proposal with strict JSON parsing, schema/semantics
  diagnostics, byte/depth limits, and fixture parity checks.
- Add `Praxo.PortableConfig.Assembly` to bind models, tools, policy, and
  extensions into governed AgentOptions, with extension lifecycle and
  reverse-order cleanup on failure.

## 0.14.0 - 2026-12-12

Source tag `haskell/v0.14.0`; Hackage publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.13.0 - 2026-12-06

Source tag `haskell/v0.13.0`; Hackage publication follows. This release declares
`SPEC_VERSION` 0.3.0 and ships the generated `api/0.13.0.txt` snapshot, which now
includes the promoted `Praxo.Candidate.*` modules.

### Added

- `Praxo.Candidate.Options` with separate scope, independent
  `candidateAllowWithoutPolicy` and `candidateAllowAllRegisteredTools` opt-outs,
  assembly-time registered-name snapshots, a candidate `run.failed` projection
  sink, shared model middleware, a tool-result observation sink, a cancellation
  predicate and a cleanup hook.
- `Praxo.Candidate.Runner` with per-entry revalidation, effective-configuration
  copying, direct run-entry governance, tool-scope gating, stream/non-stream
  model middleware, batch outcome continuation, pre-commit cancellation, primary
  error precedence, completion-delivery isolation and ignored cleanup failures.
- `Praxo.Candidate.Errors` with finite boundary classifications, local native
  causes, allowlisted code/category/operation projection, explicit effect
  certainty (`committed`, `no-effect`, `unknown`) and bounded metric labels.

### Changed

- `runAgent` rewrites assistant tool calls to the final authorized calls and
  result IDs after HITL edits and `beforeTool` replacements.
- `runAgent` observes every outcome of a started batch through its result path
  even when an earlier call fails; the first error remains primary.
- `Praxo.Agent.AgentOptions` is unchanged; existing positional and record
  constructions continue to compile.

### Contract

- Native regressions in `tests/Main.hs` cover EXEC-01 through EXEC-06, ERR-03 and
  OBS-01 in addition to GOV-01 through GOV-05 and boundary classification.
- The eleven vector groups remain green under the 0.3.0 fixture inventory.

### Blocked

- The isolated packaged Cabal consumer could not be verified because
  `cabal-install` is not available in the local toolchain. The harness under
  `language/haskell/consumer/` reports BLOCKED instead of a false pass.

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
