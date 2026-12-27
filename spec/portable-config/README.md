# Portable Configuration Shared Schema And Parser Fixtures

**Status: shared schema and parser fixtures for the active `0.4.0` configuration component; legacy `0.3.0` loaders remain experimental (moved from the retired proposals directory on 2026-12-25).**

The [0.4.0 active specification](../contract-0.4.0/README.md) includes portable
configuration and host-bound MCP declarations, including strict nested numeric
validation, preflight, immutable binding and teardown requirements. The active
`spec/contract-0.4.0/config-manifest.json` derives its 40 version-isolated
`0.4.0` cases by byte replacement over the source files in this directory.
Existing experimental `0.3.0` loaders and their historical fixture evidence do
not by themselves establish full `0.4.0` acceptance.

This directory is the shared schema and parser fixture set for the
[Portable Configuration Design](../../docs/reference/portable-configuration.md).
Go, Python, and TypeScript have experimental loaders over this shared subset.
Nim, D, V, OCaml, Zig, C, C++, Objective-C, Swift, and Delphi pilot loaders
live in
`language/nim/src/praxo/experimental/portable_shared_config.nim`,
`language/d/source/praxo/experimental/portable_shared_config.d`,
`language/v/praxo/experimental/portableshared/portable_shared_config.v`,
`language/ocaml/src/experimental/praxo_portable_shared_config.ml`,
`language/zig/src/portable_shared_config.zig`,
`language/c/src/portable_shared_config.c`,
`language/cpp/src/portable_shared_config.cpp`,
`language/objc/src/PraxoPortableShared.m`,
`language/swift/Sources/PraxoCore/Experimental/PortableSharedLoader.swift`, and
`language/delphi/src/portable_shared_config.pas` and consume this fixture
manifest; they are internal and are not package APIs unless a language
separately exports its `0.4.0` contract entry point.

This directory was moved from the retired `spec/proposals/` location to
`spec/portable-config/` on 2026-12-25. It is not a `vectors/` directory and its
historical `0.3.0` fixture evidence is not promoted. Contract selection is bound
by `spec/contract-versions.json` and `spec/implementation-bindings.json`; active
`0.4.0` component manifests are in `../contract-0.4.0/`.

## Files

| File | Purpose |
| --- | --- |
| `v1.schema.json` | Draft JSON Schema 2020-12 for the `praxo.config/v1` shape. |
| `example.catalog-read.json` | A single valid example definition. |
| `valid/*.json` | Additional valid examples, including `all-registered` scope. |
| `parse/*.json` | Parse-stage examples: bad JSON, duplicate keys, trailing data, non-object, invalid UTF-8, and non-finite numbers. |
| `invalid/*.json` | Schema-invalid examples; each violates a schema rule. |
| `semantics/*.json` | Schema-valid examples rejected by cross-field semantic checks. |
| `fixtures/manifest.json` | Language-neutral case list with expected stage and code. |
| `fixtures/manifest.schema.json` | Draft schema for the fixture manifest itself. |
| `strict-numeric/manifest.json` | Opt-in strict-numeric profile for nested non-finite rejection; separate from the active fixture manifest. |

## Assumptions (working defaults, adjustable)

The [configured service design](../../docs/reference/configured-service.md)
keeps one `agent` per definition. Multiple definitions may be independently
assembled and selected through a host-owned service catalog; that catalog is not
part of `v1.schema.json`. A shared HTTP API, configurable service, and independent
UI remain separate long-term proposals after the applicable 1.0/stable entry gate,
not prerequisites for direct native embedding. Multi-configuration binding isolation, complete dependency
preflight before installation/activation, candidate cleanup, and revision-pinned
runs require their own evidence; existing fixture success does not prove them.

These are working defaults for review, not frozen decisions:

1. JSON is the canonical data model; YAML authoring is not part of this proposal.
2. The initial field subset is model binding, policy, explicit tool scope,
   declared tools, `maxSteps`, and required capability IDs.
3. Duration fields are integer milliseconds.
4. Bindings are stable IDs resolved by a trusted host registry, not class names,
   import paths, URLs, or commands.
5. Credentials are references (for example an environment variable name), never
   inline secrets.

## What The Schema Does Not Enforce

JSON Schema alone cannot express the full contract. A consuming loader still
must enforce, before any model request or tool execution:

- Policy is explicitly configured as `required` or `none`; omission rejects.
- A policy binding is present whenever policy mode is `required`.
- `mode: none` for policy is only valid when the trusted host permits it.
- `toolScope.mode: named` names are unique, non-empty, and all declared in
  `agent.tools`.
- `toolScope.mode: all-registered` binds only the declared `agent.tools`, never
  every tool available to the runtime.
- Tool `name` values are unique across `agent.tools`.
- Every `binding` is a stable identifier, not a URL, path, class name, or command.
- Every `binding` resolves to an installed, compatible, trusted implementation.
- Every `requirements` entry is supported by the selected artifact; unknown or
  unavailable mandatory capabilities reject.
- `contractVersion` matches the selected artifact's declared release binding.
- Assigned permissions are intersected with host ceilings.

A schema-valid document is a definition, not an authorization decision, an
installed artifact, or evidence of runtime capability.

## Fixture Protocol

Any future loader comparison should consume `fixtures/manifest.json` rather than
hand-maintaining expectations per language:

1. Resolve `file` relative to this proposal directory.
2. Apply `hostAllowNoPolicy` (default `false`) to the trusted host policy.
3. If `valid` is `true`, the loader reports no diagnostics.
4. If `valid` is `false`, the loader reports at least every `(stage, code)` in
   `expect`; additional diagnostics are allowed but must not hide a miss.
5. Compare stage and code only, never human message text.
6. Diagnostic output must not include credentials, provider bodies, or raw values.
7. A loader that cannot perform a required semantic check reports the case as
   unsupported, not passed.

The stage vocabulary is `parse`, `schema`, and `semantics`. A stage name is a
fixture convention, not an active wire contract. The manifest file is itself
validated against `fixtures/manifest.schema.json`.

## Strict Numeric Profile (opt-in)

`strict-numeric/manifest.json` is separate from `fixtures/manifest.json`. It
contains valid-shape definitions whose extension config nests a numeric value
that overflows to infinity. Only implementations that declare nested non-finite
rejection (currently Python, TypeScript, and the reference validator) must pass
these cases with `parse`/`CONFIG_JSON_INVALID`; ordinary finite exponent values
remain valid. A loader that does not reject such values must not claim this
profile. This is shared fixture evidence; active `0.4.0` vectors are applied by
the version-isolated `config-manifest.json` in `../contract-0.4.0/`.

## MCP Binding Profile (Partial)

`mcpServers` declarations use host-bound binding fields: `id`, `transport:
host-bound`, optional `required`, `capabilities`, and `binding`. Declarations
never carry commands, URLs, headers, or secrets. A trusted host resolves the
binding and supplies matching ID, binding, capabilities, and any host-owned
value; missing or mismatched required bindings reject before model/tool effects.
Optional unresolved servers are recorded as skipped.

The shared fake stdio and loopback HTTP servers are
`fixtures/fake_mcp_server.py` and `fixtures/fake_mcp_http_server.py` with the
language-neutral contract in `fixtures/mcp-fake-server-contract.json`. Go and
Python contract tests use the same fixtures for handshake, `tools/list`,
`tools/call`, binding resolution, missing-binding refusal, stdio timeout
cancellation notification, process cleanup, and loopback HTTP session/DELETE
cleanup. The shared manifest also covers duplicate MCP server IDs, URL-like
bindings, unsupported transports/capabilities, and inline command rejection.
Optional MCP implementation cases live in `fixtures/mcp-manifest.json` so the
common manifest stays consumable by implementations that do not yet support
host-bound MCP declarations. This is fake-server evidence, not live MCP or
production transport interoperability evidence.

## Local Check

A development-time reference validator lives in
`scripts/validation/portable_config.py`. It parses and validates only; it does
not create an Agent, call a model, invoke a tool, start a process, or perform
network I/O. It is not an SDK runtime or a runner for the active contract.

```text
python -m scripts.validation.portable_config example.catalog-read.json
```

The reference validator reports schema diagnostics plus the semantic checks the
schema cannot express (declared named-scope tools, unique tool names, and
host-permitted no-policy mode). `fixtures/manifest.json` is the language-neutral
list of expected outcomes; `scripts/validation/test_portable_config.py` checks
that the reference validator matches it, that every fixture appears in the
manifest, that duplicate JSON keys are rejected, and that diagnostics do not echo
input values. These examples are not themselves active conformance vectors; the
`0.4.0` component fixtures in `../contract-0.4.0/` select the version-isolated
cases.
