# Security Policy

PRAXO-CORE is a framework, not a product. Signature trust, tenant policy,
credential storage, and plugin materialization belong to the embedding product
(PRAXOVELA) or the external integrator.

## Supported Versions

| Version | Support |
| --- | --- |
| `2.27.x` | current release line for the Go reference source stream (source `2.27.0`, source tag `go/v2.27.0` staged in source metadata and not created; latest published module `v2.26.0` with tag `go/v2.26.0` and module tag `v2.26.0`); the latest published root common-part release line is `2.24.x` (`2.24.0`); use the latest patch |
| older `2.x` | upgrade to the current patch line |
| `1.x` and `0.x` | legacy; migrate to v2 for current fixes |

This table covers the Go reference Core. Independent SDK versions and recorded
registry availability are listed in [language support](docs/languages/support.md).
A newer source tag does not establish that a registry artifact contains its fixes
or that independent security acceptance is complete.

## PHP Runtime Advisory

PRAXO-CORE does not bundle PHP or Brotli. On Windows, use PHP `8.2.35-1`,
`8.3.36-1`, `8.4.27-1`, `8.5.12-1`, or newer patched builds; these builds
include Brotli 1.2.1 and fix CVE-2026-111497, an out-of-bounds write in Brotli
decompression. Linux
distributions and containers may provide equivalent backports; verify their
advisory status before deployment.

## Reporting a Vulnerability

Do not open a public issue for a vulnerability. Use the repository's private
security advisory feature:

`https://github.com/axisvela/praxo-core/security/advisories/new`

Include the affected package, version, a minimal reproducer, and the impact.
Reports are handled on a best-effort basis; no response or backport SLA is promised.

## Scope

In scope:

The Go Core paths below are relative to the repository root (the Go module lives under `language/go/`):

- `language/go/pkg/plugin` and `language/go/pkg/plugin/host/{process,wasm}`
- `language/go/pkg/policy` path containment
- `language/go/pkg/toolcall`, `language/go/pkg/plugin/manifest`, and `language/go/pkg/tool/jsonschema` parsers
- `language/go/pkg/agent` policy/tool enforcement
- `language/go/pkg/httpclient` transport behavior

Out of scope for this repository:

- PRAXOVELA product wiring, signature trust stores, tenant policy, and
  materialization
- third-party provider or sandbox implementations
- prompt-injection content that is correctly denied by policy

See [security model](docs/security/index.md) for the framework threat model
and known limitations, [plugin trust and SBOM](docs/security/plugin-trust.md)
for the product-owned plugin verification and SBOM handoff, and
[docs/containment-review.md](docs/security/containment.md) for the internal control
map and residual risks. The containment review is not independent sign-off.
