# Release Overview


Core `2.24.0` is the current framework release. Root common part `2.24.0` is the current GitHub Latest Release (tag `v2.24.0`),
while Go source and the Go module mirror `axisvela/praxo-core-go` are published at
`2.26.0` (`go/v2.26.0` in this monorepo and module tag `v2.26.0`). Review the notes
for the version you are adopting and follow the
[compatibility policy](../project/status/compatibility-policy.md).
Core and adapter versions are independent; see [Core support](../languages/support.md)
and the [adapter directory](../integrations/index.md).

Root `VERSION` and root `vX.Y.Z` tags version the praxo-core common part; Go
source releases use `go/vX.Y.Z` in this monorepo. The `2.20.0` source release
moved the Go reference implementation to `language/go/` and the module path
`github.com/axisvela/praxo-core-go/v2` remains unchanged. The optional KELIVELA
module's standalone publication gap and removed-provider migration remain
separate from the root release.

GitHub **Latest Release** is reserved for the root praxo-core common-part
release (`vX.Y.Z`). Go source releases use `go/vX.Y.Z` in the monorepo; Go
module releases live in `axisvela/praxo-core-go`. Language and adapter releases
must not replace the root Latest entry. Use the
[Language Release Index](../languages/registry-status.md) for registry versions
and the [implementation directory](../languages/index.md) for source tags and
declared capability scope. Publication order does not imply a shared version.

| Core version | Release notes |
| --- | --- |
| 2.24.0 | **released** [Contract 0.4.0 activation and scoped governance, config, delegation](2.24.0.md) |
| 2.27.0 | **prepared** [Prepared source notes: execution correlation package and public governed delegation engine](2.27.0.md) |
| 2.26.0 | **Go source/module published** [Chinese README rollout and language releases](2.26.0.md) |
| 2.25.0 | **source tagged** [Public configuration/MCP and delegation facades; 0.4.0 delivery snapshots](2.25.0.md) |
| 2.23.0 | **released** [Governance proposal, Skill trust, and portable config MCP](2.23.0.md) |
| 2.22.0 | **released** [Bounded event redaction and OTel metrics projection](2.22.0.md) |
| 2.21.1 | **source tagged** [Release artifact path fix and Go source patch](2.21.1.md) |
| 2.21.0 | **source tagged** [Portable pattern, cancellation, and execution convergence](2.21.0.md) |
| 2.20.0 | **released** [Go module migration and mirror publication](2.20.0.md) |
| 2.19.1 | **source tagged** [Release alignment and runtime fixes](2.19.1.md) |
| 2.19.0 | **source tagged** [Core gap completion and execution evidence](2.19.0.md) |
| 2.18.0 | **source tagged** [Security and code-quality hardening](2.18.0.md) |
| 2.17.0 | **source tagged** [Portable configuration hardening and release automation](2.17.0.md) |
| 2.16.0 | [Portable configuration loader](2.16.0.md) |
| 2.15.0 | **source tagged**; [Contract 0.3.0 activation and governed execution](2.15.0.md) |
| 2.14.0 | [KELIVELA boundary and root behavior fixes](2.14.0.md) |
| 2.13.0 | [Approval-bound execution, redirects, and plugin boundaries](2.13.0.md) |
| 2.12.0 | [VFS limits, scheduler async control, and middleware fixes](2.12.0.md) |
| 2.11.3 | [Scenario tutorial and reference-application README](2.11.3.md) |
| 2.11.2 | [Registry evidence and release metadata refresh](2.11.2.md) |
| 2.11.1 | [Go reference README correction](2.11.1.md) |
| 2.11.0 | [Reference applications and examples layout](2.11.0.md) |
| 2.10.0 | [Streaming and process plugin hosts](2.10.0.md) |
| 2.9.0 | [Memory recall trust boundary](2.9.0.md) |
| 2.8.0 | [Safe defaults, HITL, and checkpoint examples](2.8.0.md) |
| 2.7.0 | [Long-running operations and integration recipes](2.7.0.md) |
| 2.6.0 | [Verified consumer path and execution correctness evidence](2.6.0.md) |
| 2.5.2 | [Rooted VFS and governed reference evidence](2.5.2.md) |
| 2.5.1 | [Security and behavior corrections](2.5.1.md) |
| 2.5.0 | [Conformance package and VFS hardening](2.5.0.md) |
| 2.4.0 | [Streaming quickstart, MCP examples, and recall benchmark](2.4.0.md) |
| 2.3.6 | [Formatter runtime and mutable-state fixes](2.3.6.md) |
| 2.3.5 | [Scheduler in-flight dispatch handling](2.3.5.md) |
| 2.3.4 | [JSON Schema semantics and HTTP failure tests](2.3.4.md) |
| 2.3.3 | [Final tool authorization and release gates](2.3.3.md) |
| 2.3.2 | [Changes and upgrade guidance](2.3.2.md) |
| 2.3.1 | [Changes and upgrade guidance](2.3.1.md) |
| 2.3.0 | [Changes and upgrade guidance](2.3.0.md) |
| 2.2.0 | [Changes and upgrade guidance](2.2.0.md) |
| 2.1.0 | [Changes and upgrade guidance](2.1.0.md) |

See the [complete changelog](https://github.com/axisvela/praxo-core/blob/main/CHANGELOG.md)
for earlier history and the [release requirements](../project/release/releasing.md) for
artifact verification.
