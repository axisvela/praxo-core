# OCaml Core Release Notes

## Unreleased

- Add lifecycle-v1 observation hooks and OTLP adapter modules with bounded export, W3C propagation and lifecycle tests; compile observation module before agent loop.

## 0.25.0 - 2026-12-31

Source tag `ocaml/v0.25.0`.

- Add native SPEC 0.5.0 ExecutionCorrelation profile in `Praxo_correlation`
  (backed by `praxo_correlation_types`, `_state`, `_propagation`, and
  `_mapping`): snapshot/ref/causal validation and untrusted handling;
  `start_run`, `start_action`, `start_attempt`, `authorize_retry`,
  `resume_run`, `add_causal_link`, `add_domain_ref`, `resolve_context`, and
  `project`; strict W3C traceparent/tracestate validation and observation
  codecs; bounded envelope/worker/MCP `_meta` codecs and worker/MCP context
  adoption; product mappings for NOMIVELA, EIDOVELA, SYMBIVELA, RHEOVELA,
  AEGIVELA, Harmovela, ONTOVELA, and Kelivela; `Correlation_error` with
  `AGENT_CORRELATION_INVALID` and `AGENT_CORRELATION_CONFLICT` codes.
- Add native OCaml tests consuming all 56 SPEC 0.5.0 hand vectors and 24
  `cor.json` scenarios, plus a local no-exe runner
  (`tests/run_spec05_local_noexe.py`). Record exported declarations in
  `api/0.5.0-pending.txt` for the next version bump; keep the published
  `api/0.24.0.txt` snapshot and runtime `SPEC_VERSION` `0.4.0` unchanged.

## 0.24.0 - 2026-12-28

Source tag `ocaml/v0.24.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and classify legacy policy backend failures before tool effects.
- Suppress late governed results after cancellation; cancel is not confirmation
  that entered work or external effects stopped.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.23.0 - 2026-12-25

Source tag `ocaml/v0.23.0` (pushed; not published to opam).

- Bind `SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP and governed delegation entry points.
- Add contract04 modules for strict JSON/SHA256, schema validation, config assembly/lifecycle, extension and MCP preflight, and governed delegation with shared budgets, inherited policy, scope/depth immutability, cancellation and concurrent native threads.
- Keep the legacy 0.3.0 shared loader bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=8, real Agent delegation tests=12 incl. concurrent admission admitted=4 denied=20, staged package artifact consumer with omission negative control, bytecode+ocamlrun local no-exe harness.

## 0.22.0 - 2026-12-23

Source tag `ocaml/v0.22.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.21.0 - 2026-12-21

Source tag `ocaml/v0.21.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.20.0 - 2026-12-21

Source tag `ocaml/v0.20.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add run-scoped execution deadlines, bounded outcome ledgers recording one
  terminal outcome per run, and local secondary-error retention for cleanup,
  reporting, and ledger failures without replacing the primary result or error.

## 0.19.0 - 2026-12-20

Source tag `ocaml/v0.19.0`.

## 0.18.0 - 2026-12-19

Source tag `ocaml/v0.18.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

- Include POSIX and Windows plugin writes in the exchange deadline using nonblocking I/O.
  Reject oversized requests and clear active state after transport failures.
  Windows uses a packaged native `PIPE_NOWAIT` stub instead of blocking `Unix.write`;
  a matching C compiler is now required for source builds. Dune builds the stub
  automatically; manual bytecode links must include it in a custom runtime.
- Plugin environments no longer inherit parent variables; use an absolute
  executable path rather than relying on the parent `PATH`.

## 0.17.0 - 2026-12-18

Source tag `ocaml/v0.17.0`.

- Resolve path links, bound MCP pagination, terminate plugin process groups, and split runtime text helpers below the source guardrail.

## 0.16.0 - 2026-12-13

Source tag `ocaml/v0.16.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.15.0 - 2026-12-12

Source tag `ocaml/v0.15.0`; the release binds execution contract
`SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration loader under
  `src/experimental/` with duplicate-key detection, schema and semantics
  validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.14.0 - 2026-12-06

Source tag `ocaml/v0.14.0`; the release binds execution contract
`SPEC_VERSION` `0.3.0`.

- Promote `Praxo_candidate` to the released governed entry points `run` and
  `run_stream`, declare `Praxo_core.spec_version` `0.3.0`, and keep the
  permissive `Praxo_core.run_agent` compatibility loop available.
- Add released native behavior and named tests for the execution contract:
  final authorized call-history rewrite (EXEC-01), shared stream and non-stream
  model middleware ordering (EXEC-02), complete batch outcome observation with a
  primary error (EXEC-03), single-terminal pre-commit cancellation (EXEC-04),
  primary-error precedence over cleanup and reporting failures (EXEC-05),
  completion delivery failure without an opposite terminal event (EXEC-06),
  independent `committed`/`no-effect`/`unknown` effect certainty (ERR-03), and
  bounded `code`/`category`/`operation` metric labels (OBS-01).
- Add `model_middleware`, `tool_middleware`, `on_tool_result`, `cancellation`
  and `cleanups` seams, plus `Boundary`, `effects`, `execution_outcome`,
  `outcome`, `metric_fields`, `metric_labels` and `metric_labels_from_error`.
- Promote the released API snapshot `api/0.14.0.txt` to include the
  `Praxo_candidate` declarations.
- Add an isolated staged package consumer that runs governed allow/deny
  scenarios with `ocamlc` because Dune is not installed locally.

## 0.13.0 - 2026-12-04

Source tag `ocaml/v0.13.0`.

- Add the optional `Praxo_kelivela` transport-seam adapter for KELIVELA sandbox
  sessions, exposing `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and
  `fs.execute` tools with open, attach, and close lifecycle handling. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `ocaml/v0.12.0`.

- Use an OS CSPRNG for plugin tokens and bound plugin process reads.

## 0.11.1 - 2026-11-26

Source tag `ocaml/v0.11.1`.

- Replaced the Python process-plugin test fixture with a native OCaml fixture,
  removing the `conf-python-3` test dependency and Cygwin `python` lookup.
- Expanded the standalone package README and moved Current Limits to the end.
- Registry-package metadata no longer repeats `name` and `version`.

## 0.11.0 - 2026-11-26

Source tag `ocaml/v0.11.0`.

- Fixed multi-tool authorization to preflight every call before any effect.
- Fixed Gemini function-response names, provider text content blocks, plugin
  stderr draining and startup cleanup, MCP initialization/closed guards,
  subagent failure capture, root path grants, and duplicate-key JSON equality.
- Split the Core into responsibility modules under 500 lines each while
  preserving the public `Praxo_core` module.

## 0.10.0 - 2026-11-26

Source tag `ocaml/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `ocaml/v0.9.0`.

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.8.0 - 2026-11-15

Source tag `ocaml/v0.8.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.7.0 - 2026-11-15

Source tag `ocaml/v0.7.0`.

### Added

- Human-in-the-loop interrupts with `agent_interrupt_on`,
  `agent_on_interrupt_decision`, and `agent_on_interrupt`. Decisions support
  approve, edit, reject, and respond; edited arguments are authorized again.
- `agent_action_policy` receives the action kind, session, tool name, and
  arguments for argument-aware authorization.
- `agent_require_policy` rejects `run_agent` when no policy hook is configured.
- `agent_require_tool_scope` rejects `run_agent` when `agent_allowed_tools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.6.0 - 2026-11-13

Source tag `ocaml/v0.6.0`; the split repository prepares opam package
`praxo-core` 0.3.0.

### Added

- OpenTelemetry transport-seam sink with caller-supplied delivery.
- Retriever seam with `Document`, `Retriever`, and synchronous delegation helpers.

### Changed

- Kept all eleven shared vector groups, native tests, and source API/parity
  checks green for the release.
