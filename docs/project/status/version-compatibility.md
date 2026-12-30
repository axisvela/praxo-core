# Compatibility

## Related Pages

- [Compatibility Policy](compatibility-policy.md) defines policy decisions.
- [Roadmap](../planning/roadmap.md) states public compatibility commitments.
- [Contract Status](contract-status.md) records the current implementation state.

## Versioning

- `v2` uses the `github.com/axisvela/praxo-core-go/v2` module path.
- v1 remains available for consumers that have not migrated.
- At the `2.0.0` migration, the exported API was functionally identical to v1.7.0; see
  [v2 migration](../release/migration-v2.md).
- `2.1.0` is additive outside `pkg/...`; the exported `pkg/...` API remains
  identical to `2.0.0`.
- `2.2.0` is additive outside `pkg/...`; the exported `pkg/...` API remains
  identical to `2.1.0`.
- `2.3.0` adds `SubagentManager.Wait` and `SubagentManager.Prune`; all other
  exported `pkg/...` declarations are unchanged.
- `2.3.1` is a patch release; the exported `pkg/...` API is identical to
  `2.3.0`.
- `2.3.2` is a patch release; the exported `pkg/...` API is identical to
  `2.3.1`.
- `2.3.3` is a patch release; the exported `pkg/...` API is identical to
  `2.3.2`. Changed final tool calls require fresh policy approval, and arguments
  must remain JSON-serializable when policy is enabled.
- `2.3.4` is a patch release; the exported `pkg/...` API is identical to
  `2.3.3`. Typed schemas reject null, `pattern` uses Go/RE2 regular expressions,
  and length limits count Unicode code points.
- `2.3.5` is a patch release; the exported `pkg/...` API is identical to
  `2.3.4`. Disabling a schedule waits for an in-flight dispatch to finish.
- `2.3.6` is a patch release; the exported `pkg/...` API is identical to
  `2.3.5`. Empty formatter commands return an error, formatter registry slices
  are copied, and `FormatAll` returns walk errors.
- `2.4.0` is an adoption-surface release; the exported `pkg/...` API is
  identical to `2.3.6`. It adds examples, a benchmark, and documentation but no
  API or behavior change in `pkg/...`.
- `2.5.0` adds the additive `pkg/conformance` package and hardens
  `pkg/vfs/localfs` path validation. Existing exported declarations are
  unchanged from `2.4.0`.
- `2.5.1` is a patch release; exported `pkg/...` declarations are identical to
  `2.5.0`. It corrects PII history redaction, execution cleanup, stream
  completion, scheduler/formatter behavior, and conformance gates.
- `2.5.2` is a security patch; exported `pkg/...` declarations are identical to
  `2.5.1`. Local VFS operations use rooted handles and reject absolute symlinks;
  use relative symlinks inside a workspace.
- `2.6.0` is a minor release; exported `pkg/...` declarations are identical to
  `2.5.2`. Go `pkg/agent` now reports every executed tool outcome before
  returning the first batch error; handlers must tolerate later successful
  notifications after a tool error.
- `2.7.0` is a minor release; exported `pkg/...` declarations are identical to
  `2.6.0`. It adds runnable long-running operation and integration recipes,
  published-package upgrade checks, and evidence updates, with no `pkg/...` API
  change.
- `2.8.0` is a minor release adding opt-in `RequirePolicy` and
  `RequireToolScope` guards, HITL and checkpoint examples, and a Go mirror. The
  exported `pkg/...` declarations gain two `agent.Options` fields; existing
  callers need no source changes.
- `2.9.0` is a minor release correcting the Go memory recall role. It changes
  model-request behavior but not the exported `pkg/...` API or shared wire
  shape; `api/2.9.0.txt` is identical to `api/2.8.0.txt`.
- `2.27.0` (source candidate; tag `go/v2.27.0` staged in source metadata and not
  created) adds the new `pkg/correlation` package and publishes the existing
  governed delegation engine as `pkg/agent/governeddelegation`; `contract04`
  re-exports it. It also removes the legacy ungoverned `SubagentManager` /
  `NewSubagentManager` declarations from `pkg/agent/delegation` and `pkg/agent`
  under the dated named removal exception in
  [compatibility policy](compatibility-policy.md#legacy-subagentmanager-removal-exception-2026-12-30).
  Shared delegation DTOs and `ErrSubagentUpdateUnsupported` remain; no other
  Go `v2` declaration is removed and no shared wire shape changes.

- Go remains on the `v2.x.y` module line. Independent SDKs version separately;
  each `0.x` SDK advances toward `1.0` through its own acceptance gates, not a
  synchronized framework-wide version change.
- PRAXOVELA product versions are independent.
- External consumers declare the supported framework range.
- For an independent `0.x` SDK, breaking changes require a minor bump and migration
  note before `1.0.0`; this is not the Go v2 compatibility rule.

### Version Streams and Tag Namespaces

PRAXO-CORE versions independent artifacts separately. A higher number in one
stream does not imply a higher number in another.

| Stream | Version source | Tag form | Example |
| --- | --- | --- | --- |
| praxo-core common part | `VERSION` | root `vX.Y.Z` | `v2.23.0` |
| Go reference core source | `language/go/VERSION` | `go/vX.Y.Z` in this monorepo | `go/v2.23.0` |
| Go reference core module | `language/go/VERSION` | `vX.Y.Z` on `axisvela/praxo-core-go` | `v2.23.0` |
| Contract specification | `spec/SPEC_VERSION` | `spec/vX.Y.Z` | `spec/v0.3.0` |
| Independent SDK | each implementation | `<language>/vX.Y.Z` | `python/v0.17.0` |
| Optional adapter | each module `go.mod` | `adapters/<name>/vX.Y.Z` | `adapters/mcp/v0.4.0` |

- Root `VERSION` and root `vX.Y.Z` tags version the praxo-core common part:
  shared documentation, repository automation, workflows, metadata, and the
  shared contract integration. A root tag does not imply a Go module version.
- Go source lives under `language/go/` and is tagged independently as
  `go/vX.Y.Z` in the canonical monorepo. The Go module
  `github.com/axisvela/praxo-core-go/v2` is published from the
  `axisvela/praxo-core-go` repository, whose module tags remain unprefixed
  `vX.Y.Z` because the Go module proxy requires that form.
- Root tags through `2.20.0` were also historical Go source tags. Existing tags
  are immutable; new Go source releases use the `go/` namespace so root tags
  and Go source tags cannot be confused.
- The contract is versioned independently and can advance without a Go release.
  Every active `SPEC_VERSION` has a matching `spec/vX.Y.Z` tag.
- Registry versions can lag source tags; the language matrix records the current
  source tag and registry status for each implementation.
- `python -m scripts.checks.check_version_tags` validates the root, Go source,
  and contract tag namespaces against `VERSION`, `language/go/VERSION`,
  `SPEC_VERSION`, and registry metadata; `--no-tags` validates the files
  without requiring local tags.

No single product version is implied. Use `spec/implementation-bindings.json`
to map an SDK source release to the contract version it implements.

### Documentation Versioning

Public documentation is not independently semantically versioned. The site
builds from `main` and describes the current source. Per-version behavior is
recorded by:

- `docs/releases/X.Y.Z.md` release notes for the Go core;
- the language matrix and release index for SDK versions and registry status;
- `spec/SPEC_VERSION` and this compatibility matrix for contract versions.

When older installed versions must remain supported, add dated documentation
snapshots or a version selector instead of a `docs/vX.Y.Z` stream; a
documentation version carries no compatibility contract of its own.

## Memory Recall Change in 2.9.0

Go `2.9.0` moves `Recall` results from the system role to a user data block,
using the fix first recorded at `73da5139`. Published `2.8.0` does not include
this change. No public API or shared wire shape is added; other SDKs require
their own behavior audit.

Consumers using recall should review model-request snapshots and any custom
compaction that depends on message roles. Stored records need no rewrite:
missing source metadata is shown as `unknown`, and recalled records remain
untrusted regardless of a stored trust label. Keep trusted application
instructions separate from recalled content; do not restore system authority
for model or external text. This removes a role elevation, not all prompt
injection. Applications that require a stricter boundary should use
application-owned context assembly or disable automatic recall.

## Consumer Matrix

| Consumer | Expected integration |
| --- | --- |
| PRAXOVELA | embeds framework primitives; remains AGPL |
| AKROVELA | embeds framework primitives through a product-owned adapter; remains AGPL |
| external products | direct interface implementations |

## API Stability

CI and releases are verified with Go `1.26.11`. The root module's `go 1.25.0`
directive is a language/module minimum, not the tested security baseline or the
minimum for every independent adapter. Use the recommended toolchain for the
quickstart, adapters, and published consumer checks.

Exported interfaces are the stable surface. Concrete adapters and internal
helpers may change between minor versions.

Historical Go migration: canonical package paths added in `0.16.0` are `pkg/toolcall`, `pkg/formatter`,
and `pkg/tool/jsonschema`. The previous paths (`pkg/output`, `pkg/format`,
`pkg/tool/schema`) are deprecated aliases. PRAXOVELA migrated in `0.16.0`;
the aliases were removed in Go `1.0.0` as tracked in
[API freeze inventory](api-stability.md).

The frozen plugin v1 surfaces are:

- Manifest v1 (`pkg/plugin.ParseManifest`)
- contract kinds and the `Host.Invoke` boundary
- the lifecycle transition table
- the guarded `AdapterRegistry`
- process/WASM wire envelopes
- the contract-level TCK

Materialization, signature verification, SBOM/evidence, trust stores, and
rolling updates are product-owned and may evolve independently.

See the [compatibility and deprecation policy](compatibility-policy.md) for
the covered surface, additive-change rules, deprecation window, and optional
module versioning.

## Multi-language Core Compatibility

Python, TypeScript, and Java Core implementations share the contract in `spec/` and version
independently. Their compatibility rules are:

- The wire contract is identical across languages. Renaming a JSON field,
  event, stream kind, or plugin envelope field is breaking for every Core implementation.
- Source APIs map one-to-one but use idiomatic names per language.
- A Core implementation declares the `spec/SPEC_VERSION` it implements.
- No Core may implement a contract feature that the Go reference lacks.
- Core versions do not imply a Go module version, and vice versa.

The Go surface remains covered by the `v2` rules above. Multilingual Core implementations are
additive packages and do not change the Go module path or the `pkg/...` freeze.

See [Multilingual Core design](../../contributing/core-design.md) and the
[Core support policy](../../languages/support.md).

## Compatibility Tests

Each consumer should maintain:

- compile-time interface conformance
- a smoke test for the agent loop
- a policy-denial test
- an event-sink test
- a memory-adapter test where used
- plugin host conformance through `pkg/plugin/tck` where used
