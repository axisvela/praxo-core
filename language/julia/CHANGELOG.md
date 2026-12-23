# Julia Core Release Notes

## Unreleased

## 0.22.0 - 2026-12-23

Source tag `julia/v0.22.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.21.0 - 2026-12-22

Source tag `julia/v0.21.0`.

- Refuse redirects in the default `Downloads` HTTP transport used by model providers, Harmovela and OpenTelemetry sinks.

## 0.20.0 - 2026-12-21

Source tag `julia/v0.20.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.19.0 - 2026-12-21

Source tag `julia/v0.19.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the agent and candidate runner.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.18.0 - 2026-12-20

Source tag `julia/v0.18.0`.

## 0.17.0 - 2026-12-19

Source tag `julia/v0.17.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

- Declare the `Random` standard-library dependency and test plugins through the
  installed package entry rather than a direct source include.
- Generate plugin tokens with OS entropy and validate response correlation.
  Supply required plugin environment variables explicitly; Windows/libuv may
  still retain system and user-environment variables.

## 0.16.0 - 2026-12-18

Source tag `julia/v0.16.0`.

- Validate path grants, bound MCP pagination/UTF-8 truncation and provider response buffers; add PII block policy and redacted event sink.

## 0.15.0 - 2026-12-13

Source tag `julia/v0.15.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- No stable API or active wire contract change.

## 0.14.0 - 2026-12-12

Releases execution contract `SPEC_VERSION` 0.3.0. Source tag `julia/v0.14.0`;
the General Registry submission remains separate.

- Add an internal experimental portable-configuration loader under
  `language/julia/tool/` with strict duplicate-key detection, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.13.0 - 2026-12-06

Releases execution contract `SPEC_VERSION` 0.3.0. Source tag `julia/v0.13.0`;
the General Registry entry remains pending.

- Promote the governed `PraxoCore.Candidate` entry from opt-in candidate to the
  released 0.3.0 execution path. The shipped permissive `Agent`/`AgentOptions`
  path is unchanged.
- `PraxoCore.Candidate.Options` adds independent `allow_no_policy` and
  `allow_all_tools` opt-outs, explicit empty scope, assembly-time
  `all_registered_tools!` name snapshots, a `cancellation` signal, and a bounded
  `on_tool_result` observer.
- `PraxoCore.Candidate.Runner` revalidates required Policy and scope on every run
  entry and copies the effective configuration before callbacks, model calls,
  Policy evaluation or tools.
- EXEC-01 rewrites the recorded assistant tool calls to the final authorized
  name, id and arguments, pairs results by the effective id, and leaves the
  original proposal unmutated.
- EXEC-02 applies the same declared model middleware ordering to streaming and
  non-streaming calls.
- EXEC-03 executes every started tool in a batch and observes every outcome even
  after an earlier failure; the first error stays primary.
- EXEC-04 supports a cancellation signal with a single terminal event and an
  ordered terminal commit.
- EXEC-05 preserves the first primary error across cleanup and reporting
  failures.
- EXEC-06 reports a failed `run.completed` delivery as `SINK_DELIVERY_FAILED`
  without an opposite `run.failed`.
- ERR-03 adds `effects`, `outcome`, `with_effect`, `effect_certainty` and
  `retry_authorized` so execution state, reason and effect certainty stay
  independent; no code proves zero effects or authorizes retry.
- OBS-01 adds `metric_labels` limited to `code`, `category` and `operation`.
- `PraxoCore.Candidate.ExecutionFailure` retains native causes locally and
  provides a finite boundary classifier plus an allowlisted
  `code`/`category`/`operation` projection used for `run.failed` events.
  Unsupported streaming is distinct from stream delivery failure.
- Released API snapshot `api/0.13.0.txt` includes the stable `Candidate.*`
  symbols; `api/candidate-0.13.0.txt` remains the separate candidate inventory.
- Add named execution tests and an isolated packaged allow/deny consumer. See
  `CANDIDATE.md` for scope and remaining evidence gaps.

## 0.12.0 - 2026-12-04

Source tag `julia/v0.12.0`; General Registry remains pending.

- Include the KELIVELA sandbox adapter and example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.11.0 - 2026-11-30

Source tag `julia/v0.11.0`.

- Pass tool parameters through FuncTool and bound plugin process reads.

## 0.10.0 - 2026-11-29

Source tag `julia/v0.10.0`.

### Security

- Use unique run ids and finalize entered middleware when startup is rejected.
- Clean entered middleware when startup events fail.

## 0.9.0 - 2026-11-26

Source tag `julia/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `julia/v0.8.0`.

### Added

- `ProcessHost` supervises a JSON-Lines plugin child with token
  authentication and call timeouts.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.7.0 - 2026-11-15

Source tag `julia/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `julia/v0.6.0`.

### Added

- `AgentOptions(...; require_policy = true)` and `Agent` reject construction
  when no policy hook is configured.
- `AgentOptions(...; require_tool_scope = true)` and `Agent` reject construction
  when `allowed_tools` is empty.
- Both guards are opt-in and default to `false`.

## 0.5.0 - 2026-11-13

Source tag `julia/v0.5.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink `otel_sink` with allowlisted
  event data, deterministic trace and span IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `Document`, `Retriever`, `FuncRetriever`, and
  `retrieve_documents`; negative limits raise `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `SubagentRequest`, `SubagentResult`,
  `SubagentTask`, and `subagent_run`; invalid parent session or agent IDs raise
  `SUBAGENT_INVALID`.

## 0.4.0 - 2026-11-12

Source tag `julia/v0.4.0`.

### Added

- Transport-seam MCP client with initialize handshake, paginated tool listing,
  duplicate tool and repeated cursor rejection, typed tool calls, and close.

## 0.3.0 - 2026-11-12

Source tag `julia/v0.3.0`.

### Added

- Harmovela event sink, Anthropic and Gemini model adapters, and the public API
  snapshot.
