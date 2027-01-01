# API Freeze Inventory

This page preserves historical Go API audits and Go 1.0 acceptance evidence; it
is not an independent SDK 1.0 readiness decision. Go remains on v2. Current
compatibility decisions are in the [compatibility policy](compatibility-policy.md),
and later declarations are tracked by versioned API snapshots.

**Status:** v2 module-path audit for `2.0.0`; `2.1.0` and `2.2.0` add no
`pkg/...` declarations. `2.3.0` adds `SubagentManager.Wait` and
`SubagentManager.Prune`; all other declarations are unchanged. `2.3.1` through
`2.4.0` add no `pkg/...` declarations. `2.5.0` adds the additive
`pkg/conformance` package. `2.5.1` is a patch release; its exported `pkg/...`
declarations are identical to `2.5.0`. `2.5.2` is a security patch; its exported
`pkg/...` declarations are identical to `2.5.1`. `2.6.0` is a minor release; its
exported `pkg/...` declarations are identical to `2.5.2`. `2.7.0` is a minor
release; its exported `pkg/...` declarations are identical to `2.6.0`. `2.27.0`
(source candidate) adds `pkg/correlation`, publishes `pkg/agent/governeddelegation`,
and removes the named legacy `SubagentManager`/`NewSubagentManager` symbols under
the compatibility-policy exception; see `api/2.27.0.txt`. The `1.0.0` surface
remains frozen; new declarations are additive.

## Audit Result

- Exported declarations at the `2.0.0` audit: **701**
- Exported declarations without a doc comment: **0**
- Later additions are tracked by `api/<version>.txt` snapshots.
- Scope: `pkg/...`; examples, tests, unexported receiver methods, and testdata
  are excluded.
- The audit covers exported functions, methods on exported types, types,
  constants, and variables.

The `pkg/agent` root keeps type aliases for the capability packages, so
existing `agent.*` imports remain source-compatible while implementation
lives in capability subpackages.

## Freeze Scope

The `1.0.0` compatibility promise covers:

- exported interfaces and their method sets
- exported struct field names and JSON tags
- exported function signatures
- exported constants and typed string values
- error sentinels and typed error codes
- wire formats documented as contracts (plugin Manifest v1 and host envelopes)

Not covered:

- concrete adapters, product wiring, and product internals
- unexported helpers
- examples
- fields explicitly documented as experimental

## Package Inventory

| Package | Stable surface |
| --- | --- |
| `pkg/agent` | `Agent`, `Options`, `Profile`, `New`, compatibility aliases for capability types |
| `pkg/agent/context` | budgets, compaction, summarization, offload, `AGENTS.md` |
| `pkg/agent/delegation` | shared delegation DTOs, modes, runner interfaces, statuses |
| `pkg/agent/governeddelegation` | public governed delegation engine (`Node`, `Manager`, `Handle`, `Limits`) |
| `pkg/agent/evaluation` | rubrics and evaluators |
| `pkg/agent/hitl` | interrupt actions, decisions, handlers |
| `pkg/agent/middleware` | call limits, fallback, PII, structured output, tool selection, context editing, todos |
| `pkg/agent/stream` | typed stream parts |
| `pkg/agent/types` | shared run-state contracts |
| `pkg/checkpoint` | `Checkpoint`, `Store`, recovery types |
| `pkg/conformance` | reusable VFS, memory, sandbox, event, policy, gateway, model, tool, and retriever contract checks |
| `pkg/correlation` | proposed 0.5.0 execution correlation profile reference (`Snapshot`, `Ref`, transitions, propagation, mappings) |
| `pkg/event` | `Event`, `Sink`, multi/filter/publisher sinks |
| `pkg/flow` | `Runnable`, `Chain`, `Parallel` |
| `pkg/formatter` | `Formatter`, detection/execution registry |
| `pkg/httpclient` | retry-capable client and auth/tracing options |
| `pkg/memory` | `Store`, `Record`, `Frame`, context assembler |
| `pkg/model` | `Model`, `Provider`, messages, tool specs, response format, `CacheHint`, `ProviderProfile` |
| `pkg/plugin` | Manifest v1, contract kinds, lifecycle, registry, scope, limits, telemetry |
| `pkg/plugin/bridge` | host-to-provider adapters and codecs |
| `pkg/plugin/host/process` | process host and platform supervisors |
| `pkg/plugin/host/wasm` | WASM host and guest ABI |
| `pkg/plugin/tck` | lifecycle, registry, and host conformance checks |
| `pkg/policy` | `Hook`, `Decision`, `PathChecker`, path grants |
| `pkg/prompt` | `Template`, `ChatTemplate` |
| `pkg/retriever` | `Document`, `Retriever` |
| `pkg/sandbox` | `Sandbox`, `Spec`, `Result`, optional `Interpreter` |
| `pkg/scheduler` | schedule definitions and engine |
| `pkg/tool` | `Tool`, `Registry`, middleware, retry, gateway |
| `pkg/tool/jsonschema` | JSON Schema validator |
| `pkg/vfs` | `Backend`, entries, matches, optional executor |
| `pkg/vfs/localfs` | confined local-directory backend |
| `pkg/vfs/vfstools` | `fs.*` tools backed by a vfs backend |
| `pkg/toolcall` | tool-call parsing and markup stripping |

## Deprecated Aliases

The following paths were deprecated in `0.16.0`:

| Deprecated path | Canonical path |
| --- | --- |
| `pkg/output` | `pkg/toolcall` |
| `pkg/format` | `pkg/formatter` |
| `pkg/tool/schema` | `pkg/tool/jsonschema` |

PRAXOVELA migrated to the canonical paths in `0.16.0`. The aliases were removed
in Go `1.0.0`; the release note and migration line live in
`docs/project/status/version-compatibility.md`.

## Multilingual Projection

The Go surface in this inventory is the reference contract for the Python,
TypeScript, and Java Core implementations:

- `spec/parity.md` maps each exported package and contract type to its
  language-specific symbol.
- The Go API freeze is not widened by the Core implementations; a Core implementation may not add a contract
  capability that does not exist here.
- Go JSON tags, event type strings, stream kinds, and plugin envelope fields are
  wire contracts for every Core implementation, including the existing mixed casing such as
  `image_url`.
- Adding a language binding does not require a Go major release. Removing or
  renaming a wire field does.

See [Multilingual Core design](../../contributing/core-design.md).

## Compatibility Rules

See the [compatibility and deprecation policy](compatibility-policy.md) for
the full review and removal process.

- Additive exported changes are allowed in minor releases.
- Removing or changing an exported signature/field requires a major release
  after `1.0.0`.
- Interface additions require a major release unless the interface is
  documented as extensible.
- JSON tags on exported structs are part of the contract.
- Typed constant string values are part of the contract.

## Resolved Decisions

The decisions below record the historical Go 1.0 scope, not future Go v2 or
independent SDK release work.

1. `toolcall.ToolCall` keeps `Operation`, `Resource`, `Risk`, `Reason`, and
   `IdempotencyKey` in 1.0 as optional pass-through product metadata. The
   parser does not interpret them; removing them would break PRAXOVELA's
   product API. Revisit in 2.0.
2. `checkpoint.Message` deliberately stays a dependency-free serialization
   shape rather than aliasing `model.Message`.
3. `tool.Gateway` is the seam for product-owned external gateways such as
   a product gateway. `pkg/plugin/bridge` is the seam for `plugin.Host` implementations.
   Both package docs state the distinction.
4. The deprecated aliases are removed in `1.0.0`; PRAXOVELA already migrated in
   `0.16.0`.

## 1.0 Gate Checklist

Historical Go 1.0 evidence only; these checked items do not accept another SDK
or attest to a later release's assets, runtime coverage, or security review.

- [x] exported API inventory
- [x] every exported declaration has a doc comment
- [x] open questions resolved and documented
- [x] API diff review against `0.16.0`
- [x] compatibility and migration notes published
- [x] `0.16.0 -> 1.0.0` diff reviewed: only the three deprecated alias packages
  are removed; no other exported changes
- [x] framework threat model and security hardening (independent review pending)
- [x] external integrator example
- [x] SBOM/checksum/release-check tooling verified locally
- [x] Linux/Windows/macOS CI and race observed green (2026-10-18)
- [x] release published with SBOM/checksums (annotated tag; GPG signing unavailable)
