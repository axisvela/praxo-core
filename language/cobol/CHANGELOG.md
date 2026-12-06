# COBOL Core Release Notes

## Unreleased Candidate (target spec 0.3.0)

Not a release. The shipped SDK remains 0.10.0 and `VERSION` is unchanged. The
candidate target is declared only in `CANDIDATE_VERSION` (0.11.0).

- Add the opt-in `praxo-run-candidate` entry point with independent
  `px-cand-allow-no-policy` and `px-cand-allow-all-tools` opt-outs, explicit
  scope including a valid empty scope, and all-registered scope snapshotting.
- Add `praxo-candidate-boundary`, `praxo-candidate-classify`, and
  `praxo-candidate-project` with a finite boundary table, stable
  code/category/operation classification, an allowlisted projection, trusted
  identity preservation, and local native-cause retention.
- Distinguish unsupported streaming, provider stream failure, and stream
  delivery failure.
- Add `tests/candidate.cob` regression coverage for GOV-01 through GOV-05 and
  error classification, plus the additive `api/candidate-0.11.0.txt` snapshot.
  The released `api/0.10.0.txt` snapshot is unchanged.

## 0.10.0 - 2026-12-03

Source tag `cobol/v0.10.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport
  program, base64 helpers, and open/attach/close lifecycle handling.

## 0.9.0 - 2026-11-26

Source tag `cobol/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `cobol/v0.8.0`.

### Fixed

- Use an explicit NUL byte for the empty C payload in the process-host ABI
  test; GnuCOBOL 3.2 rejects the empty `z""` literal accepted by the local 2.0
  compiler.

## 0.7.0 - 2026-11-15

Source tag `cobol/v0.7.0`.

### Added

- Opt-in `px-require-policy` and `px-require-tool-scope` agent option flags
  with `AGENT_INVALID_OPTIONS` guards for a missing policy program or an empty
  allowed tool list. Both default to zero and preserve existing behavior.

## 0.6.0 - 2026-11-13

Source release tag `cobol/v0.6.0`. This is not a package-registry release.

### Added

- Transport-seam Anthropic Messages adapter (`praxo-anthropic`) with system
  message mapping, tool declarations, tool choice, text and tool-use parsing,
  usage parsing, and provider HTTP/JSON errors.
- Transport-seam Gemini `generateContent` adapter (`praxo-gemini`) with system
  instructions, tool declarations, tool choice, text and function-call parsing,
  usage parsing, and provider HTTP/JSON errors.
- Transport-seam OpenTelemetry OTLP/HTTP sink (`praxo-otel`) with deterministic
  trace and span identifiers, default event-data exclusion, explicit key
  allowlists, and bounded non-2xx error bodies. No OpenTelemetry SDK dependency.
- Retriever seam (`praxo-retriever`) with a document record, callback program,
  query and limit forwarding, and `RETRIEVER_INVALID` validation.
- Synchronous delegation seam (`praxo-delegation`) with request, result, and
  task records, completed/failed terminal states, preserved runner error codes,
  and `SUBAGENT_INVALID` validation.
- Native test suites for the new adapters and seams.
- API snapshot `api/0.6.0.txt`.

## 0.5.0 - 2026-11-13

Source release tag `cobol/v0.5.0`. This is not a package-registry release.

### Added

- Transport-seam MCP client (`praxo-mcp`) with initialize, paginated tool
  listing, duplicate-tool and repeated-cursor rejection, tool calls, and close.
- Transport-seam Harmovela event sink (`praxo-harmovela`) with the shared
  envelope, 2xx success handling, and bounded non-2xx errors.
- Transport-seam OpenAI-compatible model adapter (`praxo-openai`) with
  configurable base URL and model, message mapping, usage parsing, and
  assistant tool-call parsing. The COBOL model callback still does not pass
  tool specs or assistant tool-call history to model adapters.

## 0.4.0 - 2026-11-02

Source release tag `cobol/v0.4.0`. This is not a package-registry release.

### Added

- Human-in-the-loop interrupt decisions through `px-interrupt-program`,
  `px-interrupt-count`, and `px-interrupt-tools`.
- A `px-interrupt` callback record supports approve/edit/reject/respond.
  Interrupted calls emit `tool.interrupt`; edited arguments are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation callback program with model and tool cancellation cleanup.
- Stream callback parts (`values`, `messages`) and fail-closed stream errors.
- Native `praxo-sse` parser that rejects truncated and half-packet streams.
- Caller-provided batch tool dispatcher with `px-max-parallel-tools`, ordered
  results, and `tool-batch.cpy`.
- Native behavior and SSE suites; all nineteen behavior scenarios are covered.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `px-options` components are additive; consumers must recompile against the
  new copybook.
- Parallel tool execution is delegated to the batch dispatcher. The native test
  verifies the batch limit and result order, not OS-level thread concurrency.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source version `0.2.0`; tag creation is a release step.

### Added

- Optional before-run, after-run, and before-tool callback programs in
  `px-options`.
- Final tool-name allowlist checks and reauthorization of middleware-mutated
  names or arguments.
- Lifecycle cleanup for startup failures, after-run continuation, and
  fail-closed cleanup errors.
- Native behavior cases for the seven authorization and lifecycle scenarios.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New `px-options` components are additive; consumers must recompile against the
  new copybook.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.