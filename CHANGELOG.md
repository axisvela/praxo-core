# Changelog

## Unreleased

- Activate `SPEC_VERSION` `0.5.0` with `spec/contract-0.5.0/` as the active execution-correlation component profile; freeze `0.4.0` vectors, wire, execution and component fixtures as supported snapshots and keep `0.3.0`/`0.2.0` supported. Bind Go reference source `go/v2.27.0` and the 29 non-Go active Core implementations to `0.5.0` on pushed 0.5.0 source tags; COBOL remains bound to supported `0.4.0`.
- Add the Go reference `lifecycle-v1` OpenTelemetry lifecycle observer with real run/policy/model/tool/attempt spans, W3C propagation, span links, bounded outcomes and lifecycle metrics, plus Go COR-01..24 mapping/concurrency harness coverage and local loopback OTLP payload validation.
- Extend local product-mapper gap fixtures and O5 timeline/analytics projection validation for EIDOVELA contexts, AEGIVELA evaluations/trace naming, SYMBIVELA source-aware approvals, RHEOVELA work-item/lease boundaries, Harmovela envelope delivery semantics, Kelivela stop evidence/outcome certainty and ONTOVELA wire aliases without weakening the frozen 0.5.0 vector contract.
- Remove legacy ungoverned named `SubagentManager` public symbols from Python, TypeScript, Java, Rust, C#, PowerShell, PHP, Swift, D, Dart, Delphi, Elixir, Ruby, and V, and migrate in-repo callers/tests/examples/docs to versioned `contract04` governed delegation while keeping shared DTO/runner contracts. The remaining 16 Core implementations expose only synchronous helper seams and were audited with no legacy named manager symbols. Publish the next 0.x minor source versions for those 14 implementations (Python/TypeScript/Java `0.29.0`, Rust `0.28.0`, C# `0.26.0`, PowerShell `0.22.0`, PHP `0.28.0`, Swift `0.25.0`, D `0.23.0`, Dart `0.23.0`, Delphi `0.24.0`, Elixir `0.27.0`, Ruby `0.27.0`, V `0.23.0`) with newly generated source snapshots while preserving the published versioned API snapshots unchanged. The 0.5.0 source tags are pushed, with patch tags for C#, Dart, Elixir, Lua, Perl and R.

## [2.27.0] - 2026-12-30

Unpublished candidate: adds public execution correlation profile package and public governed delegation engine; removes legacy ungoverned SubagentManager under the named compatibility exception. Source tag `go/v2.27.0` is pushed to origin with a GitHub Release.

## [2.26.0] - 2026-12-28

Scope: Go reference and independent language source minor release batch (version entry dated 2026-12-28; source tags published 2026-12-30).

This entry covers the Go and per-language source minor batch, advancing Go to
`2.26.0` and Python, TypeScript and Java source to `0.28.0`. Source tag
`go/v2.26.0` and all 31 Core minor source tags were published on 2026-12-30; Go
module `v2.26.0`, PyPI `0.28.0` and npm `0.28.0` are published and passed
downloaded-package consumer checks on 2026-12-30. Java `java/v0.28.0` is a
JAR/GitHub Release build without Maven Central publication. The root common part
remains at `2.24.0` with root tag `v2.24.0`.

- Add read-only native execution correlation, including candidate runner paths,
  without activating the proposed `0.5.0` profile or changing shared wire shapes.
- Fail closed on malformed policy decisions and distinguish authorizer backend
  failures from explicit denial, with zero tool effects on failed authorization.
- Correct governed delegation cancellation, late-result suppression, queue
  capacity release and incomplete close reporting. Legacy manager migration
  requires bounded waits; cancellation is not runner-exit confirmation.
- Export TypeScript `contract04` from the package root and decouple optional
  KELIVELA client loading. Harden Python/TypeScript run and lifecycle isolation.
- Keep the active contract at `0.4.0` and the root common-part version at
  `2.24.0`. Java `0.28.0` is a JAR/Release build only, not a Maven Central release.

## [2.25.0] - 2026-12-27

Source tag `go/v2.25.0`.

- Expose the public `contract04` package for native SPEC `0.4.0`
  configuration/MCP and governed delegation with public-entry and isolated
  source-archive checks. Existing `pkg/...` APIs and published `v2.24.0`
  capabilities remain unchanged; `contract04` claims only its documented scope.
- Update the twelve Bridge/Sample snapshots to `0.4.0` source tags and extended
  bridge `SPEC_VERSION` `0.4.0`; old tags remain immutable historical bindings.

## [2.24.0] - 2026-12-24

Source tag `go/v2.24.0`.

- Activate execution contract `0.4.0` (`SPEC_VERSION` `0.4.0`); retain `0.3.0` as `supported` on frozen `vectors-0.3.0`, `wire-0.3.0` and `execution-0.3.0` directories.
- Activate approval integrity/final reauthorization, portable configuration/MCP and governed delegation for declared scopes with first-party consumer owner `praxo-core`.
- Bind new source release tags (`go/v2.24.0`, `python/v0.26.0`, `typescript/v0.26.0`, `java/v0.26.0`) in a new `0.4.0` group while leaving all prior release groups unchanged.

## [2.23.0] - 2026-12-23

Source tag `go/v2.23.0`.

- Add the governance candidate proposal and shared approval-integrity vectors,
  including deterministic `AGENT_APPROVAL_DENIED` approval failure handling and
  Go `agent.ErrPolicyDenied` classification.
- Add the Go Skill trust boundary (`SkillApproval`, `SkillTrust`, `SkillDigest`)
  so provider Skills remain untrusted user data unless an exact host approval
  matches, with `LegacyPromoteUnapproved` as the migration switch.
- Extend the portable-configuration proposal with optional host-bound MCP server
  declarations and binding resolution, shared fake stdio/HTTP server fixtures,
  and cross-implementation schema/semantics/binding coverage.

## [2.22.0] - 2026-12-21

Source tags `v2.22.0` and `go/v2.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## [2.21.1] - 2026-12-21

Source tags `v2.21.1` and `go/v2.21.1`.

### Fixed

- Create the repository root `dist` directory before generating the SBOM and
  source archive in the root and Go source release workflows.

## [2.21.0] - 2026-12-21

Source tags `v2.21.0` and `go/v2.21.0`.

### Added

- Converged independent implementations on the `praxo-re2-portable-v1` JSON
  Schema pattern profile and schema-shape validation, including structural
  backtracking guards and rejection of unsupported regex syntax.
- Added typed cancellation stream projections across implementations, emitting
  the `cancelled` / `AGENT_CANCELLED` status before `run.failed` and preserving
  cancellation when stream delivery fails.
- Added run-scoped execution deadlines, bounded terminal outcome ledgers, and
  local secondary-error retention while preserving primary results and errors.

### Changed

- Separated release version streams: root `VERSION` and root `vX.Y.Z` tags now
  version the praxo-core common part, Go source releases use `go/vX.Y.Z` in the
  monorepo, and Go module publication keeps unprefixed `vX.Y.Z` tags on
  `axisvela/praxo-core-go`. Added `release-go.yml`, updated root `release.yml`,
  tag validation, release metadata checks, ruleset documentation, and bilingual
  release/versioning guidance. Historical root tags through `v2.20.0` remain
  immutable.
- Aligned Go tests, fixtures, examples, and documentation with the `language/go`
  layout after the `2.20.0` module relocation.

## [2.20.0] - 2026-12-20

Source tag `v2.20.0`.

### Breaking Changes

- The Go reference module moved from the monorepo root to `language/go/`.
  The module path changed from `github.com/axisvela/praxo-core/v2` to
  `github.com/axisvela/praxo-core-go/v2`. Consumers must update `go.mod`,
  Go imports, and adapter imports as described in
  [Go Module Migration](docs/project/release/migration-v2.md#go-module-migration-2026-12-20).
- The Go module is published from the `axisvela/praxo-core-go` repository.
  Existing tags on `github.com/axisvela/praxo-core/v2` remain immutable and
  receive no further releases.

### Changed

- Go source, adapters, bridge commands, tests, API snapshots, benchmark code,
  `VERSION`, and shared contract test fixtures now live under `language/go/`.
  The Go module and every nested Go module use the
  `github.com/axisvela/praxo-core-go` module path prefix.
- The Go mirror generator now flattens `language/go/` to the root of
  `axisvela/praxo-core-go` and includes the shared `spec/` directory, so the
  repository is a Go module publication mirror with a Go-specific README.
- CI routing, release metadata checks, consumer-pin checks, execution
  correctness runner, behavior lab commands, API snapshot tooling, and
  documentation generators now use the `language/go/` source layout.
- Documentation, diagrams, repository indexes, and AGENTS build commands now
  describe the new Go location and module path. The Go registry metadata marks
  the repository as a publication source; the legacy published version remains
  recorded while the new module path awaits its first mirror tag.

### Verification

- `cd language/go`: `GOWORK=off go test ./...`, `go vet ./...`, and
  `go build ./...` pass.
- A temporary flattened copy of the Go mirror passes `go test ./...` across
  59 packages.
- Release metadata, registry state, consumer pin, language release, CI routing,
  discovery, execution-correctness, and validation script checks pass.

## [2.19.1] - 2026-12-20

Source tag `v2.19.1`.

Aligns verification fixtures, release metadata, and primary runtime edge cases
discovered after the 2.19.0 tag; no public API or wire contract change.

## [2.19.0] - 2026-12-20

Source tag `v2.19.0`. Completes the shared-core P0 parity wave without an
active wire contract change: assembly-time tool registry binding and
deterministic specs, typed OnStream projections across implementations,
execution outcome/effect evidence with runtime deadline propagation, bounded
outcome ledgers and secondary-error retention, OTel correlation-identifier
privacy defaults, JSON Schema subset convergence, and provider adapter
boundary hardening. The public Go API snapshot is refreshed for the additive
execution-contract helpers.

## [2.18.0] - 2026-12-18

Source tag `v2.18.0`. Hardens the Go
reference Core and language implementations after the 2026-12-15 security audit
and 2026-12-18 code-quality re-audit: bounded provider/HTTP/MCP/plugin reads,
portable regex structural checks, provider usage/completion alignment, process
host lifecycle cleanup, and registry/version metadata updates. No wire contract
change. See the bilingual release notes for compatibility notes.

## [2.17.0] - 2026-12-13

Source tag `v2.17.0`.

Targets: the next Go minor release and independently versioned SDK releases.
Behavioral changes and migration requirements are listed below; these source
changes do not update installed or published artifacts.

### Changed

- The experimental Go portable-config assembly report exposes a one-shot release
  callback. The local service prototype tracks generation references and releases
  a retired assembly only after in-flight runs finish.
- Align cross-SDK source governance around policy, explicit none/named/all-registered
  tool scope, and an independent no-policy opt-out. Preserve native candidate and
  controls entry points, assembly-time name bounds, and per-SDK validation timing.
  Configuration snapshots do not deep-clone service implementations. These
  follow-up source changes are unreleased, not a uniform published API claim.
- `event.MultiSink` now delivers to every sink even when an earlier sink fails and
  returns the joined errors instead of stopping at the first failure.
- `toolcall.ParseToolCall` preserves a provider-supplied `call_id` in the JSON
  tool-call shape instead of always replacing it.
- `ContextEditingMiddleware` also clears content blocks on pruned tool results.
- The HTTP client retries idempotent requests on `429 Too Many Requests`, honoring
  `Retry-After` (capped at 30 seconds), and returns the final 429 response for
  caller inspection.
- `vfs/localfs.New` now applies conservative defaults (8 MiB read, 1 MiB grep-file,
  1000 results). `NewWithOptions` with zero limits remains the explicit unbounded
  path.

### Fixed

- The experimental Go portable-config assembler preflights all extension plans
  and verifications and resolves native bindings before installation or activation.
  Missing dependencies and later plan failures no longer activate earlier
  extensions. An optional `ExtensionCleaner` cleans up already activated values in
  reverse order; cleanup errors do not replace the primary diagnostic. Final
  teardown remains host-owned, and this does not provide transactional rollback or
  a configurable service release.
- The scheduler recovers a panicking dispatch callback instead of crashing the
  process.
- The memory store copies record metadata and keeps insertion order for equal
  timestamps.
- The HTTP client header helper matches the headers actually sent.
- Bound numeric `Retry-After` values before duration conversion, including values
  larger than uint64, and normalize case-insensitive header overrides.
- `vfs/localfs` rejects non-regular files on read in every mode.
- PII redaction preserves `[]byte` and `json.RawMessage` types.
- Directory grep skips broken symlink entries instead of failing when default
  limits are enabled.
- Raw-JSON PII redaction retains exact JSON numbers rather than rounding through
  float64.
- `tool.Registry` no longer invokes tool callbacks while holding its lock.

### Migration

- Use the bilingual [Governance API guide](docs/guides/governance-api.md) to map
  actual SDK forms. Missing scope is not explicit empty; all-registered scope
  cannot expand through later registration. Remove conflicting legacy controls.
  Java's final governance, conformance and API checks passed on JDK 25; Swift
  follow-up evidence is module compilation, not XCTest.
- Python, TypeScript, Java and C# capture owned configuration at construction;
  create another agent rather than changing the source or exposed options to
  reconfigure execution. Go captures effective configuration at run entry and
  rejects removal of a required policy before that entry. Mutable service
  implementations remain application-owned in every language.
- Consumers that relied on `MultiSink` stopping at the first error must keep their
  own gating. The new contract is best-effort delivery with an aggregated error.
- Callers that relied on `localfs.New` being unbounded must switch to
  `NewWithOptions(root, localfs.Options{})`.

## [2.16.0] - 2026-12-12

Source tag `v2.16.0`. Adds the internal portable-configuration loader under
`internal/portableconfig`; no public API or wire contract change.

## [2.15.0] - 2026-12-05

Source tag `v2.15.0`.

### Changed

- Activate `SPEC_VERSION` 0.3.0: governed-by-default execution, stable execution
  classification, explicit independent opt-outs, and per-release contract
  bindings. Retain the 0.2.0 vectors and wire snapshots for unmigrated
  implementations.
- Bind Go `v2.15.0` to the 0.3.0 contract in the implementation release catalog.
## [2.14.0] - 2026-12-04

Source tag `v2.14.0`.

### Added

- Add bilingual governed-default, execution-error, and SDK stability designs with
  candidate requirement IDs. The owner retained Go v2 for the eventual default
  migration; independent SDKs prepare for 1.0. No active default or contract
  change is claimed.
- Add an optional KELIVELA client adapter mapping remote sessions to the existing
  VFS, executor, sandbox, and workspace-session interfaces, plus a staged
  allow/deny and cleanup consumer.
- Publish `adapters/workspace` and `adapters/kelivela` `v0.1.0` source tags. A
  no-replacement consumer resolved the tags and passed allow/deny and cleanup;
  live provider compatibility and isolation strength remain unverified.

### Changed

- Replace the retired remote-workspace HTTP prototype and direct E2B, Daytona,
  CubeSandbox, and OpenSandbox adapters with the optional
  `github.com/axisvela/praxo-core/adapters/kelivela` module. Provider credentials,
  selection, persistence, idempotency, and isolation remain service-owned.
- Keep the root sandbox and VFS public interfaces unchanged. The KELIVELA and
  workspace modules are prepared as independent `v0.1.0` candidates; standalone
  registry publication remains a separate gate.

### Fixed

- Keep subsequent model history aligned with the final tool name, call ID and
  arguments after middleware or HITL edits, without mutating the model's proposal.
- Bind final tool authorization to an execution snapshot and isolate arguments
  from policy callback mutation.
- Bound agent context file reads and reject invalid plugin resource limits.
- Cancel queued subagents before the runner starts; keep running cancellation
  pending until the runner returns, and reject steering after cancellation.
- Reject an empty query delimiter in KELIVELA endpoint configuration before it
  can change SDK request URL construction.
- Repair Rust publication regression fixtures to match `cargo package`, run
  release-script regression discovery in lightweight CI, and apply model
  middleware to Rust streaming requests while preserving provider and callback
  thread affinity.

### Compatibility

- Root module path remains `github.com/axisvela/praxo-core/v2`; the shared
  contract remains `SPEC_VERSION` `0.2.0`, with no active governance-default
  change. Optional adapter import migration and standalone publication gaps are
  documented in the [2.14.0 notes](docs/releases/2.14.0.md).

## [2.13.0] - 2026-11-30

Source tag `v2.13.0`.

### Security

- Reject tool name or argument changes that occur after a human approval instead
  of executing observer-mutated arguments.
- Refuse cross-origin redirects when a caller supplies an ordinary HTTP client
  to the OpenAI-compatible adapter, and in the Harmovela event sink.
- Bound process-plugin response frames by `MaxFrame` below the 64 KiB scanner
  buffer, and terminate a WASM host that times out without responding.
- Apply Linux process-count limits through a shell-compatible path with
  `/proc/self/limits` verification.

### Changed

- Build language mirrors from tracked files, excluding secret-bearing names and
  refusing symlinks.

## [2.12.0] - 2026-11-29

Source tag `v2.12.0`; GitHub release published with source archive, SBOM,
manifest, and checksums.

### Added

- `localfs.Options` and `localfs.NewWithOptions(root, options)` configure local
  filesystem backend limits.
- `scheduler.Engine.SetEnabledAsync(id, enabled)` changes schedule enablement
  without waiting for in-flight dispatch callbacks.

### Compatibility

- Next minor for the additive Go API and runtime hardening. The module path
  remains `github.com/axisvela/praxo-core/v2`; existing consumers need no import
  migration. The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Require same-origin redirects in the E2B workspace adapter so custom API keys
  and access tokens are not forwarded to another origin, and bound file
  downloads before allocating the full response.
- Validate Anthropic `message_stop` and Gemini finish reasons, and bound
  cumulative streamed text and tool arguments, retained content blocks, and
  tool-call counts.
- Mark a process plugin host unhealthy and stop admitting calls when its
  response channel closes or a frame exceeds `MaxFrame`; bound bridge stdin
  before command dispatch. A clean exit whose channel closes is still recorded
  as a stop, not a termination.
- Apply required Linux plugin rlimits in a trusted pre-exec shell launcher so
  the child and its early descendants inherit them before running; fail closed
  when no POSIX shell is available.
- Accumulate E2B process output linearly and reject malformed base64 instead of silently dropping output.

- Resolve policy paths without collapsing parent segments before following
  links, and cover Windows reparse points and dangling ancestors.
- Stop admitting plugin calls during termination and drop queued frames whose
  invocation context has already ended.

- Bound process-plugin stdin writes by the invocation context and make forced
  termination independent of a blocked write path.
- Follow dangling symlinks during policy path containment so a link cannot
  escape an allowed root.
- Refuse cross-origin redirects in the Anthropic and Gemini adapters so custom
  API-key headers are never forwarded to another host.
- Cap E2B process frames and cumulative output before allocation.

### Changed

- The `release` workflow now runs race, staticcheck, and govulncheck on the tag
  commit. staticcheck, govulncheck, and cyclonedx-gomod are pinned in release
  and CI workflows. The release gate verifies job results for scoped workflows,
  and the tag job runs adapter-module tests and vulnerability checks, so an
  absent or all-skipped scoped run is not the only evidence. The Python release
  verifies installed-artifact conformance/parity and an allow/deny smoke; the
  C# release verifies the packed nupkg in an isolated allow/deny consumer.

## [2.11.3] - 2026-11-27

Source tag `v2.11.3`.

### Changed

- Document scenario tutorials and the reference-application portfolio in the
  root README and refresh registry/evidence pages for current releases. No API
  or wire change.

## [2.11.2] - 2026-11-27

Source tag `v2.11.2`.

### Fixed

- Refresh public registry evidence links and release metadata to the current
  published versions. No API or wire change.

## [2.11.1] - 2026-11-27

Source tag `v2.11.1`.

### Changed

- Lead the module README with the Go reference implementation and correct the
  install command to `v2.11.1`. No API or wire change.

## [2.11.0] - 2026-11-26

Source tag `v2.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## [2.10.0] - 2026-11-20

Source tag `v2.10.0`.

### Added

- OpenAI-compatible, Anthropic, and Gemini SSE streaming across the declared
  Core adapters, including Anthropic and Gemini stream reassembly in the
  extended and optional SDKs.
- Go reference WASM plugin host with bounded linear memory, guest ABI,
  timeout/cancellation, and telemetry evidence.
- Process plugin hosts with JSON-Lines stdio, token authentication, health
  handshake, invocation timeout, cancellation, and typed call errors in Go,
  Python, TypeScript, Rust, C#, Dart, Ruby, Elixir, Erlang, Haskell, V, and
  OCaml. Swift carries a parse-only implementation; Java is compile-verified.
- `spec/wire/plugin-process.json` freezes the process host request/response
  frames, control methods, token environment variable, and call-error codes.

### Changed

- Anthropic and Gemini adapter parity rows now record SSE streaming support.

## [2.9.0] - 2026-11-16

### Changed

- Go memory recall is injected as untrusted historical user data instead of a
  system message. The recall block labels each record's frame and source when
  available, and assistant-written memory records now carry `source` and
  `trust` metadata.
- A stored `trust` label cannot elevate recalled content to system authority;
  missing source metadata is shown as `unknown`.
- No exported `pkg/...` API or shared wire shape changes.
  `api/2.9.0.txt` is identical to `api/2.8.0.txt`.

### Fixed

- Go memory recall no longer elevates model-generated or external content to
  system authority across turns. New tests cover malicious cross-turn memory
  and confirm that tool policy still denies the call with zero effects.
- Two-run regressions cover assistant output, application-stored tool results,
  and external writes. They do not prove disk recovery, Bridge behavior, or
  general prompt-injection prevention.

## [2.8.0] - 2026-11-14

### Added

- `agent.Options.RequirePolicy` rejects construction when no policy is
  configured.
- `agent.Options.RequireToolScope` rejects construction when `AllowedTools` is
  empty.
- HITL example (`examples/hitl`) covering approval and edit reauthorization.
- Multi-turn checkpoint recovery example (`examples/session-checkpoint`).
- Go discovery mirror support for `axisvela/praxo-core-go`.

### Changed

- Live-model examples use `get_time(zone)` with a parameter schema.

## [Unreleased]

### Changed

- Published Ruby `0.9.2`, PowerShell `0.8.1`, Perl `0.7.1`, and Lua `0.8.1`
  registry-presentation releases with Features, examples, and Limits; MetaCPAN
  now ships `README.pod`.
- Published Python `0.9.1`, TypeScript `0.8.1`, Rust `0.9.2`, C# `0.9.2`, and
  Ruby `0.8.2` with the expanded example set. npm `0.8.1` was staged, approved,
  and published as `latest`; Java Maven publication remains deferred.
- Published Elixir `0.9.2`, Erlang `0.8.2`, Haskell `0.7.1`, and PowerShell
  `0.7.2`. Perl `0.6.2` uploaded but MetaCPAN indexing was still pending.
- Published Lua `0.7.2-1` and Dart `0.6.2` with the expanded example index.
- Published source tags `php/v0.8.2` and `r/v0.10.2`. PHP split tag `v0.8.2`
  was pushed; Packagist and r-universe registry refreshes were still pending.
- Published Swift source tag `swift/v0.7.1` and split tag `0.7.1`; the
  Swift Package Index refresh was still pending.
- Added annotated sample snapshot tags for JavaScript (`javascript/v0.8.0`),
  Kotlin/Scala/Groovy/Clojure (`v0.10.0`), F# and Visual Basic (`v0.9.1`), and
  OpenCL (`opencl/v0.10.0`). These are samples over host Cores, not separate
  package releases.
- PowerShell consumer examples can explicitly select installed module `0.7.1`
  with `-UseInstalledModule`, without source fallback or a DLL override. Module
  selection regressions cover source mode, missing packages, and DLL overrides.
- Recorded local PHP `0.8.1` Composer installation, PowerShell `0.7.1`
  `Save-PSResource` download, and Perl `0.6.1` `cpanm` installation with isolated
  packaged-module consumer checks. These do not establish independent adoption.
- Clarified that `memory.Store` is storage/retrieval and does not inject records
  by default; Go recall remains opt-in, and other Core SDKs do not auto-recall.
  Added a Go regression for the default no-recall boundary.
- Recorded local Ollama live-model checks for Go, Python, and TypeScript with a
  `get_time` tool call. The Python check used an injected `http.client`
  transport because standard `urllib` hangs in the local environment; this is
  not the documented adapter path.

### Fixed

- Published Ruby `0.9.1`, which removes the undeclared `base64` runtime
  dependency and restores `require 'praxo'` under Ruby 3.4 Bundler isolation.

### Added

- Application-level governed delegation negative checks across the Core SDK
  languages with agent-loop access, from Go and Python through the native,
  shared-runtime, and adapter-based implementations. They cover child scope narrowing,
  parent/child policy composition, shared sibling budgets, child/depth limits,
  cancellation before effects, and final-argument reauthorization. Extended
  implementations use native test suites or example directories. No public Core
  API or wire change.
- Representative Go end-to-end chain (`examples/representative-chain`) using a
  real local Ollama model, MCP tool, final-argument authorization, governed
  child delegation, OTel spans, Harmovela loopback events, and a denied-edit
  zero-effect check. The test skips when `PRAXO_OLLAMA_MODEL` is unset.
  Deterministic counterparts now cover the other wired languages: Python,
  TypeScript, Java, C#, Rust, R, C, C++, Fortran, COBOL, PHP, Ruby, Elixir,
  Erlang, Lua, Perl, V, Nim, Dart, Julia, D, OCaml, Haskell, Zig, the shared
  MATLAB/Octave implementation, Delphi / Free Pascal, Objective-C, Swift, and
  PowerShell. They use in-memory or transport-seam MCP, OTel, and Harmovela
  seams.
- Recorded a clean NuGet `Praxo.Core==0.9.1` install and published-package
  consumer run using an explicit NuGet source; the earlier `NU1100` came from no
  configured source, not package incompatibility.
- Synced the Ruby release-source repository to `0.8.1` and added annotated tag
  `v0.8.1`; corrected the Ruby consumer guide to pin `praxo-core==0.8.1`.
- Sample-language entries (JavaScript, Kotlin, Scala, Groovy, Clojure, Visual
  Basic, F#, and OpenCL) now point to their host Core's representative-chain and
  delegation examples. Shell, Lisp, Tcl, and Prolog record that the bridge
  contract has no local delegation surface; their forwarding tests were rerun.
- Opt-in `require_policy`/`require_tool_scope` safe-default guards (and their
  idiomatic casing per language) across the native Core agent APIs: Go, Python,
  TypeScript, Java, Rust, C#, R, Ruby, PHP, Elixir, Lua, Perl, Erlang, C, C++,
  Dart, Objective-C, D, Zig, Swift, Julia, OCaml, Haskell, Nim, V, Delphi,
  MATLAB, Octave, Fortran, COBOL, and PowerShell. Defaults remain `false`.
- Added `consumer` and `live-model` examples for C, C++, COBOL, Fortran,
  Erlang, D, Dart, Perl, Swift, Delphi, Haskell, Julia, MATLAB, Octave, Nim,
  Objective-C, OCaml, PowerShell, V, and Zig, aligning them with the
  Go/Java/Python/TypeScript example set.
- Extended consumer starters for Ruby (`praxo-core` 0.4.1), PHP
  (`axisvela/praxo-core` 0.4.0), Elixir (`praxo_core` 0.4.0), and Lua
  (`praxo-core` 0.4.0-1). Each starter uses a deterministic model, explicit tool
  scope, and an allow/deny test; these are extended-language starters and do not
  add the four-language governed negative matrix.
- Consumer guides, package-map entries, and CI jobs for the four extended
  starters. RubyGems, Hex, and LuaRocks installs were verified locally after
  configuring the proxy CA; the Composer install of published `0.4.1` passed
  without an autoload bridge.
- Elixir `0.4.1` and Lua `0.4.1-1` publish API snapshots and the optional
  OpenAI-compatible adapters to Hex and LuaRocks.
- Native OpenAI-compatible model adapters for R, Erlang, Julia, V, Dart, Haskell,
  Swift, OCaml, Delphi, Objective-C, MATLAB, Octave, Zig, C, C++, and Fortran.
  C, C++, Fortran, Haskell, and OCaml are transport-seam adapters. COBOL remains
  not implemented pending an HTTP transport decision and a model-callback
  extension for tool specs and history.
- Native Anthropic and Gemini model adapters for Python, TypeScript, Java, Rust,
  C#, R, Elixir, Erlang, Ruby, PHP, Lua, Perl, Dart, Julia, V, D, Haskell,
  Swift, OCaml, Delphi / Free Pascal, Objective-C, MATLAB, Octave, Zig, C, C++,
  Fortran, and Nim. C, C++, Fortran, Haskell, and OCaml are transport-seam
  adapters. Tests use injected transports or loopback fixtures; no live provider
  or production authentication is claimed. COBOL remains not implemented.
- Native Harmovela HTTP event sinks for every Core implementation except COBOL:
  Python, TypeScript, Java, Rust, C#, R, Elixir, Ruby, PHP, Lua, Nim, Perl,
  Erlang, Julia, V, D, Dart, Haskell, Swift, OCaml, Delphi, Objective-C, MATLAB,
  Octave, Zig, C, C++, Fortran, and the PowerShell C# runtime. C, C++, Fortran,
  Haskell, and OCaml are transport-seam sinks. Tests use injected transports or
  loopback fixtures; no live service, authentication, ordering, or delivery
  guarantee is claimed. COBOL remains blocked on HTTP transport and event-sink
  integration.
- Native MCP clients for Python, TypeScript, Java, Rust, C#, Elixir, Erlang,
  Ruby, PHP, Dart, and Perl, plus caller-supplied transport-seam clients for R
  and Lua, with handshake, paginated tool listing, repeated-cursor and
  duplicate-name rejection, tool calls, timeout cancellation, and fake-server or
  transport-fixture tests. R uses a caller-supplied transport because base R
  lacks persistent bidirectional stdio. Remote transports and live MCP services
  remain outside the claim.
- The Go MCP reference adapter adds `ConnectStdio`/`NewStdioGateway` and
  `ConnectStreamableHTTP`/`NewStreamableHTTPGateway` for the 2025-03-26
  Streamable HTTP transport, plus `Gateway.Close` and stdio/TLS fixture tests.
  Python adds `mcp_http.StreamableHTTPTransport`, TypeScript adds
  `mcp-http.ts`, C# adds `McpStreamableHttpTransport`, and Java adds
  `McpStreamableHttpTransport`; each parses JSON and SSE responses and enforces
  HTTPS for remote endpoints. Ruby, PHP, Elixir, Erlang, Dart, and Perl add
  Streamable HTTP transports with JSON/SSE parsing. D adds `praxo.mcp` with
  stdio and HTTP transports. Delphi / Free Pascal adds `TPraxoMcpClient` with
  stdio and HTTP transports. Objective-C adds `PXRMcpClient` with stdio and
  HTTP transports. Zig adds `mcp.Client` with stdio and a curl-backed HTTP
  transport. Swift adds `McpClient`, `StdioMcpTransport`, and
  `HttpMcpTransport`; the source typechecks under the documented Windows
  SDK/MSVC workaround, while full build/test remains blocked by the Swift
  toolchain and macOS CI remains authoritative. Rust adds
  `McpClient::connect_http` over a caller-supplied `McpHttpTransport` seam. C#,
  Rust, Ruby, PHP, and Dart have local transport-fixture tests; Elixir and Erlang
  have transport-seam integration tests; Java compiles but its local runtime
  verification is pending. Other language MCP clients remain stdio or
  transport-seam only.

### Added

- Python `service-auth` adds RFC 7662 token introspection and RFC 7009
  revocation, including provider discovery, loopback tests, and an
  `--revoke-token` CLI path.
- Go `embedded-service-auth` adds RFC 7662 token introspection and RFC 7009
  revocation, with provider discovery and an `--revoke-token` CLI path.
- Java and C# service examples add RFC 7662 introspection and RFC 7009
  revocation with loopback tests and an `--revoke-token` CLI path.
- Ruby, PHP, and Dart service examples add transport-seam introspection and
  revocation; they remain handler-only examples.
- Elixir, Erlang, and Perl service examples add transport-seam introspection
  and revocation, with scripted-transport tests; they remain handler-only
  examples.
- Service authentication now covers 30 of 31 declared implementations at source
  level. Rust, Lua, D, C, C++, Objective-C, Delphi/Free Pascal, Zig, Fortran,
  PowerShell, Java, Swift, Haskell, OCaml, Julia, Nim, V, and R pass local
  scripted-transport, loopback, or file-redirected tests; GNU Octave runs the
  shared MATLAB/Octave auth test; native MATLAB remains unverified; COBOL
  documents the transport boundary only. OIDC/JWKS remains limited to Go,
  Python, and TypeScript.

### Changed

- Roadmap review separates unreleased Go fixes from published-package behavior,
  timing targets from measured results, and source coverage from example depth.
  Two-run memory regressions cover assistant output, application-stored tool
  results, and external writes using an in-memory store; they do not prove
  disk recovery or general prompt-injection prevention.
- README and quickstart separate the five-minute embed path from governed
  acceptance, and the recoverable-execution wording now says checkpoint/session
  contracts with message-history continuation rather than durable execution.
- Adapter status documents three evidence layers: contract complete, adapter
  available, and integration verified. `complete` remains contract-complete
  only.
- Delegation docs state that the subagent manager does not enforce
  parent-to-child policy, tool-scope, budget, or depth narrowing; the runner
  must derive and enforce the child scope.

### Fixed

- The Haskell service auth example no longer references a case-bound `value`
  from an outer `where` block, and the Julia example accepts callable scripted
  transports instead of requiring a `Function`.
- Java service auth tests run on Windows via `javaw` plus file redirection when
  the console `java` launcher hangs. Swift auth tests link with `lld` and the
  assembled MSVC CRT libraries, then run as a normal Windows executable.
- The PHP consumer source-mode fallback now loads `../../src/autoload.php`
  instead of a non-existent nested path; `php test_starter.php` passes locally.
- `pkg/tool.RetryPolicy` documents and tests the unknown-effect hazard: with
  `Attempts > 1` and no `ShouldRetry`, every error is retried, so a
  non-idempotent tool can duplicate an effect after a transport or timeout
  error.
- PHP `0.4.1` is published from `php/v0.4.1` with a Composer `autoload.files`
  entry for `src/autoload.php`, so Composer consumers load the SDK classes. The
  release also carries the additive `Praxo\Core\Adapters\OpenAICompatible`
  adapter and `api/0.4.1.txt`, and the conformance API check now derives the
  snapshot version from `composer.json` instead of a hardcoded `0.3.0` path.
- The Ruby consumer CI job installs the pinned gem explicitly, and the Lua
  consumer CI job installs into a temporary LuaRocks tree instead of assuming a
  writable system tree.
- The Python, TypeScript, and Java OpenAI-compatible adapters now translate core
  message fields to OpenAI wire names (`tool_calls`, `tool_call_id`). They
  previously sent `toolCalls`/`toolId`, so a tool-result follow-up was rejected
  by strict endpoints such as DeepSeek. The Go reference already emitted the
  OpenAI names.

### Published

- PyPI `praxo-core==0.7.0` and npm `@axisvela/praxo-core@0.6.0` are published
  from tags `python/v0.7.0` and `typescript/v0.6.0`. Java source tag
  `java/v0.9.0` is created; Maven Central remains at `0.7.0`.
- Registry README and registry-entry files now link the language example
  directories with absolute URLs, and the live-model examples pin the published
  Python `0.7.0` and TypeScript `0.6.0` packages.

## [2.7.0] - 2026-11-09

### Added

- The Go long-running recipe now injects deterministic failures before and after
  the rename boundary, rejects valid uncommitted temp state, and fails closed on
  corrupt committed state. Its fencing fixture now models lease expiry, renewal,
  and revocation, including persistence across restart. A boundary test records
  lost updates from concurrent writers. The example now builds a standalone
  service binary with health/readiness endpoints, bearer auth, optional TLS, and
  graceful shutdown; an integration test starts it on a real TCP port and crashes
  it before and after the rename boundary to check restart recovery. Mutations
  can use a file, SQLite, or Postgres lease, with reload-modify-save under the
  lease; SQLite is tested locally and Postgres needs a live server. The service
  also exposes basic request/error/operation metrics, accepts state/token/
  verifier/lock configuration from environment variables, re-reads token/secret
  files so credentials rotate without restart, has a concurrent submission load
  test, ships a separate verifier binary with its own token and signing secret,
  adds example Prometheus scrape/retention/alert configs with a config-only
  validation test, and adds a gated 100-submission load/fault test plus a
  fresh-checkout reproduction script. Postgres lease tests are gated by
  `PRAXO_POSTGRES_DSN` and remain unverified in this environment. OS-level power
  loss, live metrics collection/alerting, and production lease coordination
  remain out of scope.
- A Go adapter conformance recipe uses `pkg/conformance` to validate fake model,
  streaming model, tool, and retriever contracts, including mismatch failures.
- A Go retry safety recipe demonstrates retry predicates, cancellation, the
  non-idempotent duplicate-effect hazard, and a status-aware application wrapper.
- A Go event sink recipe demonstrates filtering, fan-out, publisher adaptation,
  pre-tool sink failure blocking, and terminal sink failure not masking the
  original error.
- A Go context budget recipe demonstrates deterministic compaction, System
  message preservation, fail-closed oversized prompts, summary compaction, and
  summary-model fallback.
- A Go checkpoint store recipe implements `checkpoint.Store` with atomic file
  replacement, reopen recovery, partial-temp-file tolerance, tenant-scoped
  loads, and delete.
- A Go structured-output recipe validates model output and tool arguments with
  the JSON Schema subset, rejects invalid arguments before tool effects, and
  carries the schema in `ResponseFormat`.
- A Go VFS containment recipe demonstrates rooted `localfs`, traversal/NUL/
  root-delete rejection, symlink escape rejection, read-only grants, and
  deny-by-default empty grants.
- A Go provider fallback recipe demonstrates predicate-gated primary/secondary
  model selection and cancellation without fallback.
- A Go plugin lifecycle recipe demonstrates ACTIVE-only admission, guarded
  transitions, in-flight drain with timeout/cancel distinction, revoke to
  UNLOADED, and terminal quarantine.
- A Go multi-agent recipe demonstrates delegated task launch, completion,
  failure, cancellation, mid-flight updates, parent-session listing, and
  terminal-only pruning.
- A Go streaming recipe demonstrates ordered deltas, complete final output,
  stream errors, cancellation, and typed run-stream projections.
- A workspace session example runs the shared contract conformance suite against
  the fake provider, including optional Pauser capabilities and close/attach
  error mapping.
- A Python published-package upgrade fixture installs PyPI `0.2.4`, runs the
  unchanged consumer and governed compatibility checks, upgrades to `0.3.0`, and
  reruns the full starter/governed suite. A TypeScript fixture covers npm
  `0.1.5` -> `0.2.0`, and a Java fixture covers Maven Central `0.3.0` ->
  `0.4.0`, with the same unchanged-source checks. Each is one version pair, not
  a general upgrade guarantee.

### Changed

- Coding-agent skill evidence now covers Claude Code `2.1.196` structural
  discovery and an opencode `1.18.18` deterministic published-package allow/deny
  task. Claude task execution, Codex, Copilot, and the governed negative matrix
  remain unverified.
- Embodied pilot documentation now records AKROVELA's product-owned adapter and
  deterministic P1 slice while keeping E1-E8, simulation, independent
  verification, and hardware evidence explicitly open.
- Adoption baseline documentation now records a bounded opencode pilot:
  directed integration passed with and without the skill; free selection missed
  PRAXO-CORE in 3/3 trials without the skill and selected it in 3/3 with the
  skill; and a bounded follow-up explicitly excluded it from an unsuitable
  workflow/sandbox task in 3/3 trials. The original unsuitable task timed out;
  the held-out task had one timeout and then three completed trials per condition;
  both conditions selected PRAXO-CORE in all completed trials, and one
  skill-assisted trial needed one repair. A bounded upgrade pilot installed 0.3.2
  with unchanged source and 8/8
  tests; a follow-up updated `requirements.txt` to 0.3.2 with unchanged source
  and 8/8 tests. No complete baseline or retention evidence is claimed.

## [2.6.0] - 2026-11-07

Historical entries that record `19/19` describe the source version named in that
entry. The current Behavior Lab has twenty scenarios; the HITL wave moved every
wired language to 20/20.

### Fixed

- Go `pkg/agent` now continues task-end and `OnToolResult` notifications for
  every executed tool after a tool batch reports its first tool error, then
  returns that first error. This changes observable callback/stream ordering
  after a tool error; consumers must verify handlers tolerate later successful
  outcomes. Checkpoint state still does not prove external effect commit.

### Added

- Independent Go, Python, TypeScript, and Java consumer starters install
  published packages, run deterministic models, declare explicit tool scope, and
  verify allow/deny behavior without a source checkout, local replacement, API
  key, or external model service.
- Governed negative acceptance checks cover missing policy/scope, final-argument
  and approval-edit reauthorization, and policy-service failure in those four
  consumer languages.
- Go identity/policy and long-running operation recipes, a coding-agent
  integration contract and package map, and a tool-neutral skill template. These
  are integration materials, not adoption or production-security evidence.
- Tool, model, and checkpoint wire descriptions and a shared-wire change
  classification, without widening the Go API.
- A public verification evidence index and a cross-repository
  execution-correctness evidence index covering EC-01 through EC-14, the EC-D
  `27/27` baseline result (including the EC-14 local resume ordering assertion),
  a separate `5/5` EC-11 local containment scope
  (`--scope core-containment-baseline`), product-owned effect/outbox/checkpoint
  checks, and the remaining external/blocked evidence.
- Lua now ships a `0.4.0-1` rockspec and a `lua-release` workflow that runs
  conformance, the API snapshot, and native tests, builds and installs the
  source rock, and supports LuaRocks publication with a repository API key.
- Delphi/Free Pascal now ships `praxo_core.lpk` and `build_opm.py`, which
  produce `PRAXO-CORE.zip` and its OPM submission JSON. The assets are published
  on the `delphi/v0.2.1` GitHub release for OPM's manual maintainer-review path.
- Octave now has an independent `language/octave` package root with source tag
  `octave/v0.2.1`, `DESCRIPTION`, and `build_octave_package.py`. MATLAB and
  Octave share the implementation in `language/matlab-octave-core/+praxo`; the
  generated `inst/+praxo` archive is published on the `octave/v0.2.1` release
  and submitted to Octave Packages as PR #875.
- The Haskell `praxo-core-0.2.0` source distribution is published on the
  `haskell/v0.2.0` GitHub release. Both API and manual uploads still require
  Hackage trustees to add the account to the Uploaders group.

### Published

- Published RubyGems `praxo-core` 0.2.0/0.3.0/0.4.0/0.4.1, LuaRocks `praxo-core`
  0.2.0-1, 0.3.0-1, and 0.4.0-1, Packagist split tags `v0.2.0`/`v0.3.0`/`v0.4.0`, Hex
  `praxo_core` 0.2.0/0.3.0/0.4.0, and Hex `praxo_core_erlang`
  0.2.0/0.3.1/0.4.0.
- Published PyPI `praxo-core==0.3.0`, Maven Central
  `com.axisvela:praxo-core:0.4.0`, npm `@axisvela/praxo-core@0.2.0`, NuGet
  `Praxo.Core==0.3.0`, crates.io `praxo-core==0.3.0`, PowerShell Gallery
  `praxo-core-ps==0.2.0` and `praxo-core-ps-br==0.1.0`, and MATLAB File
  Exchange `PRAXO-CORE 0.2.1` from the HITL source release wave. The crates.io
  release used GitHub OIDC Trusted Publishing.

### Source Releases

- Released source tags `python/v0.3.0`, `typescript/v0.2.0`, `java/v0.4.0`,
  `rust/v0.3.0`, `r/v0.5.0`, `csharp/v0.3.0`, `ruby/v0.4.0`, `php/v0.4.0`,
  `lua/v0.4.0`, `cpp/v0.4.0`, `elixir/v0.4.0`, `erlang/v0.4.0`,
  `fortran/v0.6.0`, and `cobol/v0.4.0`.
- Released `v/v0.1.2` to align the VPM package name with `praxo-core`.
- Released `perl/v0.1.1` with the `Praxo::Core` root package required for CPAN
  distribution indexing.
- Released `ruby/v0.4.1` with Ruby-specific source metadata pointing at
  `axisvela/praxo-core-ruby` for Ruby Toolbox and gem consumers.
- Released `ocaml/v0.3.0` with the Core module renamed from `Praxo` to
  `Praxo_core`; the opam package remains `praxo-core`. OCaml module identifiers
  cannot contain `-`, so `Praxo-Core` is the package name, not a module name.
- Added the `axisvela/praxo-core-nim` mirror with a root
  `praxo_core.nimble`, `src/`, LICENSE, and tag `v0.1.1`; nim-lang/packages
  PR #3600 points `praxo_core` at the mirror so nimpkgs can crawl it.
- Added the `axisvela/praxo-core-ocaml` mirror with dune/opam packaging, tag
  `0.2.0`, and GitHub release tarball; opam-repository PR #31106 registers
  package `praxo-core` 0.2.0.

### Fixed

- Python now snapshots the original tool name/arguments, authorizes middleware
  changes to final name or arguments, and executes the final registered tool.
  Initial denial still prevents middleware and side effects; unchanged calls
  keep one authorization.
- TypeScript and Java now apply the same final-name/argument authorization and
  final-tool resolution, with regression self-tests for mutation, denial,
  unchanged calls, and allowlist enforcement.
- PHP and C# now apply the same final-name/argument authorization and final-tool
  resolution, with regression tests for mutation, denial, unchanged calls, and
  allowlist enforcement.
- PHP and C# now clean up middleware entered before a startup failure, keep
  running later after-run callbacks after one fails, preserve the original run
  error, and fail closed when cleanup itself fails after success.
- Fortran `0.5.0` source adds middleware/lifecycle hooks, final-tool allowlist
  checks, reauthorization, cancellation, stream callbacks, a native SSE parser,
  and caller-provided batch tool dispatch, reaching 19/19 behavior scenarios.
- COBOL `0.3.0` source adds middleware/lifecycle hooks, final-tool allowlist
  checks, reauthorization, cancellation, stream callback parts, a native SSE
  parser, and caller-provided batch tool dispatch, reaching 19/19 behavior
  scenarios. Parallel tools are delegated to the batch dispatcher.
- Erlang `0.3.1` source adds policy/middleware/lifecycle authorization,
  cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
  and run-scoped call limits, reaching 19/19 behavior scenarios. `0.3.1` also
  aligns the package metadata with the source version.
- Elixir `0.3.0` source adds policy/middleware/lifecycle authorization,
  cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
  and run-scoped call limits, reaching 19/19 behavior scenarios.
- Lua `0.3.0` source adds middleware/lifecycle authorization, cancellation,
  stream callbacks, a native SSE parser, and caller-provided batch tool
  dispatch, reaching 19/19 behavior scenarios.
- C++ `0.3.0` source adds middleware/lifecycle authorization, cancellation,
  stream callbacks, a native SSE parser, bounded parallel tools, and run-scoped
  call limits, reaching 19/19 behavior scenarios.
- Ruby `0.3.0` source adds middleware/lifecycle authorization, cancellation,
  stream callbacks, a native SSE parser, bounded parallel tools, and run-scoped
  call limits, reaching 19/19 behavior scenarios.
- C `0.5.0` source adds policy authorization, ordered middleware, lifecycle
  cleanup, final-tool allowlist checks, reauthorization of middleware changes,
  cancellation, streaming callbacks, an SSE parser, and bounded parallel tools.
  Unix uses pthread workers; Windows keeps the sequential path. `0.4.0` added
  the cancellation, streaming, and SSE work.
- PHP `0.3.0` source adds streaming runs, cancellation, an SSE parser, final
  authorization, lifecycle cleanup, and caller-provided cooperative parallel
  tool dispatch, reaching 19/19 behavior scenarios.
- R `0.4.0` source adds bounded parallel tools using `mclapply` on Unix and a
  PSOCK cluster on Windows. R `0.3.0` added policy and middleware hooks,
  final tool allowlist and
  reauthorization, lifecycle cleanup, cancellation, streaming callbacks, and an
  SSE parser. Parallel tool execution remains unsupported.
- Rust `0.2.0` source exposes `run_stream`, cooperative cancellation through
  `CancellationToken`, and an OpenAI-compatible SSE parser that rejects
  truncated or half streams. The crates.io package remains at `0.1.4` until
  publication.
- Rust now honors `max_parallel_tools` with bounded concurrency while preserving
  authorization, result, and after-tool ordering.
- Rust now cleans up entered middleware on a startup failure, keeps running later after-run callbacks after one fails, preserves the original run error, and fails closed when cleanup fails after success.
- Rust now rechecks the final tool name against the allowlist, reauthorizes
  middleware-mutated arguments or names, and executes the final registered tool.
- C# now exposes `RunStream`, honors `AgentOptions.CancellationToken` during
  model and tool work, rejects truncated or half SSE streams, and executes tools
  in parallel up to `MaxParallelTools` while preserving result and after-tool
  order. Source version is `0.2.0`; NuGet remains `0.1.2` until publication.
- Python, TypeScript, and Java now clean up middleware entered before a startup
  failure, keep running later after-run callbacks after one fails, preserve the
  original run error, and fail closed when cleanup itself fails after success.
  Python task cancellation is now a `BaseException` cleanup path rather than
  bypassing after-run; cancellation tests cover model and tool execution in all
  three languages.
- Python, TypeScript, and Java now honor `maxParallelTools`/`max_parallel_tools`
  with bounded concurrency while preserving authorization, result, and after-tool
  ordering. TypeScript also preserves message history between steps when no
  context budget is configured.
- Python, TypeScript, and Java now reject OpenAI-compatible SSE streams that end
  without completion or with a half-packet instead of returning partial output.
  TypeScript also processes the final buffered line at EOF.
- Compatibility Lab now writes a unique directory per execution with run ID,
  UTC start/finish, pre-run Git metadata, explicit `not_run` commands, and a
  `latest.json` pointer, so a later success cannot overwrite an earlier failure.
- Workspace runtime profile tool construction now validates the profile before
  selecting tools and returns an error for invalid configuration. It cannot
  produce a partial or executable tool set from an invalid state/local/sandbox
  profile.
- Fortran schema parsing rejects malformed supported fields. Validation of an
  unset or failed schema returns a local error rather than accessing unallocated
  storage. Empty enums now match Go's documented unset-enum behavior. The
  published `0.2.1` declaration snapshot and bounded pattern limits are unchanged.

### Added

- All sixteen Behavior Lab languages now implement human-in-the-loop interrupt
  decisions: Go, Python, TypeScript, Java, Rust, R, C#, C, PHP, Fortran, COBOL,
  Ruby, Elixir, Erlang, C++, and Lua. Each SDK exposes approve/edit/reject/
  respond decisions, a decision handler, and where applicable a boolean
  approval handler. Interrupted calls emit `tool.interrupt`, edited arguments
  are reauthorized before effects, rejection fails closed with
  `AGENT_APPROVAL_DENIED`, and missing handlers fail with
  `AGENT_INTERRUPT_UNHANDLED`. The Behavior Lab now has twenty scenarios and
  reports 320 passed, 0 unsupported in a clean-tree local run at `4ffd83b`.
- C source version is `0.6.0` with a new `api/0.6.0.txt` baseline for the
  appended `PxAgentOptions` interrupt fields.
- Fortran `0.3.0` source uses pinned upstream RE2 and Abseil through
  an original MIT C ABI library for full default RE2 syntax and UTF-8 Unicode
  patterns. Native tests cover groups, alternation, repetition, Unicode
  properties/case folding, NUL, invalid patterns, and resource limits. This adds
  C++ build/runtime requirements; the published `fortran/v0.2.2` tag is unchanged.
- A cross-language compatibility lab runs deterministic conformance, API
  snapshot/signature checks, and parity checks for Python, TypeScript, Java,
  Rust, Fortran, and COBOL, records toolchains and command results, and writes
  JSON and Markdown reports. It is contract evidence only, not provider,
  production, or security verification.
- A cross-language behavior lab runs nineteen agent scenarios across
  agent-capable and extended implementations, reports explicit unsupported cells
  and suite-level limits, and separates behavior tiers from contract tiers.
  Agent-capable is Go, Python, TypeScript, Java, Rust, R, and C#; extended is
  C, PHP, Fortran, COBOL, Ruby, Elixir, Erlang, C++, and Lua; other
  implementations are optional. The lab now wires sixteen languages, with R and
  C contributing selected native-suite rows. Clean CI at `33ea6cb` reported 152
  passed, 152 unsupported, and no failures.
- Added a "When Not to Use PRAXO-CORE" guide covering non-goals, alternative
  starting points, product-owned capabilities, and migration/exit costs.
- Added an evaluation-only workspace runtime profile that composes state, local,
  and sandbox environments while exposing execution tools only from explicit
  capabilities. It does not add a `pkg/...` API or change default behavior.
- Documented language support levels (`maintained`, `community`, `experimental`,
  and `deprecated`) separately from maturity, with matrix assignments pending
  maintainer confirmation.
- Rust source now provides `tool.Gateway`, `GatewayInfo`, `GatewayTool`, and
  `gateway_tools`, plus a `jsonschema.Schema` wrapper with `from_json` and
  `validate`, and a `0.1.2` API snapshot. No source tag is published by this
  change.
- Fortran source now carries the full typed stream-part fields (run/session IDs,
  kind, step, data, timestamp), a `schema`/`schema_from_json` wrapper, and a
  `0.2.1` API snapshot. The validated JSON Schema subset still uses bounded
  ASCII patterns. No source tag is published by this change.
- COBOL source adds an in-memory `praxo-registry` program for tool
  register/get/list/clear. It is partial parity: no concurrency and no custom
  spec provider.
- Released source tags `rust/v0.1.2`, `fortran/v0.2.1`, and `cobol/v0.1.1`.
  These are source releases; no package-registry publication is claimed.
- COBOL current source adds `praxo-registry-scoped` with caller-owned state and
  a `0.1.2` API snapshot, preserving the published two-parameter
  registry entry point and `0.1.1` snapshot. Native consumer fixtures cover tool
  discovery, dispatch, policy denial, capacity, replacement, and agent isolation.
- Fortran `0.2.2` and COBOL `0.1.2` source-release preparation includes the
  schema corrections and scoped registry above. Fortran's full RE2 and Unicode
  pattern support are not implemented; no package-registry publication is claimed.
- Release preparation for Python `0.2.3` (PyPI Trusted Publishing on tag),
  TypeScript `0.1.3` (npm staged publishing on tag), and Java `0.2.3` (source
  tag). These include the final authorization and lifecycle/cancellation cleanup
  fixes.
- Published TypeScript `@axisvela/praxo-core@0.1.3` on npm after maintainer
  approval on 2026-10-31, with provenance from the trusted publisher. A clean
  temporary-project install imported `Agent` and `Registry` and reported
  `SPEC_VERSION` `0.2.0`. Current main contains unreleased parallel-tool, SSE,
  and history fixes beyond `0.1.3`.
- Published TypeScript `@axisvela/praxo-core@0.1.5` on npm from source tag
  `typescript/v0.1.5`, with an agent-framework-first README, npm keywords,
  documentation/examples links, current source, and `0.1.5` API snapshots.
  A clean temporary-project install imported `Agent` and `Registry` and
  reported `SPEC_VERSION` `0.2.0`.
- Published Python `praxo-core==0.2.4` on PyPI from source tag
  `python/v0.2.4`, with an agent-framework-first README and package
  description, plus `0.2.4` API snapshots. A clean venv install reported
  version `0.2.4` and returned a minimal agent answer.
- Published Rust `praxo-core@0.1.2` to crates.io from source tag
  `rust/v0.1.2`. A clean temporary project installed the crate and reported
  `SDK_VERSION` `0.1.2` and `SPEC_VERSION` `0.2.0`. That release did not include
  the later Rust test additions.
- Published Rust `praxo-core@0.1.3` with clearer crate metadata and README copy,
  plus an `api/0.1.3.txt` snapshot.
- Published Rust `praxo-core@0.1.4` to correct the crate README install
  guidance. A clean temporary project reported `SDK_VERSION` `0.1.4` and
  `SPEC_VERSION` `0.2.0`; `0.1.4` is the latest crates.io version.
- Published PHP `axisvela/praxo-core@0.1.0` on Packagist from the split
  repository `axisvela/praxo-core-php` at commit `bb07f56`. A Composer install
  smoke is not yet recorded.
- Published Dart `praxo_core@0.1.1` on pub.dev under publisher `axisvela.com`.
  A clean project installed the package, imported
  `package:praxo_core/praxo_core.dart`, and ran a minimal agent. The source tag
  is `dart/v0.1.1`.
- Published Ruby `praxo-core@0.1.0` on RubyGems from source tag
  `ruby/v0.1.0`. A clean project installed the gem and ran a minimal agent.
- Published Lua `praxo-core@0.1.0-1` on LuaRocks from source tag
  `lua/v0.1.0`. Local rock build, module load, conformance, and tests passed;
  registry install smoke is pending.
- Published C# `Praxo.Core@0.1.2` on NuGet from source tag `csharp/v0.1.2`
  through GitHub Actions Trusted Publishing. The workflow built, ran
  conformance/API/tests, packed, and pushed the package; a local .NET consumer
  install is not yet recorded.
- Published Elixir `praxo_core@0.1.1` on Hex from source tag `elixir/v0.1.1`.
  A clean Mix project installed the package, loaded `Praxo.Agent`, and reported
  version `0.1.1`. This is a package-only release; HexDocs are not published.
- Published Java `com.axisvela:praxo-core:0.3.0` on Maven Central from source
  tag `java/v0.3.0`, with `com.axisvela.praxo` packages, sources, javadoc, and
  GPG signatures. The historical `java/v0.2.3` tag retains `io.axisvela.praxo`.
- Published D `praxo-core@0.1.0` on DUB/code.dlang.org from the split
  repository `axisvela/praxo-core-d`. `dub fetch praxo-core` succeeded; the
  main source tag remains `d/v0.1.0`.
- Published Erlang `praxo_core_erlang@0.1.1` on Hex from source tag
  `erlang/v0.1.1`; the OTP application name remains `praxo_core`. A clean
  rebar3 project fetched, compiled, and loaded `praxo_agent`.

### Changed

- Java source now uses `com.axisvela.praxo` packages and Maven groupId
  `com.axisvela` for Maven Central. This is a breaking import and coordinate
  change targeted at `0.3.0`; the last source tag `java/v0.2.3` retains
  `io.axisvela.praxo`. No Java source tag or Maven Central publication is
  claimed by this change.

## [2.5.2] - 2026-10-30

### Added

- The governed-workspace example validates required controls before model calls,
  binds single-use in-memory approvals to final filesystem arguments, and
  rechecks policy at invocation. Regression fixtures cover control failures,
  post-approval edits, queued revocation, and masked tool errors. This does not
  add a Core profile/API or change ordinary agent defaults.
- The governed-workspace example includes an opt-in context admission path for
  caller-fetched memory and skills. Untrusted material is data-wrapped, approved
  skills are digest-bound, summaries retain lineage, and restore rebuilds
  instructions. It rejects late System injection and unmanaged inputs without
  changing ordinary recall, skill, compaction, or restore behavior.
- The OpenTelemetry adapter has a runnable in-memory example and regression test
  covering event spans and allowlisted data without a collector or model key.
- Added a public verification evidence index covering Core tests, governed
  examples, containment, adapters, A2A/IAM contracts, integration recovery, and
  product effect ledgers, with explicit claim levels and remaining limits.
- Local VFS operations now use `os.Root` after path authorization, preventing a
  symlink swapped after the policy check from redirecting reads, writes, stats,
  listings, deletes, or Grep file access outside the workspace. Absolute
  symlinks are rejected; use relative targets inside the workspace.

### Fixed

- Documentation matrix tests use fixed parsing fixtures and current canonical
  source metadata instead of hard-coded release tags, preventing language
  releases from invalidating documentation gates. Language support pages and
  CI coverage notes now match the latest recorded source tags.

## [2.5.1] - 2026-10-28

### Added

- Go public API snapshot check mode, with nonwriting drift and command-failure
  regressions, enforced on all three Go CI platforms.
- Compiler-derived C public-header snapshots, immutable version baselines, and
  CTest gates for declaration, field, callback, enum, and macro changes.
- A read-only release prerequisite verifies successful CI/docs main-push runs
  for the exact tag SHA before the publication job receives write permissions.
  Main-push documentation builds are no longer path-filtered.

### Changed

- Published Python 0.2.1 as `praxo-core==0.2.1` on PyPI via Trusted Publishing,
  with source tag `python/v0.2.1` and new `api/0.2.1.txt` /
  `api/0.2.1.signatures.txt` baselines. `python/v0.2.0` and its historical
  snapshots remain unchanged. A clean `pip install praxo-core==0.2.1` and
  installed-package smoke passed.
- Published Python 0.2.2 as `praxo-core==0.2.2` on PyPI via Trusted Publishing,
  with source tag `python/v0.2.2`, new `api/0.2.2.txt` /
  `api/0.2.2.signatures.txt` baselines, and historical PII tool-call redaction.
  A clean `pip install praxo-core==0.2.2` and installed smoke passed.
- Released Rust source tag `rust/v0.1.1` with PII tool-call history redaction and
  the Rust conformance inventory gate; exported API is unchanged. Also released
  `elixir/v0.1.1`, `erlang/v0.1.1`, `objc/v0.1.1`, `delphi/v0.2.1`,
  `v/v0.1.1`, `nim/v0.1.1`, `matlab/v0.2.1`, `java/v0.2.2`, and
  `csharp/v0.1.1` with the same PII history fix and their conformance
  inventory gates.
- Published TypeScript `@axisvela/praxo-core@0.1.2` on npm with matching API and
  signature snapshots. The first publication used a short-lived bypass token
  because staged approval was unavailable, so it carries no provenance claim.
  Configure an npm trusted publisher before the next release.
- Public documentation now calls language implementations Core/Core
  implementations instead of SDKs, while preserving third-party provider SDK
  names and historical release notes.
- Compatibility policy now distinguishes rejecting invalid input from tightening
  the documented valid domain, and requires lifecycle/order changes to be
  released with behavioral evidence. Pre-1.0 Core implementation breaking
  changes require a minor version and migration note rather than a silent patch.

### Fixed

- OpenAI-compatible streams now reject EOF without either `[DONE]` or a finish
  reason, and map cached prompt tokens from `prompt_tokens_details`.
- Tool execution no longer starts another tool after cancellation, including
  tools waiting for a parallel execution slot; the worker count is bounded by
  the batch size.
- Scheduler registration rejects nil schedules, empty IDs, and invalid cron
  expressions, and replacing an existing ID removes its previous cron entry.
  `SetEnabled` returns entry-registration errors instead of ignoring them.
- `formatter.WatchFormat.FormatAll` reports per-file formatter failures while
  continuing to format other detected files, instead of silently succeeding.
- PII middleware now redacts historical tool-call arguments before they are sent
  back to a model and handles typed `map[string]string` / `[]string` tool
  results. Nested values are copied without mutating the caller's originals or
  live tool invocation arguments. Python, TypeScript, Java, C#, Rust, Elixir, Erlang,
  Objective-C, V, Nim, and MATLAB now apply the same historical tool-call
  redaction.
- TypeScript source now targets `0.1.3` and derives `SDK_VERSION` consistency
  from a test, fixing the published `0.1.2` artifact's stale `0.1.0` export in
  the next release.
- The C conformance runner validates specVersion, group names, non-empty vector
  groups, unique IDs, and input/expect objects before executing fixtures, with
  negative CTest coverage. Ruby, Perl, Lua, PHP, Rust, C++, Elixir, Erlang, Dart, and D runners
  now reject missing or empty required vector groups; Ruby, Perl, Rust, C++,
  Elixir, Erlang, and Dart have local negative checks. The Objective-C
  conformance harness now also checks specVersion, group, and non-empty vectors.
  The Delphi Python driver preflights the exact group inventory, metadata, and
  non-empty vectors before compiling.
- The OpenAI-compatible adapter maps text/image_url content blocks and
  schema-backed response formats; unsupported blocks and schema-less response
  formats now fail explicitly instead of being silently dropped.
- Go API checks compare declaration sections rather than shell-decoded package
  descriptions, preserve UTF-8 declaration changes, and report declaration diffs.
- Process crash tests use explicit post-start synchronization instead of racing
  the startup health response against immediate child exit.
- Go runs cleanup for middleware entered before startup failure, continues
  remaining AfterRun callbacks after an error, and releases call-limit and tool
  selection state even when a failed run has no Result. The original execution
  error remains primary; startup rejection still emits no run events.
- C conformance invokes the public Core API instead of test-only algorithms,
  including actual checkpoint roundtrips and agent tool history. Tool results
  use `toolId`, and empty event predicates no longer forward all events.
- Split parity validation discovers released Core inventories from the language
  matrix and checks Go declarations, methods, and fields against the API
  snapshot. Fortran and COBOL inventory rows reference the existing Hook and
  Result symbols rather than nonexistent Policy and RunResult names.
- C parity now marks the agent loop and call limits partial: the loop has no
  cancellation path, and call-limit state is not safe to share across
  concurrent runs. Boundary tests cover step, token, usage, and limit edges.
- Conformance runners reject missing, empty, or unexpected vector groups instead
  of succeeding with files that were never executed. Go inventory checks and
  Python/TypeScript diagnostics have negative tests.
- TypeScript adds a source-declaration snapshot covering public signatures,
  fields, optionality, constructors, methods, aliases, enums, and constant
  types, with mutation tests; the historical export-name snapshot is unchanged.
- Release artifacts include a deterministic manifest with tag, commit, spec,
  toolchain, SBOM scope, and attachment hashes. Checksums cover archive, SBOM,
  and manifest; the SBOM remains root-module scoped.
- C adds CMake install rules for the static library and public headers. CI
  compiles and runs a consumer against the installed prefix. pkg-config, CMake
  package config, shared libraries, and ABI guarantees remain out of scope.
- Added a Python Trusted Publishing workflow for `python/v*` tags and manual
  TestPyPI/PyPI dispatch. It verifies version, SPEC_VERSION, tag, builds wheel
  and sdist, consumes both installed artifacts, and publishes via OIDC. Manual
  dispatch defaults to build-only; PyPI publisher configuration and the first
  successful upload remain pending.
- Added TypeScript npm package metadata and a release workflow that verifies the
  repository URL/version/tag, builds and consumes the tarball, stages npm
  packages by default, and allows explicit direct publish after npm trusted
  publisher approval. npm publication remains pending.
- CI installs the Python wheel and sdist and the TypeScript package tarball in
  clean environments, then runs the installed-package smoke tests outside the
  source tree. Registry publication remains pending.
- Python adds a signature snapshot for class constructors, dataclass fields and
  defaults, methods, properties, functions, and constants, with mutation tests.
  The historical export-name snapshot remains unchanged.
- Corrected stale language status text: C now documents its public Core API and
  partial cancellation/concurrency limits, MATLAB/Delphi list all eleven vector
  groups, Tcl records verified Linux CI, COBOL no longer describes its released
  tag as pending, provenance uses current paths and tags, and `spec/`/`AGENTS.md`
  name all independently implemented Core SDKs and current test commands.
- Go validates and repairs final output before completion hooks, checkpoint
  projections, memory writes, and completion notification, for both text and
  structured-tool answers. A completion sink error is returned without a second,
  contradictory failure notification. Completion hooks receive a result copy
  and cannot rewrite validated output or identity; final writes are not transactional.
- Go adopts context compaction output even when replacing an older message with
  a marker leaves the message count unchanged, and reports the compaction hook.
- Recursive local VFS searches recheck each file path before reading it and
  discard partial matches when a path is denied. Filesystem TOCTOU remains open.
- Windows process hosts serialize Job Object close, usage queries, and tree
  termination to avoid handle races during shutdown.

### Added

- Promoted C to a native Core SDK with a public memory/event/checkpoint/policy/
  context/middleware/agent API and source tag `c/v0.2.0`.
- Promoted Delphi/Free Pascal to a native Core SDK with runtime and middleware
  helpers, all eleven vector groups, and source tag `delphi/v0.2.0`.
- Promoted Haskell to a native Core SDK with runtime, middleware, and all eleven
  vector groups; released source tag `haskell/v0.2.0`.
- Promoted MATLAB/Octave to a native Core SDK with all eleven vector groups,
  integrated middleware, and tagged `matlab/v0.2.0`.
- Completed Fortran PII redaction for email, SSN, credit-card, and phone
  patterns, upgraded its Core parity inventory, and tagged it `fortran/v0.2.0`.
- Marked the Elixir, Nim, V, Objective-C, and Erlang Core SDKs complete after
  their integrated middleware surfaces passed their tests and CI jobs.
- Promoted OCaml to a native Core SDK with integrated PII, structured output,
  call limits, and tool selection; released source tag `ocaml/v0.2.0`.
- Added an OpenCL sample in `language/opencl/examples` that uses the C SDK and an OpenCL
  ICD, with a CPU-capable POCL CI job.
- Added a SWI-Prolog bridge over the maintained bridge CLI, with forwarding,
  UTF-8, error, and exit-code tests, and tagged it `prolog/v0.1.0`.
- Added Groovy and Clojure samples over the Java SDK, with CI jobs and language
  matrix entries.
- Added a native Erlang Core SDK under `language/erlang` with all eleven vector
  groups, native tests, API snapshot/parity, and an OTP 29 CI job; tagged
  `erlang/v0.1.0` with documented partial opt-in surfaces.
- Added an F# sample over the C# / .NET SDK in `language/fsharp/examples`, registered it
  in the language matrix, and added it to the .NET CI job.
- Added a maturity column to the language support matrix, separate from source
  tags and version numbers; it distinguishes reference, complete, partial,
  sample, planned, and consumer-gated declared scope.
- Tagged source releases `lisp/v0.1.0` and `tcl/v0.1.0`; these are Bridge-stage
  source tags, not package-registry releases.
- Tagged source releases `haskell/v0.1.0`, `matlab/v0.1.0`,
  `delphi/v0.1.0`, and `ocaml/v0.1.0`; these are Wire-stage source tags, not
  package-registry releases, and documented partial surfaces remain.
- Tagged source releases `fortran/v0.1.0`, `elixir/v0.1.0`, `nim/v0.1.0`,
  `v/v0.1.0`, and `objc/v0.1.0`; these are source tags, not package-registry
  releases, and documented partial surfaces remain.
- Registered Groovy, J#, FoxPro, classic Visual Basic, TCL, Q, and Assembly as
  planned or consumer-gated candidates. Clojure and OpenCL were already listed.
- Added the Go-reference US-style phone rule to built-in PII redaction in the
  Elixir, Nim, V, and Objective-C SDKs, with boundary regressions.
- Use collision-resistant run IDs in the Elixir, Nim, and V agent loops, with
  regression tests for rapid successive runs.
- Add a Tcl bridge wrapper over the maintained bridge CLI, with forwarding,
  UTF-8, error, and exit-code tests.
- Opt-in PII redaction, structured-output validation, and per-run model/tool
  call limits in the Elixir, Nim, V, and Objective-C agent loops.
- Opt-in agent tool selection in the Elixir, Nim, V, and Objective-C
  candidates, including end-to-end allow and deny tests.
- Consumer-supplied synchronous model callbacks for the Elixir, Nim, and V
  agent-loop candidates, with multi-step and error regression tests.
- Objective-C event correlation tests for distinct run IDs and session IDs.
- Experimental Haskell, Free Pascal, and MATLAB/Octave agent loops with local
  agent-loop vector tests. These remain Wire-stage candidates pending the
  remaining Framework behavior and verification.
- OCaml experimental agent-loop callback failure tests and local toolchain
  setup instructions. The loop remains unreleased and requires further review.

### Fixed

- Avoid catching `halt/1` inside the Prolog bridge wrapper and tag the fix as
  `prolog/v0.1.1`.
- Preserve unresolved parent path components in the unreleased Elixir, Nim, V,
  Objective-C, and OCaml lexical path checks. These checks still do not provide
  filesystem or symlink containment.
- Preserve nested model state in the unreleased Elixir fallback model and reject
  negative usage in the Haskell experimental agent loop.

### Added

- `language/elixir/`: unreleased native Elixir Core SDK with all eleven vector
  groups, native tests, API snapshot/parity, and a CI job. Verified locally with
  Elixir 1.20.4 on Erlang/OTP 29; release and remote CI are not yet claimed.
- `language/nim/`: unreleased native Nim Core SDK with all eleven vector groups,
  native tests, API snapshot/parity, and a CI job. Verified locally with Nim
  2.2.12 and MinGW; release and remote CI are not yet claimed.
- `language/v/`: unreleased native V Core SDK with all eleven vector groups,
  native tests, API snapshot/parity, and a CI job. Verified locally with V
  0.5.2; release and remote CI are not yet claimed.
- `language/objc/`: unreleased native Objective-C Core SDK with all eleven
  vector groups, native tests, API snapshot/parity, and a CI job. Verified
  locally with clang + GNUstep, including strict JSON duplicate/trailing
  rejection. Apple Foundation, macOS CI, and release are not yet claimed.
- `language/matlab/`: unreleased native MATLAB/Octave Wire-stage candidate targeting
  Framework, with local Octave validation for toolcall, JSON Schema, and plugin
  vectors. MATLAB runtime, remote CI, agent loop, and release are not claimed.
- `language/delphi/`: unreleased native Delphi/Free Pascal Wire-stage candidate
  targeting Framework, with local Free Pascal 3.2.2 validation for toolcall,
  JSON Schema, and plugin vectors. Delphi compiler, remote CI, agent loop, and
  release are not claimed.
- `language/ocaml/`: unreleased native OCaml Wire-stage candidate targeting
  Framework, with local OCaml 4.14.2 bytecode validation for toolcall, JSON
  Schema, and plugin vectors. Native compilation, remote CI, agent loop, and
  release are not claimed.
- `bindings/lisp/`: unreleased SBCL bridge over the maintained runtime, with
  local UTF-8, forwarding, error, and exit-code tests. It does not implement a
  Lisp agent loop; remote CI and consumer details remain pending.
- Rust compiler-derived public API snapshots and parity symbol checks, with
  regression tests for rustdoc extraction and stale-page exclusion. No Rust
  runtime APIs or dependencies changed.
- `language/haskell/`: unreleased native Wire candidate for strict JSON, tool-call
  parsing, bounded JSON Schema validation, and plugin manifest checks. Local
  tests pass 24 shared vectors across three declared groups, native regressions,
  and source API/parity checks. No agent loop or Hackage release is claimed.
- `language/swift/Sources/PraxoCore`: Swift core loop, middleware, context, memory,
  checkpoint, policy, event, and conformance dispatch for all eleven vector
  groups.
- Julia and R core loops with conformance wiring for all eleven vector groups.
- Swift, Julia, and R `0.2.0` core SDKs with API snapshots, tagged
  `swift/v0.2.0`, `julia/v0.2.0`, and `r/v0.2.0`.
- `perl/`: Perl core SDK with all eleven vector groups, 27 tests, an API
  snapshot, and the `perl-conformance` CI job. Tagged `perl/v0.1.0`.
- `cpp/`: C++20 core SDK with all eleven vector groups, core tests, an API
  snapshot, and the `cpp-conformance` CI job. Tagged `cpp/v0.1.0`.
- `ruby/`: Ruby core SDK with all eleven vector groups, core tests, an API
  snapshot, and the `ruby-conformance` CI job. Tagged `ruby/v0.1.0`.
- `lua/`: Lua 5.4 core SDK with all eleven vector groups, core tests, an API
  snapshot, and the `lua-conformance` CI job. Tagged `lua/v0.1.0`.
- `javascript/`: Node sample that consumes the TypeScript package, with a CI
  smoke job. No separate JavaScript core or tag.
- `dart/`: Dart core SDK with all eleven vector groups, core tests, an API
  snapshot, and the `dart-conformance` CI job. Tagged `dart/v0.1.0`.
- `kotlin/` and `scala/`: JVM samples that consume the Java SDK, with
  `kotlin-sample` and `scala-sample` CI jobs. No separate tags.
- Language expansion now also tracks D, Objective-C, VBScript, and Zig.
- `zig/`: Zig 0.17 core SDK with all eleven vector groups, tests, an API
  snapshot, and the `zig-conformance` CI job. Core tagged `zig/v0.2.0`;
  `zig/v0.1.0` remains the wire tag.
- `d/`: D core SDK with all eleven vector groups, tests, an API snapshot, and
  the `d-conformance` CI job. Tagged `d/v0.1.0`.
- Wave 2 language plan for JavaScript, C++, Dart, Ruby, Kotlin, Scala, MATLAB,
  Perl, Delphi, OCaml/Caml, Lua, Scratch, COBOL, Prolog, and ABAP. C++, Ruby,
  Perl, Lua, and COBOL target core tier.
- `docs/languages/index.md` and `docs/getting-started/index.md` for SDK discovery and docs
  navigation.
- `internal/spec/privacy_test.go`: opt-in git-history and working-tree checks
  for non-public email domains and internal hostnames.
- Multilingual SDK design (`docs/contributing/core-design.md`) and roadmap
  (`docs/languages/support.md`) for Python, TypeScript, and Java SDKs.
- `spec/` scaffold: `SPEC_VERSION`, event/error/schema/plugin wire artifacts,
  `parity.md`, and the conformance-vector format.
- Conformance vectors for the agent loop, toolcall, JSON Schema, plugin,
  memory, event, stream, checkpoint, and policy groups.
- `internal/spec`: the Go vector runner, spec-version checks, wire-reference
  checks, and the parity linter.
- `spec-conformance` CI job.
- `language/python/praxo`: Python SDK core for model, tool, event, policy, memory,
  checkpoint, agent loop, streaming, and JSON Schema validation.
- `language/python/praxo/adapters/openaicompat`: OpenAI-compatible adapter with
  non-streaming and SSE streaming paths.
- `language/python/conformance/run.py` and the `python-conformance` CI job. The Python
  SDK passes all eleven conformance vector groups.
- Python context management: `ContextBudget`, deterministic compaction,
  `ModelSummarizer`, offload hooks, and bounded `AGENTS.md` loading.
- Python middleware: call limits, fallback model, PII redaction, structured
  output, and tool selection, integrated into the agent loop.
- `spec/vectors/context.json`: token estimation, deterministic compaction,
  truncation, and fail-closed budget vectors for Go and Python.
- `spec/vectors/middleware.json`: PII, structured output, call limits, tool
  selection, and fallback vectors for Go and Python.
- `language/python/API.md`, `language/python/api-snapshot.py`, and `language/python/api/0.2.0.txt`.
- Python wheel and sdist build verified in a clean virtual environment.
- `typescript/`: TypeScript SDK core for model, tool, event, policy, memory,
  checkpoint, context, middleware, streaming, and the agent loop.
- `language/typescript/src/conformance/run.ts` and the `typescript-conformance` CI job.
  The TypeScript SDK passes all eleven conformance vector groups.
- TypeScript package build, `node:test` smoke coverage, and npm lockfile.
- TypeScript `AbortSignal` cancellation and OpenAI-compatible adapter with
  non-streaming and SSE paths.
- `language/typescript/api-snapshot.js`, `language/typescript/api/0.1.0.txt`, and the TypeScript
  parity check.
- TypeScript `npm pack` and `npm publish --dry-run` verification. Publication
  remains a release-credential step.
- Decision D9: TypeScript keeps the dependency-free JSON Schema subset
  validator instead of adopting Zod.
- `java/`: Java 21 SDK core for model, tool, event, policy, memory, checkpoint,
  context, middleware, streaming, and the agent loop.
- `language/java/.../conformance/Run.java` and the `java-conformance` CI job. The Java
  SDK passes all eleven conformance vector groups.
- Decision D10: Java keeps the dependency-free JSON utility instead of adopting
  Jackson.
- Java virtual-thread model/tool execution and `CancellationToken` cancellation.
- Java OpenAI-compatible adapter with non-streaming and SSE paths, plus local
  adapter and concurrency self-tests.
- Java API snapshot (`language/java/api/0.2.0.txt`), `ApiSnapshot --check`, and the
  Java parity checker.
- `rust/`: Rust SDK core for model, tool, event, policy, memory, checkpoint,
  context, middleware, streaming types, and the agent loop.
- `language/rust/src/bin/conformance.rs`, the `rust-conformance` CI job, and seven
  Rust unit tests. The Rust SDK passes all eleven conformance vector groups.
- Rust SDK `0.1.0` source tag `rust/v0.1.0`.
- `docs/contributing/language-policy.md`: tiered plan for C#, Visual Basic,
  PowerShell, Shell, PHP, Swift, R, Julia, Haskell, Fortran, and Lisp.
- `spec/languages.md`: canonical language support matrix.
- `spec/bridge.md` and `cmd/praxo-bridge`: process bridge for toolcall,
  JSON Schema, plugin validation, version, tool listing, run, and event
  streaming, with unit tests.
- Shell and PowerShell bridge wrappers with a CI smoke job, tagged
  `shell/v0.1.0` and `powershell/v0.1.0`.
- `c/`: C11 conformance core with JSON, toolcall, JSON Schema, plugin,
  memory, event, checkpoint, policy, context, middleware, and agent vectors.
  Tagged `c/v0.1.0`; the public API is wire-level.
- `csharp/`: .NET 8 C# core with all eleven vector groups, an API snapshot,
  dependency-free tests, OpenAI-compatible streaming, and a VB.NET sample.
  Tagged `csharp/v0.1.0`.
- `php/`: PHP 8 core with all eleven vector groups, an API snapshot, and
  dependency-free tests. Tagged `php/v0.1.0`.
- `swift/`: Swift wire package for toolcall, JSON Schema, and plugin
  manifests, with XCTest coverage and a macOS CI job. Tagged `swift/v0.1.0`.
- `julia/`: Julia wire package for toolcall, JSON Schema, and plugin
  manifests, with JSON.jl, tests, and a `julia-conformance` CI job. Tagged
  `julia/v0.1.0`.
- `r/`: R wire package with a base-R JSON parser, tests, and an
  `r-conformance` CI job. Tagged `r/v0.1.0`.
- Split per-language parity inventories under `spec/parity/` with a structural
  linter.

### Changed

- Planned language entries no longer display hypothetical release tags.
- Documentation navigation is grouped by Quickstart, Adoption, Comparison,
  Adapters, Event Schema, Security, Compatibility, Plugin Authoring, Language
  SDKs, Releases, and Reference.
- Internal effort, staffing, release-runbook, provenance, and containment
  details moved to the private EE documentation tree.
- Public docs no longer contain internal hostnames, codenames, signing key IDs,
  or non-public contact details.
- The contract advances to `SPEC_VERSION` `0.2.0` with the context and
  middleware vector groups.
- The Python SDK advances to `0.2.0` and declares `SPEC_VERSION` `0.2.0`.
- The Java SDK advances to `0.2.0` with the OpenAI adapter, virtual-thread
  execution, and cancellation, then to `0.2.1` with the API snapshot and
  parity release tooling.

### Fixed

- Privacy tests now scan the repository root and new untracked files instead
  of only the test package directory; example endpoints use public placeholders.
- D compiler CI downloads use a pinned official GitHub release artifact with
  SHA256 verification, avoiding the failing upstream download/GPG-key service.

### Compatibility

- No Go API changes. `spec/` and the new docs are additive.

## [2.5.0] - 2026-10-24

### Added

- `pkg/conformance`: reusable contract checks for VFS backends, memory stores,
  sandbox runners, event sinks, policy hooks, gateways, models, streaming
  models, tools, and retrievers.
- `conformance.Run` executes named checks and reports all failures in one pass.

### Fixed

- `pkg/vfs/localfs` rejects NUL bytes, Windows drive-relative paths, reserved
  device names, alternate data streams, and trailing dots or spaces.

### Changed

- Added event and OpenTelemetry schema compatibility notes.
- Added the plugin trust and SBOM product handoff checklist.
- Added the workspace/session evaluation and offline E2B, Daytona, OpenSandbox,
  and CubeSandbox adapter modules. The adapters remain optional, untagged
  evaluation modules.

### Compatibility

- `pkg/conformance` is a new additive package.
- Existing exported `pkg/...` declarations are unchanged from 2.4.0.

## [2.4.0] - 2026-10-24

### Added

- `examples/quickstart` streams text deltas through `agent.Options.OnDelta` and
  includes a deterministic SSE regression test. Events are written to stderr.
- `examples/ecosystem/mcp` is a separate module that demonstrates MCP resources
  and prompts with an in-memory server.
- `BenchmarkAgentMemoryRecall` measures recall from a deterministic in-memory
  store.

### Changed

- Quickstart, benchmark, ecosystem, and release docs describe the streaming
  path, memory recall scenario, and optional `adapters/<name>/vX.Y.Z` tags.
- CI runs the new MCP example module in the examples and module-security
  matrices.

### Compatibility

- No exported `pkg/...` API changes; `api/2.4.0.txt` is identical to
  `api/2.3.6.txt`.
- Optional adapter versions are unchanged.

## [2.3.6] - 2026-10-24

### Fixed

- `pkg/formatter`: an empty formatter command returns an error instead of
  panicking, `List`/`AllAvailable`/`Detect` no longer expose shared extension
  slices, and `FormatAll` returns filesystem walk errors.

## [2.3.5] - 2026-10-24

### Fixed

- `pkg/scheduler`: disabling a schedule now rejects callbacks that have not
  started and waits for an in-flight dispatch to finish before returning.

## [2.3.4] - 2026-10-24

### Fixed

- `pkg/tool/jsonschema`: reject `nil` for typed schemas, reject fractional
  values for `integer`, apply `enum` to numeric and boolean values, treat
  `pattern` as a regular expression, and count Unicode code points for length.
- The tool schema boundary is documented explicitly: unsupported `$ref`,
  composition, `additionalProperties`, and `format` keywords are ignored, and a
  `minimum` or `maximum` of zero is treated as unset.

### Changed

- HTTP client tests now cover idempotent retries, non-idempotent server errors,
  cancellation during backoff, disabled body bounds, request-header precedence,
  malformed JSON, and base-URL path joins.

## [2.3.3] - 2026-10-24

### Fixed

- Recheck final tool names and reauthorize changed JSON arguments after
  preparation callbacks, before executing the batch. Original denials still
  stop preparation; unchanged calls keep one tool-policy request.
- Release checks stop on every failed Go command, including race and fuzz
  checks, instead of letting later successes mask failures.

### Changed

- Linux race and vulnerability checks now cover all seven independent adapter
  modules, ecosystem SDK recipes, and the published-module consumer.
- Security support, MCP schema-preserving registration, optional supervisor
  boundaries, and Go 1.26.10 guidance are aligned with the delivered modules.
- No exported `pkg/...` API changes; optional adapter tags are unchanged.

## [2.3.2] - 2026-10-23

### Changed

- Provider and security recipes now document schema-preserving MCP registration,
  static egress routes, policy credential handling, event-data hygiene, and
  sandbox and workspace boundaries.

### Fixed

- `adapters/gemini` streaming now consumes only the first candidate, matching
  the non-streaming response behavior.

## [2.3.1] - 2026-10-23

### Added

- `adapters/a2a`: in-process gRPC client/server round-trip test.

### Changed

- `examples/multiagent` uses `SubagentManager.Wait` instead of polling.
- The sandbox recipe accepts both `[]string` and `[]any` command arguments
  without panicking or referencing an out-of-scope variable.
- The docs workflow builds on pull requests with `mkdocs build --strict`.

### Fixed

- `SubagentManager.Wait` returns the terminal snapshot to every concurrent
  waiter, including when the task is pruned concurrently.

## [2.3.0] - 2026-10-23

### Added

- `delegation.SubagentManager.Wait` blocks until a task reaches a terminal
  state and returns its final snapshot.
- `delegation.SubagentManager.Prune` removes terminal tasks older than a
  caller-supplied duration.
- `adapters/multiagent` waits on completion events instead of polling;
  `Supervisor.PollInterval` is retained but ignored. `MaxConcurrency` bounds
  parallel workers in `Run`.
- `adapters/openaicompat`: opt-in `IncludeUsage` requests streamed token usage
  and maps it into `model.Usage`.

### Changed

- `memory.MemoryStore` generates collision-resistant IDs with a per-store
  counter and precomputes search text on `Put`; the zero value is usable.

### Fixed

- `flow.Parallel` now invokes runnables concurrently while preserving output
  order; it returns the first error by index after all calls finish.
- `delegation.SubagentManager` no longer overwrites completed/failed tasks on
  `Cancel`; `Update` is rejected unless the task is running.
- `adapters/mcp`: resource and prompt listings reject repeated pagination
  cursors; multi-page listing is covered by tests.
- `adapters/a2a`: added an in-process HTTP JSON-RPC client/server round-trip
  test.

## [2.2.0] - 2026-10-23

### Added

- `adapters/otel`: optional OpenTelemetry event sink mapping lifecycle events to
  spans.
- `adapters/anthropic`: native Anthropic Messages adapter with tool calls,
  usage, and SSE streaming.
- `adapters/gemini`: native Gemini generateContent adapter with function calls
  and SSE streaming.
- `adapters/harmovela`: HTTP event sink for Harmovela without importing the
  heavier Harmovela Go module.
- `adapters/a2a`: A2A server executor adapter for exposing a PRAXO-CORE agent to
  agent-to-agent clients.
- `adapters/multiagent`: optional parallel supervisor and sequential delegation
  over `pkg/agent/delegation`.
- `adapters/mcp`: resource and prompt listing/reading helpers in addition to the
  tool gateway.
- `examples/multiagent`: asynchronous subagent delegation, aggregation, and
  cancellation example, plus bilingual multi-agent guidance.
- `examples/plugin`: minimal process plugin host with JSON-Lines and end-to-end
  tests, plus a WASM host smoke example.
- `examples/checkpoint`: in-memory checkpoint store and session resume flow.
- `examples/sandbox`: policy-gated command execution with a strict allowlist.
- `examples/ecosystem-sdk`: AEGIVELA policy, LIMENORA tool-gateway, and RHEOVELA
  workflow recipes.
- Adapter index, bilingual multi-agent guidance, and deeper ecosystem docs.

### Security

- `adapters/otel`: exclude `Event.Data` by default; export only fields explicitly
  selected by `AllowedDataKeys`. Published v0.1.0 exports all event data.

### Fixed

- `adapters/mcp`: add `NewTools` to preserve input schemas in model-visible tool
  specifications; tool discovery follows pagination and rejects repeated cursors.

### Changed

- No `pkg/...` API changes; the `1.0.0` API freeze remains in effect.
- CI and release workflows pin Go `1.26.10` for the `crypto/x509` fix in
  GO-2026-6809.

### Modules

Optional adapter modules are versioned independently:
`adapters/mcp/v0.2.0`, `adapters/otel/v0.2.0`, `adapters/anthropic/v0.1.0`,
`adapters/gemini/v0.1.0`, `adapters/harmovela/v0.1.0`, `adapters/a2a/v0.1.0`,
and `adapters/multiagent/v0.1.0`.

## [2.1.0] - 2026-10-22

### Added

- `adapters/openaicompat`: standard-library OpenAI-compatible model adapter with
  tool calls, tool choice, usage accounting, and SSE streaming.
- `adapters/mcp`: optional module mapping MCP tools to `tool.Gateway`.
- `examples/quickstart`: Ollama and OpenAI-compatible quickstart.
- `examples/reference`: workspace agent with confined VFS tools, policy, memory,
  events, and context budget.
- `examples/ecosystem`: callback-based adapter skeletons for AxisVela components.
- `examples/ecosystem-sdk`: real NOETIVELA, Mnemovela, and GNOSIVELA SDK recipes.
- Agent-loop benchmarks and a benchmark CI job.
- Bilingual docs site, adoption guide, recipes, Chinese documentation, and
  deeper ecosystem comparison.

### Changed

- No `pkg/...` API changes. The `2.0.0` exported surface remains frozen.

### Community

- Added `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, issue/PR templates, and GitHub
  Discussions.

## [2.0.0] - 2026-10-18

### Changed

- Module path is now `github.com/axisvela/praxo-core/v2`; all imports use
  `/v2/pkg/...`.
- No functional API changes: capability packages, root aliases, JSON tags, and
  wire contracts are unchanged.

### Migration

- See `docs/project/release/migration-v2.md`.

All notable changes to PRAXO-CORE are documented here.

## [1.7.0] - 2026-10-18

### Added

- `agent.ContextEditingMiddleware`: clear old tool results while preserving
  message pairing.
- `agent.TodoList`, `agent.TodoTool`, and `agent.TodoMiddleware`:
  `write_todos` planning state and prompt injection.

## [1.6.0] - 2026-10-18

### Changed

- Split `pkg/agent` into capability packages: `types`, `context`,
  `delegation`, `evaluation`, `hitl`, `stream`, and `middleware`. The root
  package keeps `Agent`, `Options`, `New`, `Run`, and compatibility aliases.

### Added

- `checkpoint.Allowlist`: explicit type registration for persisted payloads
  with `Envelope` and `ErrTypeNotAllowed`.
- `agent.StreamKind`, `agent.StreamPart`, and `Options.OnStream`: typed
  projections for values, updates, messages, tasks, debug, and checkpoints.
  Stream errors abort the run.
- Session-level resume is characterized by `Session.Messages`; durable
  checkpoint storage remains product-owned.

## [1.5.0] - 2026-10-18

### Added

- `agent.InterruptAction`, `agent.InterruptDecision`, and
  `Options.OnInterruptDecision`: approve/edit/reject/respond decisions for
  tool-call interrupts. `OnInterrupt` remains supported for boolean approvals.
- `ErrInterruptDecisionInvalid` for unsupported or incomplete decisions.

## [1.4.0] - 2026-10-18

### Added

- `agent.StructuredOutput`: provider/tool/auto JSON-schema binding with
  validation, optional repair, and a virtual structured-output tool.
- `agent.ToolSelector`, `agent.ToolSelectionMiddleware`, and
  `agent.ModelToolSelector`: per-run tool narrowing with a model-backed
  selector.
- `agent.PIIRule`, `agent.PIIRedactor`, `agent.PIIMiddleware`, and
  `DefaultPIIRules`: model-request and tool-result redaction.
- `agent.FallbackModel`: model middleware that retries a failed primary call on
  a fallback model.
- `agent.CallLimitMiddleware` with `ErrModelCallLimit`/`ErrToolCallLimit`:
  per-run model/tool call budgets.
- `tool.Retry` and `tool.RetryPolicy`: retry middleware for tool invocations.
- `Options` wiring for structured output, fallback model, tool selector, PII
  redactor, call limits, and tool retry.

## [1.3.0] - 2026-10-18

### Added

- `model.ProviderProfile` and `model.ProfileRegistry`: provider/model
  capability profiles with longest-prefix resolution.
- `agent.Rubric`, `agent.Evaluator`, and `agent.RubricMiddleware`: final-output
  rubric evaluation with fail-closed scoring.
- `sandbox.Interpreter` and `sandbox.InterpreterFunc`: optional in-process
  script interpreter seam for products that supply a runtime.

## [1.2.0] - 2026-10-18

### Added

- `pkg/vfs`: virtual filesystem backend contract, entries, matches, and
  optional execution capability.
- `pkg/vfs/localfs`: confined local-directory backend with symlink, traversal,
  and sibling-prefix rejection.
- `pkg/vfs/vfstools`: `fs.list`, `fs.read`, `fs.write`, `fs.edit`, `fs.delete`,
  `fs.glob`, `fs.grep`, and optional `fs.execute` tool adapters.
- `agent.SubagentManager`: asynchronous subagent lifecycle with launch, check,
  update, cancel, and list, plus isolated and fork modes.

## [1.1.0] - 2026-10-18

### Added

- `agent.ContextCompactor` and `agent.ModelSummarizer`: model-based
  summarization of older context before the deterministic budget pass.
- `agent.Offloader` / `agent.OffloadFunc`: replace oversized tool results with
  caller-owned offload placeholders; `OnOffload` reports the replacement.
- `agent.LoadAgentsMD` and `Options.MemoryFiles`: always-loaded `AGENTS.md`
  context, bounded by `MaxAgentsMDBytes`.
- `model.CacheHint` and `Options.PromptCache`: provider-neutral prompt-cache
  hook for stable prefixes.

## [1.0.0] - 2026-10-18

### Changed

- Exported API frozen; see `docs/project/status/api-stability.md`.
- Removed the deprecated `pkg/output`, `pkg/format`, and `pkg/tool/schema`
  aliases. Use `pkg/toolcall`, `pkg/formatter`, and `pkg/tool/jsonschema`.
- API snapshot `api/1.0.0.txt`; the diff from `0.16.0` is alias removal only.

### Fixed

- Scheduler callback now updates schedule state under the engine lock and
  dispatches a snapshot, removing the cron data race.
- Process limit tests skip platforms where RLIMIT_AS/RLIMIT_NPROC are not
  reliable against the Go test-binary fixture; Windows Job Object coverage
  remains.

## [0.16.0] - 2026-10-18

### Added

- Fuzz seeds for the manifest, tool-call, JSON Schema, and path parsers.
- CI matrix (Linux/Windows/macOS), race, fuzz, staticcheck, and govulncheck
  jobs.
- `examples/integrator`: a self-contained external-integrator wiring example.
- API snapshot/diff scripts, release-check gate, SBOM/checksums scripts, and a
  tag-triggered release workflow.
- `docs/guides/plugins.md`: Manifest v1, process/WASM protocol, TCK usage.

### Changed

- Canonical package paths are now `pkg/toolcall` (was `pkg/output`),
  `pkg/formatter` (was `pkg/format`), and `pkg/tool/jsonschema` (was
  `pkg/tool/schema`). The old paths remain as deprecated aliases through the
  `0.16` line and are removed in `1.0.0`; migration is tracked in
  `docs/project/status/api-stability.md`.
- `toolcall.ToolCall` documents `Operation`, `Resource`, `Risk`, `Reason`, and
  `IdempotencyKey` as optional product governance metadata; the parser does not
  interpret or validate them.
- `pkg/httpclient` bounds response bodies by default (`DefaultMaxBodyBytes`,
  32 MiB), with `Config.MaxBodyBytes` and `ErrBodyTooLarge` for callers.

## [0.15.0] - 2026-10-18

### Added

- `pkg/plugin/host/process` and `pkg/plugin/host/wasm`: process and WASM
  plugin hosts with platform resource supervisors, wire envelopes, and
  conformance tests. PRAXOVELA re-exports them as thin aliases.
- `pkg/plugin/bridge`: generic `plugin.Host` adapters for `tool.Tool`,
  `model.Model`, `policy.Hook`, `memory.Store`, and `sandbox.Sandbox`, with an
  injectable codec and configurable contract methods.
- Process host `Config.TokenEnvVar` for products that need a non-default
  channel-token environment variable; the v1 default remains
  `PRAXOVELA_PLUGIN_TOKEN`.
- `pkg/plugin/tck`: contract-level conformance kit for lifecycle, guarded
  registry, and host framing, timeout, cancellation, capability denial, and
  the not-active gate. Trust, materialization, evidence, and rolling-update
  conformance stay in PRAXOVELA.
- `pkg/plugin` Manifest v1: strict parsing and validation for schema version,
  reverse-DNS identity, semver, contract kind, entrypoint, isolation, protocol,
  capabilities, permissions, limits, health, signature, and SBOM, with signed
  and explicit unsigned trust profiles.
- `pkg/policy`: deny-by-default path containment checker (`PathChecker`) with
  read/write/readwrite grants, symlink resolution, traversal and sibling-prefix
  rejection, and Windows case-insensitive comparison.
- `pkg/agent`: `ContextBudget` prompt compaction with keep-recent turns,
  tool-call/result pairing, a deterministic token estimate, an
  `OnCompaction` hook, and fail-closed `ErrContextBudget` when the system
  prompt alone cannot fit.

### Changed

- `wazero` and `golang.org/x/sys` are direct framework dependencies for the
  WASM host and platform supervisors.

## [0.14.0] - 2026-10-18

### Added

- `pkg/plugin`: contract kinds, host boundary, lifecycle FSM, guarded adapter
  registry, per-plugin scope, resource limits, and telemetry events.
  PRAXOVELA aliases it; materialization, update, evidence, and binding stay
  product-side.

## [0.13.0] - 2026-10-18

### Added

- `pkg/httpclient` shared retry-capable HTTP transport with auth, tracing,
  idempotency-aware retries, and response decoding. PRAXOVELA adapters alias it.

## [0.12.0] - 2026-10-18

### Added

- `agent.Middleware` with before/after run, model, and tool hooks. Middleware
  may rewrite requests or skip execution with a canned result. Named entries
  replace earlier entries in place.

## [0.11.0] - 2026-10-18

### Added

- `Profile` bundles reusable defaults; explicit `Options` values win.
- `ModelMiddleware` wraps model calls in order.

## [0.10.0] - 2026-10-18

### Added

- `SkillProvider` and `Agent.Skills` for on-demand knowledge injection.
- `model.ResponseFormat` and `Agent.ResponseFormat` for structured output.
- `Agent.InterruptOn`/`OnInterrupt` for human approval before tool calls.
- `RunContext`, `RunWithContext`, `WithRunContext`, and `RunContextFrom` for
  per-run values.
- `agent.SessionStore` as the portable session persistence contract.

## [0.9.0] - 2026-10-18

### Added

- `New(Options)` constructor bundling model, prompt, tools, memory, policy,
  budgets, retry, hooks, and streaming.
- `Agent.SystemPrompt` is prepended as a system message.

## [0.8.0] - 2026-10-18

### Added

- `Agent.ToolChoice` and `Agent.AllowedTools` for tool-choice control and
  allowlisting (advertised and enforced).
- `Agent.MaxTokens` token budget with `ErrMaxTokens`.
- `Agent.Recall`/`RecallLimit` to inject matching memory records, plus
  `Hooks.OnMemoryRead` and `Hooks.OnMemoryWrite`.

## [0.7.0] - 2026-10-18

### Added

- `Agent.MaxParallelTools` runs tool calls from one model response
  concurrently while preserving message order.
- Tool panics are converted into errors instead of crashing the process.

## [0.6.0] - 2026-10-18

### Added

- `model.StreamingModel` for callback-based text streaming; set
  `Agent.OnDelta` to receive fragments.
- `Agent.Retry` (`RetryPolicy`) with attempt budget, backoff, and an optional
  retry predicate.
- `Agent.Hooks` lifecycle callbacks for run, step, model, tool, completion, and
  failure events.

### Fixed

- `Agent.Run` no longer mutates `MaxSteps` when it applies the default, making
  a shared agent safe for concurrent runs.

## [0.5.0] - 2026-10-18

### Added

- Extracted durable checkpoint snapshot types and the `Store` contract into
  `pkg/checkpoint`; PRAXOVELA keeps only the effect-ledger cursor builder.

## [0.4.0] - 2026-10-18

### Added

- Extracted the agent lifecycle `Status` state machine and tenant default into
  `pkg/agent`; PRAXOVELA now aliases the framework status contract.

## [0.3.0] - 2026-10-18

### Added

- Extracted PRAXOVELA's code formatter registry into `pkg/format`; PRAXOVELA
  now aliases the framework package.
- Added tool specs, middleware, and ordered wrapping.
- Added multi-sink and filter event sinks.
- Added an in-memory memory store and context assembler.
- Added the chat `Provider`/`ModelRouter` contract and `EchoProvider` from
  PRAXOVELA; PRAXOVELA's model contract package now aliases it.
- Added adapter bridges: `ChatModel`, tool `Gateway`, remote memory `Backend`,
  event `Publisher`, `policy.FuncHook`, and `sandbox.FuncSandbox`.

## [0.2.0] - 2026-10-18

### Added

- Extracted the scheduler engine from PRAXOVELA into `pkg/scheduler` with
  provenance recorded. PRAXOVELA now imports the framework scheduler and keeps
  only a thin product alias.
- Extracted tool-call parsing into `pkg/output` and JSON Schema validation into
  `pkg/tool/schema`. PRAXOVELA now aliases both framework packages.
- Added `pkg/flow` Runnable/Chain/Parallel composition.
- Added `pkg/prompt` template and chat-template interpolation.
- Added `pkg/retriever` Document/Retriever contracts.

### Changed

- Module path is `github.com/axisvela/praxo-core` (no major suffix while 0.x).

## [0.1.0] - 2026-10-18

### Added

- MIT-licensed framework baseline.
- Model, tool, memory, event, scheduler, policy, sandbox, and agent primitives.
- Minimal governed agent loop with tool calls, event emission, and policy hooks.
- Echo example and framework documentation.
