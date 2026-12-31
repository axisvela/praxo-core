# Ruby Core Release Notes

## Unreleased

- Add optional lifecycle-v1 Core observation for runs, policy decisions, model
  actions/attempts and tool actions/attempts, including retries and parallel
  worker identity without importing telemetry into Core.
- Add `Adapters::OtelLifecycle`, strict `OtelW3CPropagator` and bounded legacy
  projection deduplication. Export is explicit through `flush`, with a bounded
  queue, default data/identifier omission and bounded outcome/metric labels.
- Verify lifecycle behavior in the normal suite and isolated built-gem consumer,
  including a local OTLP HTTP receiver; no external collector is claimed.
- Explicitly refuse HTTP redirects in the bounded HTTP response helper before
  reading bodies, keeping redirect targets unfollowed for providers and sinks.

## 0.27.0 - 2026-12-30

Source tag `ruby/v0.27.0`.

- Remove the legacy ungoverned `Delegation::SubagentManager` symbols under the
  named 2026-12-30 compatibility exception and migrate to `Praxo::Contract04`
  governed delegation. Shared `Praxo::Delegation::SubagentRequest`,
  `SubagentResult`, and `SubagentTask` DTOs remain public.

## 0.26.0 - 2026-12-28

Source tag `ruby/v0.26.0`.

- Add read-only execution correlation and reject malformed policy decisions.
- Align legacy and governed delegation cancellation with runner settlement;
  suppress late canceled results and use bounded waits and close.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.25.0 - 2026-12-25

Source tag `ruby/v0.25.0`.

- Raise `SPEC_VERSION` to `0.4.0`.
- Add public native 0.4.0 governance with all 11 common `v1.json` vectors on the real Agent path.
- Add public native 0.4.0 portable configuration and host-bound MCP validation, preflight and lifecycle support (`Praxo::Contract04`).
- Add public native 0.4.0 governed delegation with root-owned budgets, inherited policies, frozen scopes and concurrency/cancellation support (`Praxo::Contract04`).
- Add packaged-gem consumer acceptance covering the 0.4.0 contract.

## 0.24.0 - 2026-12-23

Source tag `ruby/v0.24.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.23.0 - 2026-12-22

Source tag `ruby/v0.23.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success, map transport timeouts to `MCP_TIMEOUT`, and bound open/read/write timeouts; add loopback tests for redirect refusal, empty non-2xx and timeout handling.
- Apply open/read/write timeouts to default Net::HTTP clients for model providers, Harmovela and OpenTelemetry sinks.
- Map Harmovela and OpenTelemetry default transport timeouts and transport failures to `HARMOVELA_HTTP`/`OTEL_HTTP`; add loopback redirect and timeout fixtures.
- Map OpenAI-compatible, Anthropic and Gemini default HTTP timeouts and transport failures to `PROVIDER_HTTP`; cover with loopback stalled-response fixtures.

## 0.22.0 - 2026-12-21

Source tag `ruby/v0.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.21.0 - 2026-12-21

Source tag `ruby/v0.21.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed` and preserve cancellation when
  stream delivery fails.
- Add run-scoped execution deadlines (`deadline` seconds) with monotonic context
  helpers, terminal outcome ledgers (`outcome_ledger`,
  `MemoryOutcomeLedger`), and retained local secondary errors on primary errors
  and results.

## 0.20.0 - 2026-12-20

Source tag `ruby/v0.20.0`.

## 0.19.0 - 2026-12-19

Source tag `ruby/v0.19.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.18.0 - 2026-12-18

Source tag `ruby/v0.18.0`.

- Isolate plugin environments/process groups, stream and bound provider/MCP/event-sink responses, and align PII redaction helpers.

## 0.17.0 - 2026-12-13

Source tag `ruby/v0.17.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.16.0 - 2026-12-12

Source tag `ruby/v0.16.0`; RubyGems publication follows the release workflow.

- Add an internal experimental portable-configuration loader under
  `lib/praxo/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.15.0 - 2026-12-08

Source tag `ruby/v0.15.0`; RubyGems publication follows the release workflow.

- Refresh the Ruby release documentation and align it with the current
  execution-contract 0.3.0 source.
- Keep the native candidate path, adapters, API snapshot, reference applications,
  and legacy `Praxo::Agent` compatibility unchanged.
- The released API snapshot is `api/0.15.0.txt`; the candidate snapshot is
  `api/candidate-0.15.0.txt`.
- This is a minor source release, not a 1.0 or maturity promotion.

## 0.14.0 - 2026-12-06

Source tag `ruby/v0.14.0`; RubyGems publication follows. This release promotes
the execution-contract 0.3.0 candidate to the released API and binds the Ruby
Core to `SPEC_VERSION` `0.3.0` (0.13.0 was bound to `0.2.0`).

### Released Governance Path

```ruby
require 'praxo/candidate'

options = Praxo::Candidate::Options.new(Praxo::Agent::StaticModel.new('hello'))
options.policy = ->(_action) { Praxo::Models::Decision.new(allowed: true) }
options.allowed_tools = []
runner = Praxo::Candidate::Runner.new(options)
result = runner.run(Praxo::Models.session(id: 'example'), 'hello')
```

`require 'praxo'`, `Praxo::Agent::AgentOptions`, `Praxo::Agent::Runner`, and
`Praxo::Agent.run_agent` remain the legacy compatibility path with their shipped
permissive defaults, including empty allowlist meaning all tools. Do not pass
legacy options to the candidate runner; it rejects them.

- Missing model, missing Policy, and omitted scope fail at every direct candidate
  `Runner#run` entry, before middleware, model calls, tools, or event delivery.
- Candidate `allowed_tools = nil` means omitted. `allowed_tools = []` explicitly
  authorizes and advertises zero tools. A nonempty array authorizes only its names.
- Set `allow_no_policy = true` to explicitly permit missing Policy. Separately,
  set `allow_all_tools = true` with omitted `allowed_tools` to opt out of explicit
  scope. Both flags must be booleans. Neither disables a configured Policy,
  cancellation, approval, or the other required control. Legacy `require_policy`
  and `require_tool_scope` still enforce their respective controls when enabled.
- `options.all_registered_tools!` snapshots names immediately at assembly, using
  the current registry. Call it after registering intended tools. Later
  registration adds no permission. Calling it without a registry selects none.
- All-tools opt-out snapshots names at run entry, not during model/tool calls.
  Explicit scope and all-tools opt-out together are rejected as ambiguous.
- Every run copies and freezes configuration arrays, hashes, strings, and structs,
  binds the model/Policy/callback references, snapshots tool bindings and specs,
  and filters advertised specs to scope. Callback mutations of the original
  options or registry do not reconfigure that run. Subsequent runs revalidate
  and snapshot the then-current options. Referenced service objects, tools,
  closures, and middleware internals remain application-owned and are not deep
  frozen. Concurrent mutation during entry/assembly requires caller synchronization.

### Execution Lifecycle

- EXEC-01: the recorded assistant message is rewritten to the final authorized
  tool name, id, and arguments after middleware and approval. Tool results pair
  with those effective ids, and the original proposal object is not mutated.
- EXEC-02: `Praxo::Agent::AgentOptions#model_middleware` is a declared ordered
  wrapper seam. Streaming and non-streaming calls compose and invoke the same
  wrappers around one base handler.
- EXEC-03: every started tool outcome in a batch is observed through
  `Praxo::Agent::AgentOptions#on_tool_result`, even after an earlier tool errors.
  The first error remains primary.
- EXEC-04: cancellation before the terminal commit prevents `run.completed` and
  produces one `run.failed`. Completion delivery begins the commit, so a later
  cancellation cannot overwrite it with a second terminal event.
- EXEC-05: the first primary execution error survives secondary cleanup and
  reporting failures.
- EXEC-06: a failed `run.completed` delivery raises `SINK_DELIVERY_FAILED` and
  does not emit an opposite `run.failed` terminal event or claim rollback.
- ERR-03: `Praxo::Execution.outcome` and `Praxo::Candidate::Error#outcome`
  separate execution state, reason code, effect certainty (`committed`,
  `no-effect`, `unknown`), and retry authorization. Certainty defaults to
  `unknown`; no code infers certainty or authorizes retry. Retry requires an
  explicitly verified effect and explicit retry safety.
- OBS-01: `Praxo::Execution.metric_labels` and
  `Praxo::Candidate::Error#metric_labels` allow only `code`, `category`, and
  `operation`. Run/session identifiers, messages, tool names, URLs, arguments,
  and causes are rejected.

### API And Compatibility

- `VERSION` and `CANDIDATE_VERSION` are `0.14.0`; `Praxo::SPEC_VERSION` and
  `Praxo::Candidate::TARGET_SPEC_VERSION` are `0.3.0`.
- The default `api/0.14.0.txt` snapshot now includes the released candidate and
  execution symbols. `ruby api-snapshot.rb --candidate --check` targets the same
  released version.
- New options `model_middleware` and `on_tool_result` are optional and default to
  empty or disabled, so existing legacy agent runs are unchanged.
- `Praxo::Candidate::Error#projection` continues to allowlist only `code`,
  `category`, and `operation`. Ruby's native `cause` remains local. Candidate
  `run.failed` data uses the projection.

### Verification And Remaining Gaps

Run `ruby tests/run.rb`, `ruby tests/candidate_test.rb`,
`ruby tests/candidate_metadata_test.rb`, `ruby conformance/run.rb`,
`ruby api-snapshot.rb --check`, and `ruby api-snapshot.rb --candidate --check`
from this directory. The packaged consumer is `ruby examples/consumer/packaged_test.rb`;
`test_starter.rb` remains the source-mode allow/deny check.

Remaining gaps stay honest: full exporter privacy for arbitrary application
sinks, execution-deadline integration, remote framework-code handling,
secondary-error storage, SPEC-01 capability claims, live provider verification,
and external registry publication. The Go reference tests remain reference
evidence; the native Ruby tests above establish the Ruby behavior.

## 0.13.0 - 2026-12-04

Source tag `ruby/v0.13.0`; RubyGems publication follows.

- Include `Praxo::Adapters::Kelivela` and its example in the gem. No shared wire
  change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `ruby/v0.12.0`; RubyGems publication pending.

- Bound plugin-process writes by the invocation deadline and make cancellation
  nonblocking. Resolve policy paths component by component so a symlink followed
  by `..` cannot escape an allowed root, and reject empty path roots.

## 0.11.0 - 2026-11-29

Source tag `ruby/v0.11.0`.

### Security

- Bound the plugin response queue and fail fast when it is full.

- Bound plugin stdout lines and capture stderr by fixed-size chunks.

- Take a deep argument snapshot before authorization and re-check the final
  allowlist after approval rewrites.

## 0.10.2 - 2026-11-27

Source tag `ruby/v0.10.2`.

### Changed

- Expand the RubyGems description into a structured overview with highlights,
  scenario tutorials, reference application, and community entry points. No API
  or wire change.

## 0.10.1 - 2026-11-27

Source tag `ruby/v0.10.1`.

### Changed

- Reorder the package README so examples, scenario tutorials, reference
  applications, and community links appear before internal implementation
  details.
- Expand the RubyGems description with the same discovery entry points. No API
  or wire change.

## 0.10.0 - 2026-11-26

Source tag `ruby/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.2 - 2026-11-21

Source tag `ruby/v0.9.2`.

### Changed

- Expanded the RubyGems README with Features, examples, and Limits, and updated
  the gem summary and description. No public API or wire change.

## 0.9.1 - 2026-11-21

Source tag `ruby/v0.9.1`.

### Fixed

- Removed the runtime `base64` dependency so `require 'praxo'` loads under
  Bundler isolation on Ruby 3.4, where `base64` is no longer a default gem.

## 0.9.0 - 2026-11-20

Source tag `ruby/v0.9.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.8.2 - 2026-11-18

Source tag `ruby/v0.8.2`; RubyGems publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.8.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.8.0 - 2026-11-15

Source tag `ruby/v0.8.0`.

### Added

- Opt-in `require_policy` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.7.0 - 2026-11-13

Source tag `ruby/v0.7.0`.

### Added

- OpenTelemetry event sink (`OtelSink`) over a caller-supplied OTLP/HTTP
  transport.
- Local threaded subagent delegation (`Delegation::SubagentManager`).
- Retriever seam (`Document`, `FuncRetriever`).

## 0.6.0 - 2026-11-12

Source tag `ruby/v0.6.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Minimal stdio MCP client with pagination, tool calls, timeouts, and
  cancellation notifications.

## 0.4.1 - 2026-11-04

Source release tag `ruby/v0.4.1`. RubyGems publishes `praxo-core==0.4.1`.
This is a Ruby distribution metadata release: the gem source repository is now
`axisvela/praxo-core-ruby`, so Ruby Toolbox and other consumers see the
Ruby-specific README instead of the monorepo Go README. No runtime behavior
changed from `0.4.0`.

## 0.4.0 - 2026-11-02

Source release tag `ruby/v0.4.0`. The RubyGems package `praxo-core==0.4.0` is
published from that tag through GitHub OIDC Trusted Publishing.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions#interrupt_on`,
  `#on_interrupt_decision`, and `#on_interrupt`.
- `Praxo::Models::Interrupt` and `InterruptDecision` with approve/edit/reject/
  respond actions. Interrupted calls emit `tool.interrupt` and edited arguments
  are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors abort the run.
- Native `Praxo::SSE` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through `max_parallel_tools`.
- Run-scoped `Middleware::CallLimit` counters.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New options are optional and default to disabled or one parallel tool.
- The RubyGems package remains `praxo-core@0.1.0` until publication.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `ruby/v0.2.0`. The RubyGems package remains
`praxo-core@0.1.0` until publication.

### Added

- Middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New options are optional and default to empty.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported in this release.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## Earlier Releases

See the repository [changelog](../../CHANGELOG.md) for `0.1.x` history.
