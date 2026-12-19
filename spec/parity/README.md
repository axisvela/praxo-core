# Per-Language Parity Inventories

`spec/parity.md` remains the inventory for the original core languages. New
languages add a file here.

Each file declares:

```text
- Tier: core | wire | bridge | sample
- SPEC_VERSION: <contract version>

| Go symbol | <Language> symbol | Status | Phase |
```

Status values: `planned`, `partial`, `parity`, `n/a`.
Phase values: `P1`, `P2`, `P3`, `P4`, `n/a`.

Rules:

- A `parity` row must name a language symbol.
- Every Go symbol must exist in `api/<version>.txt`.
- A language may declare no rows while it is planned.
- The Go linter validates structure; the language Core validates behavior with
  `spec/vectors`.

## Optional Go Reference Surfaces

The Go reference contains optional host and integration surfaces that are not
part of the shared Core contract. They include `pkg/vfs`, `pkg/vfs/localfs`,
`pkg/vfs/vfstools`, `pkg/sandbox`, `pkg/plugin/bridge`, `pkg/plugin/host/wasm`,
`pkg/agent/evaluation`, `pkg/prompt`, `pkg/flow`, `pkg/formatter`,
`pkg/scheduler`, and `pkg/httpclient`, plus Go-specific adapters such as A2A,
multiagent, and workspace.

These surfaces are demand-driven. A Core implementation may leave them planned
or omit them when its runtime does not support the capability or no consumer
needs it; an unsupported optional surface is a documented scope choice, not a
contract-conformance failure or a universal parity debt. Core parity priorities
are the shared contract gaps (for example JSON Schema, tool registry metadata,
stream/parallel hooks, execution outcome/deadline evidence, and exporter
privacy) and provider adapters used by the implementation.

`pkg/conformance` and `pkg/plugin/tck` are Go-only harnesses (status `n/a`), not
parity gaps.
