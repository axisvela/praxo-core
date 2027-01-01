# R Framework Release Notes

## Unreleased

## 0.28.1 - 2027-01-01

Source tag `r/v0.28.1`.

- Load the installed `praxocore` package when `tests/spec05_lifecycle.R` runs inside `R CMD check`, while retaining source-tree loading for direct repository test runs.

## 0.28.0 - 2026-12-31

Source tag `r/v0.28.0`.

- Add native SPEC 0.5.0 ExecutionCorrelation profile functions
  (`correlation_validate*`, `correlation_project*`,
  `correlation_start_run`, `correlation_start_action`,
  `correlation_start_attempt`, `correlation_authorize_retry`,
  `correlation_resume_run`, `correlation_add_causal_link`,
  `correlation_add_domain_ref`, `correlation_resolve_context`,
  `correlation_project`): snapshot/ref/causal validation and untrusted
  handling; strict W3C traceparent/tracestate validation and observation
  codecs; bounded envelope/worker/MCP `_meta` codecs and worker/MCP adoption;
  product mappings for NOMIVELA, EIDOVELA, SYMBIVELA, RHEOVELA, AEGIVELA,
  Harmovela, ONTOVELA, and Kelivela; `AGENT_CORRELATION_INVALID` and
  `AGENT_CORRELATION_CONFLICT` errors.
- Add native R tests consuming all 56 SPEC 0.5.0 hand vectors and 24
  `cor.json` scenarios (`tests/spec05_correlation.R`). New top-level exports
  are recorded in `api/0.5.0-pending.txt` for the next version bump; the
  published `api/0.27.0.txt` snapshot and runtime `SPEC_VERSION` `0.4.0`
  remain unchanged.

## 0.27.0 - 2026-12-28

Source tag `r/v0.27.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and strictly validate policy decisions before tool effects.
- Defer governed cancellation settlement until runner exit; preserve the native
  serial execution boundary rather than implying remote-stop confirmation.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.26.2 - 2026-12-27

Source tag `r/v0.26.2`.

- Handle absent repository `spec/contract-0.4.0` fixtures in `tests/spec04.R` by printing a skip notice and exiting with status 0 (matching `portable_config.R`), while still failing fast when `PRAXO_SPEC_ROOT` is explicitly set to an invalid directory; fixes r-universe binary `R CMD check` failures outside a monorepo checkout (`r/v0.26.1` tag remains immutable).

## 0.26.1 - 2026-12-26

Source tag `r/v0.26.1`.

- Fix `R CMD check` execution of `tests/spec04.R`: load the installed `praxocore` package when source `R/` files are absent, resolve active `spec/contract-0.4.0` fixtures from the enclosing checkout when `PRAXO_SPEC_ROOT` is unset, and source helper suites from `tests/spec04/` so `R CMD check` does not execute sourced helpers as standalone scripts (`r/v0.26.0` tag left immutable).

## 0.26.0 - 2026-12-25

Source tag `r/v0.26.0`.

- Source version `0.26.0` with public `SPEC_VERSION` `0.4.0`; source tag
  `r/v0.26.0` was subsequently created on 2026-12-26 and pushed (the original
  staging change itself performed no registry upload or publication).
- Governance runs through `candidate_options`, `candidate_runner`, and
  `candidate_run`. Approval receives a private deep snapshot and approval-only
  mutations execute the original once. Explicit HITL edits are reauthorized;
  final tool names, arguments, history, and result IDs stay consistent. Policy
  backend failures fail closed.
- Add native `config04_load`: bounded strict parsing, host bindings, mandatory
  capability checks, frozen declared tool identities, extension planning, owned
  lease rollback in reverse order, borrowed-resource preservation, and pinned
  runs with idempotent `release`.
- Add `governed_delegation` and `delegation04_submit`: opaque trusted parents,
  inherited policy chains, narrowed scopes, immutable depth, shared explicit
  budgets, reservations, cumulative admission, cancellation, and a bounded
  single-thread event-loop queue running real Agents.
- Migration: pass exact `contractVersion: "0.4.0"` to `config04_load` and
  explicitly compose governed delegation. `portable_load` remains restricted to
  `0.3.0`; no legacy ungoverned `SubagentManager` public symbol is exposed, the
  synchronous `subagent_run` helper seam remains as documented, and governed
  delegation is available through `governed_delegation` and
  `delegation04_submit`. Historical `candidate_target_spec_version` stays
  `0.3.0`, while `spec_version()` and `candidate_released_spec_version` report
  the released `0.4.0` binding.
- Intentional changes: present optional MCP identity/capability mismatches reject;
  only absent optional bindings skip. Nested non-finite numbers reject, MCP IDs
  follow the schema grammar, and delegation requires all three integer budgets
  and trusted immutable parent-derived depth.
- Evidence: 11 common governance vectors, 40 manifests, 8 configuration cases,
  17 delegation traces, 12 real Agent/queue scenarios, framed MCP lifecycle,
  simultaneous loopback admission, and an isolated installed R archive with
  omission negative control. Windows R 4.6.1 verified; Linux/macOS unverified.
  MCP remains a caller-supplied JSON-lines loopback transport seam, not a native
  stdio/socket HTTP implementation. Started calls are never refunded; cancellation
  does not claim remote rollback.

## 0.25.0 - 2026-12-23

Source tag `r/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.24.1 - 2026-12-22

Source tag `r/v0.24.1`.

- Skip the out-of-band default HTTP fixture driver when `R CMD check` runs package tests without a fixture URL.

## 0.24.0 - 2026-12-22

Source tag `r/v0.24.0`.

- Ignore user curl startup configuration and quote curl arguments in the default HTTP transports.
- Bound the default KELIVELA curl transport with connect and total timeouts and preserve repeated request headers.

## 0.23.0 - 2026-12-21

Source tag `r/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `r/v0.22.0`.

- Add execution deadlines, bounded outcome ledgers, and local secondary-error retention for agent runs.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile and reject
  unsupported syntax, pathological backtracking structures, and malformed
  schema shapes consistently with the shared subset.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally from the default `curl` pipe instead of waiting for the full
  response body.

## 0.21.0 - 2026-12-20

Source tag `r/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `r/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.19.0 - 2026-12-18

Source tag `r/v0.19.0`.

- Reject non-finite JSON, bound tool indices/MCP pagination and curl responses, and apply configured curl timeouts.

## 0.18.0 - 2026-12-13

Source tag `r/v0.18.0`.

- Tighten the governed candidate path: a retained `candidate_runner` snapshots
  Policy presence and tool scope at assembly so later source mutations cannot
  remove Policy or widen scope. `require_policy` and `require_tool_scope`
  continue to override the corresponding opt-outs, and an assembly-time
  all-tools registration snapshot stays fixed. No API or snapshot change.
- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect. File entry
  points bound reads before parsing. No stable API or active wire contract change.

## 0.17.0 - 2026-12-12

Source tag `r/v0.17.0`; r-universe publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.16.0 - 2026-12-08

Source tag `r/v0.16.0`; r-universe publication pending in the release run.

- Add the AI-native Retail Demand and Pricing Review reference application:
  tenant-scoped sales and inventory reads, deterministic demand fit, review-only
  pricing draft, separate reviewer approval, and denied price/order effects.
- Present the package as the Native R Framework for PRAXO-CORE in the
  description, README, registry introduction, and language documentation.
- Reorder the registry page so installation and quickstart come first, collapse
  adapter details, move project layout into Development, and expose reference
  applications before the tutorial catalog.
- No API, wire, specification, provider, or effect-model change. The released
  API snapshot is `api/0.16.0.txt`; the candidate snapshot is
  `api/candidate-0.16.0.txt`.

## 0.15.0 - 2026-12-06

Source tag `r/v0.15.0`; r-universe publication pending. Releases the execution
contract bound to `SPEC_VERSION` 0.3.0.

- Release the execution contract 0.3.0 governance path. `candidate_options`,
  `candidate_run`, and `candidate_runner` are the governed entry points;
  `agent_run` remains the permissive compatibility path. `candidate_version`,
  `candidate_target_spec_version`, and `candidate_released_spec_version` report
  the coherent 0.15.0 / 0.3.0 metadata.
- `candidate_options` adds independent `allow_no_policy` and `allow_all_tools`
  opt-outs, explicit empty scope, `model_middleware`, and `on_tool_result`.
  `candidate_all_registered_tools` snapshots registry names at assembly time.
- Rewrite recorded assistant tool calls and tool-result ids to the final
  authorized name/id/arguments after middleware replacement, HITL edit, and HITL
  respond; the original proposal is not mutated.
- Compose the declared `model_middleware` ordering around one base model call for
  both streaming and non-streaming runs.
- Observe every started batch outcome through `on_tool_result` after an earlier
  failure while keeping the first error primary.
- Keep cancellation and terminal commit ordered: pre-commit cancellation yields a
  single `run.failed`, and a committed completion is not overwritten.
- Preserve the first primary error across cleanup and reporting failures, and
  report a failed `run.completed` delivery as `SINK_DELIVERY_FAILED` without an
  opposite `run.failed` or rollback.
- Add ERR-03 effect certainty (`committed`, `no-effect`, `unknown`) independent
  of reason codes, with retry gated on verified effects and explicit retry
  safety, and OBS-01 bounded metric labels limited to
  `code`/`category`/`operation`.
- Candidate errors retain native causes locally and provide a finite boundary
  classifier plus an allowlisted `code`/`category`/`operation` projection used
  for `run.failed` events.
- `agent_run` gains additive default-null `model_middleware` and
  `on_tool_result` seams; default permissive behavior, limits, approvals, and
  error identities are unchanged.
- The released API snapshot `api/0.15.0.txt` includes the former candidate
  symbols and is verified by the default `api-snapshot.R --check`;
  `api/candidate-0.15.0.txt` remains coherent at the same version.
- Add the isolated packaged consumer `tests/package_consumer.R`, which installs
  into a temporary library and runs allow plus Policy-deny governance from the
  installed namespace.
- See `CANDIDATE.md` for scope, supported boundaries, and remaining gaps.

## 0.14.0 - 2026-12-03

Source tag `r/v0.14.0`; r-universe publication pending.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, base-R
  base64 helpers, and open/attach/close lifecycle handling.

## 0.13.0 - 2026-11-30

Source tag `r/v0.13.0`; r-universe publication pending.

- Authorize `model.generate` before each step, tighten JSON literal parsing, and
  bound curl transports with connect and total timeouts.

## 0.12.0 - 2026-11-26

Source tag `r/v0.12.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.2 - 2026-11-18

Source tag `r/v0.11.0`.

Source tag `r/v0.10.2`; r-universe rebuild follows the source push.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.10.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.10.0 - 2026-11-14

Source tag `r/v0.10.0`; r-universe publication is pending.

### Added

- `agent_run(require_policy = TRUE)` rejects a run without a policy hook.
- `agent_run(require_tool_scope = TRUE)` rejects a run with an empty
  `allowed_tools` vector.
- Both guards are opt-in and default to `FALSE`.
- `agent_run` accepts `session` or `messages` for multi-turn history and returns
  the updated `messages` in its result.
- Consumer starter (`language/go/examples/consumer`) and OpenAI-compatible live-model
  example (`language/go/examples/live-model`).

## 0.9.0 - 2026-11-13

Source tag `r/v0.9.0`.

### Added

- Document retriever seam (`document`, `func_retriever`, `retriever_retrieve`).
- Synchronous subagent seam (`subagent_request`, `subagent_result`,
  `subagent_run`); asynchronous lifecycle management remains outside this
  package.

## 0.8.0 - 2026-11-13

Source tag `r/v0.8.0`.

### Added

- OpenTelemetry event sink (`otel_sink`) over a caller-supplied OTLP/HTTP
  transport, with deterministic trace/span identifiers, default event-data
  exclusion, and an explicit data-key allowlist.

## 0.11.0 - 2026-11-20

### Added

- Native Anthropic Messages and Gemini generateContent model adapters.

## 0.6.1 - 2026-11-10

Source release tag `r/v0.6.1`.

### Fixed

- `tests/mcp_tests.R` loads the installed package or repository sources when
  run directly by `R CMD check`.
- API snapshot `api/0.6.1.txt`.

## 0.6.0 - 2026-11-10

Source release tag `r/v0.6.0` failed `R CMD check` before publication.
Superseded by `0.6.1`.

### Added

- OpenAI-compatible model adapter with an injectable transport.
- Harmovela HTTP event sink with an injectable transport.
- Native stdio MCP client, tool adapters, and registry helper.
- API snapshot `api/0.6.0.txt`.

### Changed

- MCP default client version is `0.6.0`.

## 0.5.0 - 2026-11-02

Source release tag `r/v0.5.0`.

### Added

- `interrupt`, `interrupt_decision`, and `interrupt_*` action helpers.
- `agent_run` accepts `interrupt_on`, `on_interrupt_decision`, and
  `on_interrupt`. Interrupted calls emit `tool.interrupt`, edited arguments are
  reauthorized, and reject/respond follow the Core contract.
- API snapshot `api/0.5.0.txt`.

## 0.4.0 - 2026-11-01

Source release tag `r/v0.4.0`.

### Added

- `max_parallel_tools` for bounded parallel tool execution.
- Unix uses `parallel::mclapply`; Windows uses a PSOCK cluster.
- Parallel results preserve original tool order.
- API snapshot `api/0.4.0.txt`.

### Compatibility

- New argument is optional and does not change existing calls.
- Windows parallel execution requires a working PSOCK cluster; timing
  characteristics differ from Unix.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.0 - 2026-11-01

Source release tag `r/v0.3.0`.

### Added

- Policy hooks and middleware in the agent loop.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- Cooperative cancellation checks during model and tool work.
- Streaming model callbacks through `agent_run`.
- `parse_sse_stream` for OpenAI-compatible SSE streams.
- API snapshot `api/0.3.0.txt`.

### Fixed

- Initial policy denial now precedes middleware and tool effects.
- Unchanged tool calls are authorized once.

### Compatibility

- New arguments are optional and do not change existing calls.
- Parallel tool execution remains unsupported in this release.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## Earlier Releases

See the repository [changelog](../../CHANGELOG.md) for `0.2.x` history.
