# D Core Release Notes

## 0.11.0 Candidate Integration (Unreleased)

This is an opt-in execution-contract 0.3.0 candidate, not full acceptance or a
release. `VERSION` remains `0.10.0`, `contract.d` keeps `praxoSpecVersion` at
`0.2.0`, and the existing conformance groups still target the released 0.2.0
contract. `CANDIDATE_VERSION` and the `api/0.11.0.txt` snapshot identify only
the candidate API. Do not publish this working tree as the existing release.

### Opt In

```d
import praxo.agent : StaticModel;
import praxo.candidate : Options, Runner;
import praxo.models : Session;

auto options = new Options(new StaticModel("No tools are available."));
options.allowNoPolicy = true;
options.toolScopeProvided = true;
options.toolScope = [];
auto result = (new Runner(options)).run(Session("example"), "Hello");
```

`praxo.agent.Agent`, `praxo.agent.AgentOptions`, and `praxo.agent.runAgent`
remain the legacy compatibility path with unchanged permissive defaults,
including an empty `allowedTools` list meaning all tools.

### Governance Changes

- Missing model, missing Policy, and omitted scope fail at every direct
  `Runner.run` entry, before middleware, Policy callbacks, event sinks, model
  calls, or tools. Construction alone is not validation.
- `toolScopeProvided = false` means omitted. `toolScopeProvided = true` with an
  empty `toolScope` explicitly authorizes and advertises zero tools. A requested
  tool outside the effective scope fails with `AGENT_TOOL_NOT_ALLOWED`.
- `allowNoPolicy` and `allowAllTools` are independent explicit opt-outs. Neither
  disables a configured Policy, approval, selector, cancellation, or resource
  limit, and `requirePolicy` / `requireToolScope` still enforce their controls.
- `allRegisteredTools()` snapshots registry names at assembly; later registration
  adds no permission. The all-tools opt-out snapshots names at run entry.
  Explicit scope with the all-tools opt-out is rejected, and scope names must be
  nonempty strings.
- Every run revalidates and copies effective configuration at entry. Callback
  mutation of the source options during a run cannot widen scope or swap bound
  references. Service objects remain caller-owned and are not deep-cloned.

### Errors And Privacy

`praxo.candidate.CandidateError` extends `PraxoError` and exposes `category`,
`operation`, `nativeCause`, and `projection`. Trusted framework classifications
preserve their original code and owning operation. The finite boundary table
classifies otherwise unclassified failures at Policy, model, tool
resolve/invoke/result, middleware, approval, sink, and stream-delivery
boundaries. Unsupported streaming is `MODEL_OPERATION_UNSUPPORTED`, distinct from
`STREAM_DELIVERY_FAILED`. Candidate `run.failed` events use the allowlisted
`{code, category, operation}` projection, not raw messages or causes. Original
native causes remain local. No code implies effect certainty or retry safety.

### Verification And Remaining Gaps

Run the native suite, conformance, `python api-snapshot.py --check`, and
`python api-snapshot.py --candidate --check` from `language/d`. Generate only the
candidate snapshot with `python api-snapshot.py --candidate`; do not overwrite
released snapshots.

GOV-01 through GOV-05 have deterministic candidate regression coverage, not an
acceptance claim. Final-artifact consumers and coordinated 0.3.0 conformance
evidence remain outstanding. EXEC-01 through EXEC-06 are not accepted;
deadline handling, complete adapter/exporter mappings, secondary-failure
storage, independent execution/delivery/effect outcomes, and metrics remain
unimplemented or unverified. No change promotes the release binding to 0.3.0.

## 0.10.0 - 2026-12-03

Source tag `d/v0.10.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, base64
  helpers from the standard library, and open/attach/close lifecycle handling.

## 0.9.2 - 2026-12-01

Source tag `d/v0.9.2`.

- Rename the plugin token buffer variable that used the D keyword `out`;
  `source/plugin_process_tests.d` now compiles with DMD 2.113.

## 0.9.1 - 2026-12-01

Source tag `d/v0.9.1`.

- Add DUB `tags` and `documentation` metadata; no runtime or API changes.

## 0.9.0 - 2026-11-30

Source tag `d/v0.9.0`.

- Use an OS CSPRNG for plugin tokens and reject mismatched response ids.

## 0.8.0 - 2026-11-26

Source tag `d/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `d/v0.7.0`.

### Added

- `ProcessHost` supervises a JSON-Lines plugin child with token
  authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `d/v0.6.0`.

### Added

- First-class HITL interrupt decisions (`praxo.hitl`) with `approve`, `edit`,
  `reject`, and `respond` actions, `tool.interrupt` events, and
  `AGENT_APPROVAL_DENIED`, `AGENT_INTERRUPT_UNHANDLED`, and
  `AGENT_INTERRUPT_DECISION_INVALID` errors.
- `AgentOptions.interruptOn`, `onInterruptDecision`, `onInterrupt`, and
  before-tool middleware ordering.
- Deterministic HITL core tests and `language/go/examples/hitl`.

## 0.5.0 - 2026-11-15

Source tag `d/v0.5.0`.

### Added

- `AgentOptions.requirePolicy` rejects construction without a policy hook.
- `AgentOptions.requireToolScope` rejects construction with an empty
  `allowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.4.0 - 2026-11-13

Source tag `d/v0.4.0`.

### Added

- OpenTelemetry OTLP/HTTP event sink (`praxo.otel.OtelSink`).
- Document retriever seam (`praxo.retriever`).
- Synchronous subagent delegation seam (`praxo.delegation`).

## 0.3.0 - 2026-11-12

Source tag `d/v0.3.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.