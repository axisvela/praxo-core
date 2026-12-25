# Framework Audit 2026-12

Point-in-time engineering audit of the Go reference implementation and the
cross-language contract surface. This page records observed behavior and a
prioritized remediation plan. It is not a production-readiness certification, a
security guarantee, or a replacement for the normative contract in `spec/`.

- Audit date: 2026-12-10
- Source baseline: `VERSION` `2.15.0`, `SPEC_VERSION` `0.3.0`
- Scope: `pkg/`, `adapters/`, `cmd/praxo-bridge`, `pkg/plugin`, `internal/spec`,
  and the CI/release/documentation metadata
- Method: source review plus local verification (`go build`, `go vet`, and
  `go test ./pkg/... ./internal/...` all pass), plus comparison against
  `spec/` and `spec/parity/`

Per-language deep dives are recorded separately in
[SDK Deep Dive 2026-12](sdk-deep-dive-2026-12.md).

## Review Corrections

Use the [Governance API guide](../../guides/governance-api.md) for current source
forms and migration boundaries. `New`/`NewGoverned` already guard missing policy;
`AllowNoPolicy` and `NewLegacy` deliberately permit its absence. The lower-level
nil-policy branch is not a blanket vulnerability in governed construction.
Review reachability and deliberate opt-outs rather than treating every nil as a
missing guard. Historical parity `planned` rows do not prove implementation
absence; preserve the inventory while checking actual source capabilities.

The verification table below records the audit baseline. `internal/spec` counts
can include cached results, not a fresh guarantee for subsequent working-tree
edits. Final Java governance tests, including response-schema isolation,
conformance/parity and API checks passed using the existing launcher workaround
after initial timeouts. Swift follow-up
evidence is module compilation only, not XCTest execution or runtime conformance.
The [SDK review corrections](sdk-deep-dive-2026-12.md#review-corrections) also fix
offload coverage, distinguish Julia's correct authoritative binding from stale
prose, and record the already-corrected Java MCP documentation.

## Summary

The framework's strongest asset is its **contract discipline**: a normative
`spec/`, a reproducible Go reference runner, frozen wire names, per-release
contract bindings, and machine-checked parity. Governance defaults are
deliberately safety-first, and tool-argument tampering is defended against at
multiple points.

The main risks are not architectural. They cluster in three places:

1. **Safety defaults of optional components** — nil `Policy` on deliberate
   opt-out/legacy paths skips policy checks; the baseline local filesystem backend is unbounded by default, the process
   plugin host does not enforce manifest permissions or isolate the environment,
   and the manifest signature is presence-only.
2. **Publish-versus-source drift** — most SDK registries lag their source tags,
   and several documentation pages still name older versions.
3. **Contract-vs-capability confusion** — all major SDKs are "complete" for their
   *declared* scope, but many Go features (plugin hosts, VFS, scheduler, flow,
   retriever) remain `planned` in the original SDK parity inventories.

## What this audit verified

| Check | Result |
| --- | --- |
| `go build ./pkg/... ./cmd/...` | pass |
| `go vet ./pkg/... ./cmd/...` | pass |
| `go test ./pkg/... ./internal/...` | pass, including the 11-group vector suite |
| Vector groups in `spec/vectors` | 11 groups, 63 vectors, all executed by `internal/spec` |
| Wire/parity/privacy linters | present and wired into CI |

Note: a bare `go build ./...` from the repository root can fail if a local,
git-ignored `build/` directory contains Objective-C probe files, because the Go
tool treats that directory as a package. Use the package-scoped build above.

## Area 1: Agent runtime (`pkg/agent`)

Strengths:

- Tool authorization and approval take argument snapshots before and after
  middleware/approval and reject in-place mutation (`pkg/agent/agent.go:392`).
  This is a deliberate TOCTOU defense with dedicated tests.
- Terminal run events are exactly one of `run.completed` or `run.failed`, even
  under cancellation.
- `New` delegates to `NewGoverned`, requiring a `Policy` and an explicit tool
  scope unless explicitly opted out (`pkg/agent/governance.go:44`).

Findings:

| Severity | Finding | Reference |
| --- | --- | --- |
| Medium | Auxiliary model calls (summarizer, tool selector, fallback, structured repair) bypass `Policy`, `Retry`, `ModelMiddleware`, and streaming | `context/compactor.go:92`, `middleware/toolselect_model.go:45`, `middleware/fallback.go:24` |
| Medium | Structured-output tool strategy is accepted before `toolAllowed`/policy and can be used even when its spec was filtered by the governed scope | `agent.go:289-304`, `execution.go:222-243` |
| Medium | `afterRun` propagates one middleware's error into later callbacks, so an earlier `AfterRun` failure can suppress a later rubric | `middleware.go:107-114`, `evaluation/rubric.go:49` |
| Medium | PII redaction converts `json.RawMessage`/`[]byte` to `string`, causing double-encoded tool results | `middleware/pii.go:112-115`, `agent.go:473` |
| Medium | A single tool error aborts the step and discards successful sibling results | `agent.go:464-503` |
| Medium | No per-step cap on tool calls, so a model can spawn unbounded parallel tool work | `agent.go:305`, `execution.go:50-68` |
| Medium | Context compaction can drop messages with no omission marker, fail with `ErrContextBudget` on one large tool result, or drop non-first system messages | `context/compact.go:50-85` |
| Low | `RunID` derived from `time.Now().UnixNano()` can collide | `agent.go:111` |
| Low | `NewLegacy` ignores `Options.Scope`; legacy `AllowedTools` aliases the caller slice | `options.go:142-215` |

## Area 2: Supporting packages

| Severity | Finding | Reference |
| --- | --- | --- |
| Review boundary | A nil `Policy` skips policy checks on explicit opt-out/legacy paths; `NewGoverned` already rejects unintended omission. This is not a blanket governed-constructor vulnerability | `governance.go`, `execution.go`, `policy/path.go` |
| High | `vfs/localfs` defaults to unbounded reads/grep/list; `Read` does not reject non-regular files unless a limit is set | `vfs/localfs/localfs.go:30-32`, `limits.go:24-49` |
| Medium | `tool.Retry` retries every error when `ShouldRetry` is nil, risking duplicate non-idempotent effects | `tool/retry.go:62` |
| Medium | Tool-call parser recovers only one call and discards provider call IDs | `toolcall/toolcall.go:29-64` |
| Medium | `event.MultiSink` short-circuits on the first error, starving later sinks | `event/sinks.go:14-16` |
| Medium | In-memory `MemoryStore` grows without bound and shares the `Metadata` map | `memory/store.go:43-66` |
| Medium | Scheduler does not recover dispatch panics; synchronous self-disable deadlocks | `scheduler/scheduler.go:119-130`, `:176-190` |
| Medium | Checkpoint contract has no concrete store, recovery, durability, or exactly-once; empty tenant applies no filter | `checkpoint/checkpoint.go:69-86` |
| Medium | HTTP client's `RequestHeaders` can disagree with sent headers; no 429/`Retry-After` handling | `httpclient/client.go:85-95`, `:147-155` |
| Low | JSON Schema subset rejects native integers, cannot express `minimum: 0`, and reflects shallow, lossy schemas | `tool/jsonschema/jsonschema.go:9`, `:126-161`, `:192-230` |
| Low | Formatter "watch" does not watch; external commands have no timeout | `formatter/formatter.go:119-153` |

Positive: `vfs/localfs` combines real-path/symlink resolution with `os.Root`
syscall-level confinement and Windows device/ADS checks; remaining weakness is
resource bounding, not escape.

## Area 3: Plugin runtime plane

`pkg/plugin/PROVENANCE.md` states that materialization, signatures, trust
stores, and binding remain in PRAXOVELA (the consuming product). The findings
below are therefore either in-repo gaps that an embedding product must compensate
for, or assembly responsibilities that should be documented explicitly.

| Severity | Finding | Reference |
| --- | --- | --- |
| High | Manifest `Permissions` are validated but not enforced by any in-repo host | `plugin/manifest.go:45-63` |
| High | A nil `Config.Env` makes the child inherit the full host environment | `plugin/host/process/host.go:305-312` |
| High | Manifest `Signature` is presence-only; there is no cryptographic check or entrypoint digest pin | `plugin/manifest.go:170-186` |
| High | Entrypoint `Command/Module/Image/Dir/Args` are not path-validated | `plugin/manifest.go:197-215` |
| Medium | Declared `TimeoutMs`/`MaxInflight` are dropped; the process host has no max-inflight bound | `plugin/manifest.go:188-195` |
| Medium | Linux process-group containment is advisory; non-required Windows limits are assigned after spawn | `plugin/host/process/limits_linux.go` |
| Medium | Default process `InvokeTimeout` (30s) is shorter than the model contract (2m) and a timeout kills the whole plugin | `host/process/host.go:72`, `plugin/contracts.go:63` |
| Medium | WASM host has no CPU fuel metering or module-size cap; default memory-limit traps are misclassified | `host/wasm/host.go:203`, `:541-549` |
| Medium | Terminal telemetry uses `context.Background()`, so a blocking sink stalls reaping/`Stop` | `host/process/host.go:1012` |

No command-injection path was found in the launchers (argv execution, validated
integers, `"$@"` forwarding). The bridge CLI is a local process, not a network
service.

Bridge conformance drift:

- The binary reports `specVersion "0.2.0"` while the repository `SPEC_VERSION`
  is `0.3.0` (`cmd/praxo-bridge/internal/bridge/bridge.go:21`).
- `BRIDGE_CONFIG` and `BRIDGE_RUN` are not documented in `spec/bridge.md`.
- A mid-stream error emits an error envelope after event lines without the
  final result line.
- `run`/`event` use `context.Background()` with no deadline.

## Area 4: Spec and conformance (strongest layer)

- One normative source; frozen wire casing; errors compared by code.
- `contract-versions.json` plus `implementation-bindings.json` pin every released
  tag to an exact `SPEC_VERSION`, fail-closed, with no global fallback.
- `internal/spec` executes all vectors against real Go packages and validates
  wire references, casing, parity symbol existence, and privacy.

Gaps are in metadata/coverage, not in the mechanism:

- Prose "source tag" notes and the CI Coverage table in `spec/languages.md` are
  not validated and are stale for several languages.
- Only pilot rows in `docs/languages/registry-pages.md` are checked.
- `docs/index.md` still names an older current release.
- The bridge `specVersion` is not validated against `SPEC_VERSION`.

## Area 5: CI, release, and documentation

- CI is split by responsibility with per-language path filters; unrelated
  language matrices are correctly skipped for a single-language change.
- Risk: any `spec/**` or unlisted `scripts/**` change sets `full=true` and fans
  out the whole portfolio.
- `portfolio.yml` is a large hand-maintained nightly matrix outside the routing
  regenerator, so it can drift.
- The release gate requires only `ci/changes` and `docs/build`; per-language
  conformance is not a universal release requirement.
- Workflow names `ci-optional.yml`, `ci-optional2.yml`, and `ci-native.yml` do
  not follow the `<layer>-<subject>` convention.

## Area 6: Publish-versus-source drift

Representative drift (see the registry status page for the full list):

| Language | Source | Published |
| --- | --- | --- |
| Go | 2.15.0 | 2.14.0 |
| Python | 0.16.0 | 0.14.0 |
| Java | 0.16.1 | 0.16.0 |
| C# | 0.15.1 | 0.14.0 |
| Ruby | 0.15.0 | 0.14.0 |
| PHP | 0.16.0 | 0.15.0 |
| C | 0.18.0 | 0.16.0 |
| C++ | 0.14.0 | 0.12.0 |
| Swift | 0.13.0 | 0.11.0 |

TypeScript, Rust, Lua, Dart, PowerShell, Haskell, and Delphi currently match.
Several languages (Julia, Nim, OCaml, Fortran, COBOL, Zig, Objective-C) are not
published to a registry.

## Prioritized remediation plan

### P0 — safety and correctness

1. Preserve the existing missing-policy guard in `NewGoverned` and document
   explicit `AllowNoPolicy` and legacy exceptions; test their reachability rather
   than reporting a blanket missing constructor guard.
2. Bound `vfs/localfs` defaults and reject non-regular files on `Read` in all
   modes.
3. In the process plugin host, stop inheriting the host environment by default
   and enforce (or explicitly document as unenforced) manifest permissions.
4. Add cryptographic signature verification and entrypoint digest pinning before
   launch, or make the trust boundary explicit at every call site.

### P1 — robustness and contract

5. Route auxiliary model calls through policy, retry, model middleware, and
   streaming.
6. Make tool retry opt-in for non-idempotent tools; add idempotency keys.
7. Parse all tool calls and preserve provider call IDs.
8. Make `MultiSink` best-effort with aggregated errors, or document strict
   ordering and failure semantics.
9. Bound `MemoryStore`, deep-copy `Metadata`, and define `limit <= 0`.
10. Recover scheduler panics; detect self-deadlock; make `Stop` cancellable.
11. Fix PII type-preserving redaction and context-compaction edge cases.
12. Reconcile process `InvokeTimeout` with contract timeouts and isolate per-call
    failures from the whole plugin.
13. Align bridge `specVersion`, error codes, and streaming error framing with
    `spec/bridge.md`.

### P2 — release and documentation consistency

14. Close registry version lag and add per-language conformance to the release
    gate.
15. Validate `docs/index.md`, `spec/languages.md` prose, all `registry-pages.md`
    rows, zh-CN mirrors, and README install pins in CI.
16. Rename vague CI workflows and align job naming with the repository
    convention.
17. Bring `portfolio.yml` under a generator or document it as intentionally
    hand-maintained.

## Remediation status

Landed in the Go reference with regression tests (no wire or contract change):

- Scheduler recovers a panicking dispatch callback instead of crashing the
  process, while still releasing the in-flight record.
- The in-memory memory store copies `Metadata` on `Put` and `Search` so callers
  cannot mutate stored records.
- `httpclient.RequestHeaders` now matches the headers actually sent (configured
  headers override the API key, as in `Do`).
- `vfs/localfs` rejects non-regular files on `Read` in all modes, not only when a
  limit is configured, avoiding FIFO/device blocking.
- PII redaction preserves `[]byte` and `json.RawMessage` instead of converting
  them to `string`, avoiding double-encoded tool results.
- `event.MultiSink` delivers best-effort to every sink and returns joined errors
  instead of stopping at the first failure.
- `vfs/localfs.New` applies conservative read, grep, and result defaults;
  unbounded access now requires `NewWithOptions` with zero limits.
- Plugin process hosts isolate the default inherited environment and apply the
  declared permission boundary; process plugin tests cover the default-env and
  permission paths.

Still open from the plan above:

- **Auxiliary-call governance (Proposed, compatibility review required):**
  `pkg/agent/context.ModelSummarizer`, `pkg/agent/middleware.ModelToolSelector`
  and `pkg/agent/middleware.FallbackModel` call the caller-supplied
  `model.Model.Generate` directly, outside `Policy`, `Retry`, `ModelMiddleware`
  and streaming seams (`context/compactor.go:92`,
  `middleware/toolselect_model.go:45`, `middleware/fallback.go:24`). Wrapping
  these fields automatically during assembly would change the default behavior
  of existing Go v2 consumers, so this audit does not silently land that
  change. A future additive option or explicit wrapper API should let hosts
  route auxiliary calls through policy/middleware with deny-zero-request tests;
  until then, treat these auxiliary fields as caller-governed model calls.
- Manifest signature verification remains a product/host responsibility.
- Retry idempotency has no Core effect ledger; `tool.Retry` remains a
  documented application boundary.
- Tool-call parser completeness and the remaining release/documentation drift
  items remain tracked follow-ups; the 2026-12-25 status reconciliation addressed
  the registry-version, roadmap, contract-status and package-map drift recorded
  separately.

Behavior-changing and contract-affecting fixes require compatibility review per
the compatibility policy.

## Non-goals

This audit does not certify production security, does not evaluate live
providers or hosted registries, and does not change the normative contract.
Any behavioral change follows the compatibility policy in
[Compatibility Policy](../status/compatibility-policy.md).
