# PowerShell Core Release Notes

## Unreleased

- Add lifecycle-v1 observer bridge and optional bounded OTLP lifecycle adapter over the shared C# Core, with strict W3C, privacy, queue and flush tests in the normal suite.

- Add public native SPEC `0.5.0` execution correlation commands wrapping the
  shared C# `Praxo.Core.Correlation` profile for snapshot/ref/causal-link
  validation, transitions, strict W3C trace context, observation, worker/MCP
  envelope propagation and adoption, product mappings, and failure codes.
- Native tests pass all 56 contract correlation vectors and all 24 COR
  scenarios, including `AGENT_CORRELATION_INVALID` and
  `AGENT_CORRELATION_CONFLICT` failure checks.

## 0.22.0 - 2026-12-30

Source tag `powershell/v0.22.0`.

- Remove the legacy ungoverned `New-PraxoSubagentManager` export; use the
  governed 0.4.0 delegation commands with the shared C# request/result/task seam.

## 0.21.0 - 2026-12-28

Source tag `powershell/v0.21.0`.

- Expose read-only execution correlation through the C# shared runtime,
  including alternate entry visibility; this is not an independent agent loop.
- Fail closed on invalid or throwing policy decisions and cover governed
  cancellation lifecycle behavior. Use bounded waits rather than assuming exit.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.20.0 - 2026-12-25

Source tag `powershell/v0.20.0`.

### Added

- Update `SPEC_VERSION` to `0.4.0` over the shared C# Core `0.24.0`.
- Add public native 0.4.0 governance coverage on the existing
  `New-PraxoAgentOptions`/`New-PraxoAgent`/`Invoke-PraxoAgent` path, including
  fail-closed approval callback mutation, final reauthorization, edited HITL
  decisions, history consistency, events, and fail-closed policy errors.
- Add public native portable configuration/MCP entries:
  `New-PraxoConfigBindings`, `Test-PraxoConfigDocument`,
  `Import-PraxoConfigAssembly`, and `Close-PraxoConfigAssembly`, with strict
  parsing, host-bound MCP preflight/lifecycle, frozen tool scope, and schema
  diagnostics over the in-process C# `Config04` runtime.
- Add public native governed-delegation entries:
  `New-PraxoDelegationLimits`, `ConvertFrom-PraxoDelegationLimits`,
  `New-PraxoGovernedDelegation`, `Invoke-PraxoDelegationLaunch`,
  `Invoke-PraxoDelegationCancel`, `Get-PraxoDelegationTask`,
  `Get-PraxoDelegationNode`, `New-PraxoDelegationCall`,
  `Invoke-PraxoDelegationDispatch`, `Invoke-PraxoDelegationRelease`,
  `Get-PraxoDelegationUsage`, and `Close-PraxoGovernedDelegation`, wrapping the
  in-process C# `GovernedDelegation04` runtime with real Agent child runs,
  shared root budgets, inherited policies, frozen scopes, cancellation, and
  concurrent admission.
- Add native tests for 11 common governance vectors (skipping only the Go-only
  `on-tool-call` seam), 40 config manifest cases, 8 configuration scenarios,
  config lifecycle (owned/borrowed resources, preflight rollback, extension
  activation rollback, cleanup timeout, frozen scope, policy denial, MCP
  authority), real MCP client stdio and loopback HTTP framing with process
  reaping and DELETE session cleanup, 17 delegation traces, real Agent delegation
  paths, and concurrent admission, plus an isolated packaged-module consumer
  with omission negative controls.

### Compatibility

- The legacy 0.3.0 portable loader `PortableConfigBridge` remains bound to
  0.3.0 and rejects 0.4.0 documents; the 0.4.0 loader rejects 0.3.0 documents.
- The generic `SubagentManager`/`Invoke-PraxoSubagent` path remains unchanged
  and does not implicitly gain governed delegation.
- Intentional 0.4.0 changes: present optional MCP binding mismatches now reject
  instead of being skipped, nested non-finite numbers reject, delegation
  requires explicit non-negative integer limits and trusted parent depth, and
  MCP IDs follow the schema pattern rather than the extension ID grammar.
- Migration: source version `0.20.0` targets contract `0.4.0`; source tag
  `powershell/v0.20.0` is pushed to origin (tag created 2026-12-26 after the
  source bump). PowerShell Gallery publication is tracked separately (current
  recorded Gallery version is `0.21.0`). Building this source tree requires
  building `Praxo.PowerShell.dll` and keeping it beside `Praxo.Core.dll` in the
  module directory.

## 0.19.0 - 2026-12-23

Source tag `powershell/v0.19.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.18.0 - 2026-12-21

Source tag `powershell/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `powershell/v0.17.0`.

- Expose execution deadline options/helpers, memory outcome ledger and outcome
  record wrappers, and secondary-error inspection over the shared C# Core with
  native regression coverage.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed` through the shared C# Core,
  preserving the cancellation error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema `pattern` profile in
  `Test-PraxoJsonSchema` with structural backtracking guards, rejecting
  unsupported syntax and pathological quantifier or nesting structures.
- Preserve scalar `JsonNode` values from `ConvertFrom-PraxoJson` and add native
  regression coverage for JSON Schema shape edges, including zero bounds, bare
  enum numeric equality, and Unicode code-point length.

## 0.16.0 - 2026-12-20

Source tag `powershell/v0.16.0`.

## 0.15.0 - 2026-12-19

Source tag `powershell/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.14.0 - 2026-12-18

Source tag `powershell/v0.14.0`.

- Bound and restrict the default Kelivela HTTP transport and align shared-runtime redaction helpers with the C# Core.

## 0.13.0 - 2026-12-14

Source tag `powershell/v0.13.0`; published to PowerShell Gallery after approval.

### Added

- Add the portable-configuration adapter pilot to the shared C# Core wrapper.
- Keep explicit tool scopes and governed policy defaults from the shared Core.

## 0.12.0 - 2026-12-07

Source tag `powershell/v0.12.0`; published to PowerShell Gallery. A follow-up
dispatch verified that the published payload matches the validated artifact.

### Added

- Bind the wrapper to `SPEC_VERSION` 0.3.0 through the shared C# Core.
- `New-PraxoAgentOptions -Governed` constructs the C# governed options surface;
  the default remains the legacy permissive options object for compatibility.
- `New-PraxoToolScope` creates `None`, `Named`, and `AllRegistered` tool scopes
  for governed options.
- `Get-PraxoErrorClass` exposes the C# `ErrorClassifier` projection as
  `{Code, Category, Operation}`.
- Named tests for GOV-01..05, EXEC-01..06, ERR-03, and OBS-01 where the shared
  C# Core can exercise them.

### Compatibility

- The default `New-PraxoAgentOptions -Model` remains the legacy permissive
  constructor, so existing callers keep the 0.2.0 behavior. Use `-Governed` for
  the 0.3.0 defaults: a Policy is required unless `AllowNoPolicy` is set, and an
  explicit `Scope` is required.
- The C# Core raises `InvalidOperationException` for missing governed controls
  rather than the `AGENT_POLICY_REQUIRED` and `AGENT_TOOL_SCOPE_REQUIRED`
  sentinels. The wrapper surfaces the rejection but not those exact codes.
- No wire change beyond the shared C# Core contract.

## 0.11.3 - 2026-12-04

Source tag `powershell/v0.11.3`.

- Republish the KELIVELA sandbox module after the `0.11.0` release and the
  attempted `0.11.1`/`0.11.2` checks reported a payload mismatch. `0.11.1` and
  `0.11.2` are not claimed as published.
- Fix the registry content check to compare remote module payloads only when the
  remote `.nuspec` version matches the requested release. No API change beyond
  the adapter already documented for `0.11.0`.

## 0.11.0 - 2026-12-03

Source tag `powershell/v0.11.0`.

- Add the KELIVELA sandbox adapter with `fs.read`, `fs.write`, `fs.list`,
  `fs.delete`, and `fs.execute`, a caller-supplied transport, open/attach/close
  lifecycle handling, and C# `FuncTool` integration.

## 0.10.0 - 2026-11-30

Source tag `powershell/v0.10.0`.

- Fix delegation adapter behavior on the shared C# runtime.

## 0.9.1 - 2026-11-27

Source tag `powershell/v0.9.1`.

### Changed

- Add explicit example, scenario-tutorial, and reference-application lists to
  the PowerShell Gallery description. No public API or wire change.

## 0.9.0 - 2026-11-26

Source tag `powershell/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.1 - 2026-11-21

Source tag `powershell/v0.8.1`.

### Changed

- Expanded the PowerShell Gallery module description and README with Features
  and Limits. No public API or wire change.

## 0.8.0 - 2026-11-20

Source tag `powershell/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.2 - 2026-11-18

Source tag `powershell/v0.7.2`; PowerShell Gallery publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.7.1 - 2026-11-17

Source tag `powershell/v0.7.1`.

### Changed

- Expanded the PowerShell Gallery description with the project introduction,
  install command, starter, examples, and documentation links.
- Added Gallery release notes.

### Fixed

- `Get-PraxoCoreInfo` falls back to the packaged module manifest for the module
  version and `SPEC_VERSION` when the source `VERSION` and `spec/SPEC_VERSION`
  files are not present in an installed module.

## 0.7.0 - 2026-11-15

Source tag `powershell/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.



## 0.6.1 - 2026-11-15

### Added

- Human-in-the-loop wrappers over the inherited C# interrupt support:
  `New-PraxoInterruptDecision`, `New-PraxoInterruptHandler`,
  `New-PraxoInterruptApproval`, and `Add-PraxoInterruptTool`.
- Tests and an example for approve, edit reauthorization denial, reject,
  respond, unhandled, and invalid decisions.

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.6.0 - 2026-11-15

Source tag `powershell/v0.6.0`.

### Added

- Tests and documentation for the inherited C# safe-default guards exposed
  through `New-PraxoAgentOptions`: setting `RequirePolicy` rejects agent
  construction without a policy hook, and `RequireToolScope` rejects an empty
  `AllowedTools` list. Both default to `false`; the C# Core owns the behavior.

## 0.5.3 - 2026-11-13

Source tag `powershell/v0.5.3`.

### Added

- OpenTelemetry wrappers over the C# sink: `New-PraxoOtelSinkOptions`,
  `New-PraxoOtelSink`, and `Send-PraxoOtelEvent`.
- Retriever wrappers over the C# document/retriever seam: `New-PraxoDocument`,
  `New-PraxoFuncRetriever`, and `Invoke-PraxoRetrieve`.
- Synchronous subagent delegation over the C# manager: `New-PraxoFuncSubagentRunner`,
  `New-PraxoSubagentRequest`, `New-PraxoSubagentManager`, and
  `Invoke-PraxoSubagent`.

## 0.4.2 - 2026-11-12

Source tag `powershell/v0.4.2`.

### Fixed

- Keep the release test focused on transport construction and HTTPS
  enforcement; end-to-end MCP behavior remains covered by the C# Core tests.

## 0.4.1 - 2026-11-12

Source tag `powershell/v0.4.1`.

### Fixed

- Update the wrapper version assertion for the MCP-enabled release.

## 0.4.0 - 2026-11-12

Source tag `powershell/v0.4.0`.

### Added

- `New-PraxoMcpServerOptions`, `New-PraxoMcpStdioTransport`,
  `New-PraxoMcpHttpOptions`, `New-PraxoMcpHttpTransport`, `Connect-PraxoMcp`,
  `Get-PraxoMcpTools`, `Invoke-PraxoMcpTool`, and `Close-PraxoMcp` wrappers
  over the C# MCP client.
