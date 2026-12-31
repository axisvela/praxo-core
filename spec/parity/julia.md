# Julia Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `julia/v0.25.0` (version `0.25.0`, source tag not created yet (staged in source metadata)) ships the core loop and execution contract
`SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP
assembly and governed delegation. The Core passes all eleven active vector
groups, its core and named execution tests, its public API snapshot, and an
isolated installed-source consumer with omission negative control. `partial`
marks a surface that covers the vector behavior and common path but not every
optional Go hook or provider adapter. `n/a` marks a Go surface with no Julia
equivalent claim.

| Go symbol | Julia symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `AbstractModel` | parity | P1 |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `AbstractTool` | parity | P1 |
| `tool.SpecProvider` | `tool_spec` | parity | P1 |
| `tool.Registry` | `ToolRegistry` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `AbstractSink` | parity | P1 |
| `policy.Hook` | `AbstractPolicy` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimate_tokens` | parity | P1 |
| `agent.Agent` | `Agent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `Agent` | parity | P1 |
| `agent/stream.StreamPart` | `StreamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser.parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser.strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Plugin.parse_manifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `ProcessHost` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `CallLimitMiddleware` | parity | P1 |
| `agent/middleware.FallbackModel` | `fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.PIIFieldPolicy` | `PII_FIELD_KEEP` | parity | P1 |
| `agent/middleware.PIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.DefaultPIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.PIIMiddlewareWithBlockPolicy` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelectionMiddleware` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `PraxoCore.Candidate.Options.scope`; `PraxoCore.Contract04` explicit scope | parity | P2 |
| `agent.Options.AllowNoPolicy` | `PraxoCore.Candidate.Options.allow_no_policy`; `Contract04` explicit policy opt-out | parity | P2 |
| `agent.ToolScopeAllRegistered` | `PraxoCore.Candidate.all_registered_tools!` and `Contract04` assembly-time name/identity snapshot | parity | P2 |
| `agent.Options.ModelMiddleware` | `PraxoCore.AgentOptions.model_middleware` (shared stream/non-stream order) | parity | P2 |
Tool-result observation hook: `PraxoCore.Candidate.Options.on_tool_result` (bounded batch observer; EXEC-03).

Core-local utility with no direct Go contract symbol: `PraxoCore.AgentRuntime.generate_stream`
selects a provider's declared streaming method; candidate execution treats the
generic buffered fallback as unsupported streaming instead of delivery failure.

Released execution acceptance (not additional Go symbols):

- EXEC-01 effective call history: `PraxoCore.Candidate.run` records the final
  authorized name, id and arguments and pairs each result by the effective id;
  HITL edit and middleware replacement rewrite history without mutating the
  original proposal.
- EXEC-02 model middleware ordering: `PraxoCore.AgentOptions.model_middleware`
  applies the same declared ordering to streaming and non-streaming calls.
- EXEC-03 batch outcome observation: `PraxoCore.Candidate.Options.on_tool_result`
  observes every started batch outcome after an earlier failure.
- EXEC-04 cancellation/terminal ordering: `PraxoCore.Candidate.Cancellation` and
  the terminal-commit path produce one terminal event; accepted pre-commit
  cancellation is not lost.
- EXEC-05 primary error precedence: the first execution error survives cleanup
  and reporting callback failures.
- EXEC-06 completion delivery: a `run.completed` delivery failure is reported as
  `SINK_DELIVERY_FAILED` without an opposite `run.failed`.
- ERR-03 effect certainty: `PraxoCore.Candidate.effects`,
  `PraxoCore.Candidate.outcome`, `PraxoCore.Candidate.with_effect` and
  `PraxoCore.Candidate.effect_certainty`; `committed`, `no-effect` and `unknown`
  stay independent of the reason code and retry needs explicit safety.
- OBS-01 bounded metric labels: `PraxoCore.Candidate.metric_labels` accepts only
  `code`, `category` and `operation` and rejects correlation ids, messages, tool
  names, URLs, arguments and causes.
- Metrics exporter emission, durable effects, exactly-once execution,
  secondary-error storage, execution-deadline integration, remote-code handling
  and full Go hook parity remain documented gaps, not accepted here.

## Execution Contract 0.4.0

Public runtime version metadata is `PraxoCore.SPEC_VERSION` /
`PraxoCore.spec_version()` = `"0.4.0"`, and `api/0.23.0.txt` includes the
previously candidate-only and new `Contract04.*` declarations. Public native
entries:

- Governance public Agent path: `PraxoCore.Candidate.Options` and
  `PraxoCore.Candidate.Runner` (reused natively by assembly handles).
- Portable configuration/MCP: `PraxoCore.Contract04.validate`,
  `validate_bytes`, `validate_file`, `parse_config`, `load`, `assemble`,
  `run`, `release`, `Diagnostic`, `ConfigError`, `Bindings`, `McpServerBinding`,
  `McpPlan`, `ExtensionPlan`, `ExtensionInstaller`, `ModelHints`,
  `AssemblyReport` and `AssemblyHandle` (revision, definition digest, report,
  pinned active runs, owned/borrowed lifecycle).
- Governed delegation: `PraxoCore.Contract04.DelegationManager`, opaque
  `NodeHandle`, `admit`, `reserve`, `dispatch`, `call`, `release`, `cancel`,
  `snapshot`, `status`, `root`, `launch_agent`, `run_child`, `await_task`,
  `pause!`, `resume!`, plus real child Agent wrappers.

Active requirement coverage (all 16 IDs from `spec/contract-0.4.0/README.md`):

- `GOV4-01`: final prepared target/arguments are privately snapshotted,
  scope-checked and authorized after middleware or HITL edits; edits reauthorize
  the changed operation and cannot reuse earlier authorization.
- `GOV4-02`: approval callback mutation fails closed with
  `AGENT_APPROVAL_DENIED` and zero effects; explicit HITL edit decisions remain
  a distinct reauthorized path.
- `GOV4-03`: unmodified approval executes once, rejection executes zero times,
  and history/tool result IDs match the final executed call.
- `CONFIG4-01`: bounded strict UTF-8 JSON object parsing rejects duplicate
  keys, unknown fields, bool-as-integer, out-of-range/overflow integers, nested
  non-finite numbers, invalid encoding/escapes, and unsupported mandatory
  capabilities before effects.
- `CONFIG4-02`: exact `0.4.0` contract binding through trusted host model,
  tool, policy, MCP and extension bindings; missing or mismatched bindings
  reject without fallback to the legacy loader.
- `CONFIG4-03`: explicit policy and tool scope retain governance defaults;
  `all-registered` freezes declared tool names and instances at assembly, so
  later registration or same-name replacement cannot widen authority.
- `CONFIG4-04`: complete preflight precedes activation; partial failures roll
  back owned resources in reverse order with bounded cleanup while preserving
  the primary error; handles pin active runs, publish no partial assembly and
  support idempotent release.
- `MCP4-01`: declarations allow only id, `host-bound` transport, requiredness,
  capability names and binding IDs; inline command/URL/secret fields reject;
  MCP IDs follow the schema grammar including `catalog.v1`.
- `MCP4-02`: required missing/unresolved bindings and present identity or
  capability mismatch reject even when optional; only a genuinely absent
  optional binding is skipped with an explicit report record.
- `MCP4-03`: declaring an MCP server grants no tool authority; discovered or
  bound tools still require explicit binding, frozen scope, policy and approval;
  candidate-owned transports close on rollback and teardown while borrowed host
  resources are never closed.
- `DELEG4-01`: child tools must be a subset of parent frozen delegable scope and
  host ceiling; widening rejects, empty scope is valid and later registry changes
  cannot widen an existing child.
- `DELEG4-02`: inherited parent policy chains remain mandatory; child policy can
  narrow but not replace or disable parent denial/error; final child edits are
  reauthorized.
- `DELEG4-03`: one root lock-protected ledger atomically accounts for
  `childRuns`, `modelCalls` and `toolCalls` across siblings and descendants;
  limits require three explicit non-negative integers and reject bool, fraction,
  negative, missing, extra or overflow values.
- `DELEG4-04`: admission occurs before queueing and charges `childRuns` once
  without cancel refunds; model/tool calls reserve before dispatch and charge
  once at dispatch; pre-dispatch cancellation may release reservations while
  started/failed operations never refund.
- `DELEG4-05`: root depth is 0 and `maxDepth` is immutable; child depth derives
  from trusted parent handles; unknown parent, depth reset, budget/ledger/policy
  injection and `allowNoPolicy` injection reject before effects.
- `DELEG4-06`: queued cancellation prevents runner entry; running cancellation
  propagates to descendants without claiming remote rollback; concurrent launch
  admission cannot oversubscribe the shared ledger and one child failure never
  resets sibling accounting.

Evidence and boundaries:

- Native tests: `language/julia/test/spec04_governance.jl` (11 common vectors,
  4 public-entry edges; one Go-only `on-tool-call` seam skipped, not passed),
  `spec04_config.jl` (40 isolated manifest cases, 8 configuration scenarios,
  strict-input edges, legacy `0.3.0` accept / `0.4.0` reject isolation),
  `spec04_delegation.jl` (17 traces, 46 steps, 17 root/reservation edges),
  `spec04_delegation_agent.jl` (8 real Agent cases + 24-request concurrent
  admission with 4 accepted/20 refused and accepted work completing),
  `spec04_lifecycle.jl` and `spec04_mcp.jl` (6 lifecycle cases + 10 live
  stdio/loopback HTTP fake-server scenarios covering allow/deny/approval/scope/
  rollback, reaping, DELETE session cleanup and reverse teardown).
- `language/julia/check-spec04-parity.py` validates this inventory and API
  snapshot statically; the canonical Go parity test binary is
  `blocked_by_user_no_exe` and no Go compiler is invoked.
- `language/julia/tests/run_spec04_artifact_consumer.py` stages an isolated
  source package outside the checkout with separate fixtures, asserts runtime
  path/version/`SPEC_VERSION` origin, runs the full native suite, and performs
  omission negative control by removing `src/contract04/DelegationState.jl`
  then restoring it. No new `.exe` is generated.
- Julia's existing `McpClient` remains a caller-supplied transport seam; the
  lifecycle suite supplies real native stdio pipe and loopback Sockets HTTP
  JSON-RPC transports against the shared `fake_mcp_server.py` and
  `fake_mcp_http_server.py` fixtures. This is local transport evidence, not live
  MCP or production interoperability evidence.
- Legacy `tool/portable_config.jl` accepts only exact `0.3.0` documents and
  rejects `0.4.0`; historical `Candidate.TARGET_SPEC_VERSION` /
  `RELEASED_SPEC_VERSION` stay `0.3.0`. The synchronous `subagent_run` seam remains ungoverned; Julia exposes no legacy `SubagentManager` symbol. Only Windows Julia 1.13.2 was executed
  locally; Linux/macOS and other Julia versions are unverified.

## Execution 0.3.0 Release

Julia package `0.14.0` releases contract `SPEC_VERSION` 0.3.0. The stable
governed entry is `PraxoCore.Candidate`, with coherent metadata in
`PraxoCore.Candidate.VERSION`, `PraxoCore.Candidate.RELEASED_SPEC_VERSION` and
`PraxoCore.Candidate.TARGET_SPEC_VERSION`, and the released
`language/julia/api/0.14.0.txt` snapshot. Migration and remaining boundaries:
`language/julia/CHANGELOG.md` and `language/julia/CANDIDATE.md`.

Released public symbol inventory beyond the rows above:

- `PraxoCore.Candidate.Options` wraps the legacy option surface, with omitted
  scope represented by `nothing`, explicit empty scope by `String[]`, independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs, a `cancellation`
  signal, and a bounded `on_tool_result` observer.
- `PraxoCore.Candidate.Runner` revalidates and copies the effective
  configuration at every `run` entry, including direct construction. It snapshots
  model, Policy and callback references, configuration containers, scoped tool
  bindings, and advertised specs. Referenced service internals remain
  caller-owned.
- `PraxoCore.Candidate.ExecutionFailure` exposes `code`, `category`, `operation`,
  a native `cause`, and independent `effect_certainty` / `retry_authorized`
  fields. `PraxoCore.Candidate.projection`, `classify`, `effects`, `outcome`,
  `with_effect` and `metric_labels` expose the finite boundary catalog,
  projection, effect certainty and bounded metric labels.
- `PraxoCore.Candidate.all_registered_tools!` snapshots registry names at
  assembly time.
- `PraxoCore.Candidate.Cancellation`, `request!` and `is_requested` provide the
  cancellation signal used by the terminal-commit ordering.

Deterministic protocol: `language/julia/test/candidate.jl` and
`language/julia/test/candidate_errors.jl` cover GOV-01 through GOV-05 and
ERR-01/02. `language/julia/test/execution.jl`, included by
`language/julia/test/runtests.jl`, adds named native tests for EXEC-01 through
EXEC-06, ERR-03, and OBS-01. `language/julia/conformance/run.jl` targets 0.3.0.
The isolated packaged consumer stages the package outside the checkout and
checks allow and deny governance.

The API generator's default `--check` now verifies staged `api/0.23.0.txt`,
which includes the stable `Candidate.*` and `Contract04.*` symbols;
`--candidate` remains available for the separate `api/candidate-0.13.0.txt`
inventory. Current source version is `0.23.0` with contract `0.4.0`; this
historical section records the `0.3.0` compatibility surface.

Release binding note: the shared `spec/implementation-bindings.json`,
`spec/languages.md`, `language/registry-metadata.json` and
`scripts/languages/julia/` remain release-operator surfaces outside this
per-implementation change. They must bind Julia to `julia/v0.25.0` under
contract `0.4.0`; the Julia conformance, parity, API snapshot and runtime here
target `0.4.0`. No tag, push or publication is performed here.

Honest gaps remain `partial` above: the legacy `Agent`/`AgentOptions` path stays
permissive, service objects remain caller-owned mutable dependencies, the
candidate does not own a parallel scheduler (batch outcomes are observed
sequentially), and there is no exporter pipeline, durable effect ledger or
exactly-once execution.
