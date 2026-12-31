# PRAXO-CORE Contract Specification

`spec/` is the normative, language-neutral contract for the Python, TypeScript,
Java, and independent Core implementations listed in
[`languages.md`](languages.md). Go remains the reference implementation; its
source lives under `language/go` (`language/go/pkg/...`).

When this directory and the Go implementation disagree, that is a bug. The
specification is normative; Go is used to discover and verify it.

## Layout

```text
spec/
  SPEC_VERSION                  contract version, independent of Core versions
  README.md                     this file
  languages.md                  language tiers, status, and tags
  bridge.md                     process contract for shell and PowerShell bridges
  parity.md                     Go symbol -> Core symbol inventory
  parity/                       per-language inventories for newer Core implementations
  wire/                         active JSON envelopes, events, errors, schema, plugin contract
  vectors/                      active language-neutral behavior fixtures
  execution/                    active execution-correctness requirements, error catalog, and vectors
  contract-0.4.0/               supported 0.4.0 component fixtures (governance, configuration, delegation)
  contract-0.5.0/               active 0.5.0 execution-correlation profile fixtures and mappings
  portable-config/              shared praxo.config/v1 schema and parser fixtures
  testdata/                     legacy candidate fixtures used by existing tests (not active vectors)
  wire-0.2.0/                   frozen wire artifacts for the supported 0.2.0 contract
  vectors-0.2.0/                frozen behavior fixtures for the supported 0.2.0 contract
  vectors-0.3.0/                frozen vectors for the supported 0.3.0 contract
  wire-0.3.0/                   frozen wire artifacts for the supported 0.3.0 contract
  execution-0.3.0/              frozen execution errors and requirements for the supported 0.3.0 contract
  vectors-0.4.0/                frozen vectors for the supported 0.4.0 contract
  wire-0.4.0/                   frozen wire artifacts for the supported 0.4.0 contract
  execution-0.4.0/              frozen execution errors and requirements for the supported 0.4.0 contract
  release-records/0.4.0/        archived 0.4.0 activation, migration and review records (not runtime fixtures)
  release-records/0.5.0/        archived 0.5.0 activation, migration and review records (not runtime fixtures)
  contract-versions.json        active/supported/proposed contract catalog
  implementation-bindings.json  language-to-release-tag bindings per contract version
```

`release-records/` holds historical activation evidence only. Active and supported
contracts never resolve their vectors, wire, execution or component fixtures to
`release-records/` (or to a future `proposals/` directory); checks enforce that
isolation. New design proposals, if needed, add a `proposed` catalog entry with
an explicit `proposal` document instead of reusing historical records as fixtures.

Implemented:

- `wire/` event, error, JSON Schema, plugin, tool, model, and checkpoint
  contracts, including the process plugin JSON-Lines host. Entries marked `"wire": false` document Go/source projections and
  are not frozen cross-language wire.
- `vectors/` groups for agent loop, toolcall, JSON Schema, plugin, memory,
  event, stream, checkpoint, policy, context, and middleware
- Go runner and parity linter in `language/go/internal/spec`, run by CI job
  `spec-conformance`
- Python runner and parity check in `language/python/praxo/conformance.py`, run by CI job
  `python-conformance`

No additional wire files are currently planned. The checkpoint projection
records a persistence format to review and migrate; it is not a cross-vendor
transaction schema.

## Normative Rules

1. Wire names are frozen as they exist today. Do not normalize casing. `image_url`
   stays snake_case; `tenantId`, `workspaceId`, `runId`, and `sessionId` stay
   camelCase.
2. Wire names in released artifacts are frozen. Renaming or removing a field,
   changing its casing, type, or meaning, making an optional field required, or
   tightening validation is breaking for every Core implementation. Adding a
   field to a shared artifact in `spec/wire/` requires coordination and is
   breaking unless every shipped consumer is known to ignore unknown fields and
   still passes the existing vectors. The additive optional-field allowance for
   Go structs in the compatibility policy does not by itself authorize a shared
   wire addition.
3. A behavioral change requires a vector update. A backward-compatible
   behavioral change requires a minor release; a change to documented valid
   input, a documented default, or a promised behavior follows the
   [compatibility policy](../docs/project/status/compatibility-policy.md) and may
   require a major release or an explicit compatibility path.
4. A Core implementation may not implement a contract capability that the Go reference lacks.
5. Source APIs map one-to-one but use idiomatic names. They are not required to
   be name-identical.
6. Cross-Core dependencies and FFI are out of scope.

## Status Labels

Use the status words in the [contract and evidence status](https://github.com/axisvela/praxo-core/blob/main/docs/project/status/contract-status.md)
page. A design marked proposed does not change this specification. An
experimental profile may reference these contracts but cannot relax them.

## Versioning

- `SPEC_VERSION` starts at `0.1.0`; the current active contract is `0.5.0` (`0.4.0`, `0.3.0` and `0.2.0` are `supported`).
- Additive contract changes bump the minor version.
- Removing or renaming a wire artifact bumps the major version.
- `spec/vX.Y.Z` tags never move.
- Each Core implementation release declares the `SPEC_VERSION` it implements.

`contract-versions.json` distinguishes active, supported and proposed contracts.
The active `0.5.0` contract adds the execution correlation profile (trusted
snapshot/run/action/attempt identities, causal and domain references,
cross-process propagation codecs, strict W3C traceparent/tracestate handling and
product mapping fixtures). Its active component fixtures live in
[`contract-0.5.0/`](contract-0.5.0/README.md) and are bound by the `0.5.0` entry's
`"components": "contract-0.5.0"` field; `release-records/` never supplies active
contract fixtures.

`0.4.0` is `supported` on its frozen `vectors-0.4.0`, `wire-0.4.0`,
`execution-0.4.0` and `contract-0.4.0` snapshots and retains approval integrity/
final reauthorization, portable configuration/MCP declarations and governed
delegation scope. `0.3.0` is `supported` on its frozen `vectors-0.3.0`,
`wire-0.3.0` and `execution-0.3.0` snapshots. `0.2.0` remains `supported` on
`vectors-0.2.0` and `wire-0.2.0`.
`python -m scripts.checks.check_contract_isolation` verifies supported
version-scoped directory isolation and active `specVersion` labels.

Validate it with `python -m scripts.checks.check_contract_versions`. A proposed
entry cannot declare active vectors, wire, execution or components directories.
Version-specific runners select the catalog entry for their declared contract;
staged adoption requires isolated fixture selection and explicit
implementation/release bindings. Supported `0.2.0` artifacts retain their own
suite. Never relabel an unmigrated Framework Implementation by changing only the
global version.

`implementation-bindings.json` records the source release tags currently listed
in the language matrix plus prior release tags retained unchanged in their
original contract groups. Samples and bridges record their baseline contract
context, not independent Core conformance. Run
`python -m scripts.checks.check_implementation_bindings` to check matrix coverage
and runner inventory consistency.
Selection requires both implementation name and exact release tag; unknown
releases have no global fallback. This is release metadata, not permission for
candidate working-tree code to claim a published release's conformance.

Contract entries may bind a separate `wire` directory. Go reference wire checks
use that version's directory, and split-parity metadata is checked against the
implementation's exact release binding rather than the global active version.
API snapshot headers must describe the SDK's declared contract, not whichever
specification is currently active in the repository. These checks preserve old
contracts; they do not authorize candidate defaults or new release bindings.

## Running Vectors

Every Core implementation provides a runner that consumes its bound contract's vectors and reports
`{vector id, pass|fail, detail}`. CI fails on any mismatch for a released Core implementation.
The Go runner is the reference validation implementation. A disagreement requires
normative review; the runner does not override the specification.

A runner must fail on a missing required group, an empty group, an unknown
group, a version mismatch, or a duplicate vector ID. Reporting success while a
group was not discovered is not conformance. Required groups currently are
`agent-loop`, `checkpoint`, `context`, `event`, `jsonschema`, `memory`,
`middleware`, `plugin`, `policy`, `stream`, and `toolcall`; adding a group
requires updating each runner and its inventory gate.

See [Multilingual Core design](../docs/contributing/core-design.md) and the
[Core support policy](../docs/languages/support.md).

## License

MIT. See [LICENSE](../LICENSE).
