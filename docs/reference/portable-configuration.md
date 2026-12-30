# Portable Configuration Design

**Status: experimental prototype; not an active contract; 2026-12-12.** Go
(`internal/portableconfig`), Python (`praxo.portable_config`), and TypeScript
(`src/portableconfig.ts`), and Haskell (`Praxo.PortableConfig`,
`Praxo.PortableConfig.Assembly`) contain experimental loaders for the subset below. Nim,
D, V, OCaml, Zig, C, C++, Objective-C, Swift, and Delphi pilots live in
`language/nim/src/praxo/experimental/portable_shared_config.nim`,
`language/d/source/praxo/experimental/portable_shared_config.d`,
`language/v/praxo/experimental/portableshared/portable_shared_config.v`,
`language/ocaml/src/experimental/praxo_portable_shared_config.ml`,
`language/zig/src/portable_shared_config.zig`,
`language/c/src/portable_shared_config.c`,
`language/cpp/src/portable_shared_config.cpp`,
`language/objc/src/PraxoPortableShared.m`,
`language/swift/Sources/PraxoCore/Experimental/PortableSharedLoader.swift`, and
`language/delphi/src/portable_shared_config.pas`; they are internal and are not
package APIs. `cmd/praxo` prototype provides
`config validate` and `config check`; `run` is not
a supported CLI. These prototypes do not activate a contract, change
`SPEC_VERSION`, add an active vector group, publish a package, or certify
cross-language interchangeability.

For implemented source API forms, use the [Governance API guide](../guides/governance-api.md).
For existing requirements, use [Execution Contract Evolution](contract-evolution.md).

## Goal And Boundary

An application should be able to reuse one declarative agent definition across
compatible native implementations, selecting the implementation separately.
Compatibility means equivalent governance and execution obligations within a
verified capability intersection, not identical class names, model answers,
latency, scheduling, or native exception classes.

The first target is switching implementations for a **new run**. Moving an
in-flight execution, importing arbitrary native objects, migrating checkpoints,
and guaranteeing exactly-once effects are outside this proposal's initial scope.

| Concern | Design decision |
| --- | --- |
| Native constructors | Keep idiomatic and existing names; add thin configuration assembly rather than rename shipped APIs. |
| Native errors | Retain native exceptions, results, and causes; map public diagnostics through a reviewed error contract. |
| Validation timing | Standardize the new configuration-assembly boundaries, not every existing constructor's timing. |
| Agent loop | Keep each independent native implementation; do not route every language through the Go loop. |
| Legacy entry points | Keep documented migration behavior; a portable loader never falls back to a permissive entry. |
| Deployment | Keep implementation and artifact selection separate from the portable agent definition. |

The existing Go bridge is not this launcher. Native `Options`, provider profiles,
and application-specific Spring, Django, or Laravel settings are not portable
agent definitions either. A JSON-shaped tool or policy reference is not its
implementation.

## Layers

### Multiple Definitions, One Agent Each

Keep one `agent` per `praxo.config/v1` definition. A loader may assemble many
independent definitions; a host-owned service catalog selects them by authorized
`serviceId` and immutable effective revision. Do not add `agents`, `services`,
deployment settings, implicit inheritance, or includes to the current schema.
The catalog is not a portable definition or an accepted deployment syntax.

Bindings, policies, extensions, mutable state, and resource ownership must remain
isolated between assemblies, including same-name tools with different targets.
Preflight all required bindings and extension plans before installation or
activation. Invalid definitions cause zero installation/activation; later candidate
failures require bounded cleanup, not a promise to undo arbitrary remote effects.
Reload publishes only a fully prepared candidate and pins in-flight runs to the
previous revision until their resources can drain.

The [Configured Service Design](configured-service.md) defines the proposed
multi-service and common-client boundary. Its HTTP API and independent UI are
long-term, post-1.0/stable-baseline work, not active contracts or additional fields
in this proposal. Existing applications can embed native framework instances
directly without a loader, service, or UI; current configuration safety work does
not start that deferred service implementation.

### Assembly Layers

```text
portable definition                 deployment selection
  model, governance, tools, limits    implementation + exact installed artifact
                 \                 /
          parse and normalize without execution
                       |
          validate schema, versions and capabilities
                       |
          resolve trusted bindings and secret references
                       |
          build and freeze the effective assembly
                       |
          native run entry revalidates required controls
                       |
          native model/tool loop and effect boundaries
```

The portable layer belongs above native SDK assembly. Core must not import
optional adapters to implement it. A host supplies trusted adapter, policy,
tool, approval, and storage factories. A command-line launcher may translate
input and select a runtime but must not implement another agent loop.

## Proposed Definition

The following YAML is illustrative, not accepted input to an existing command.
`praxo.config/v1` is a proposed identifier, not a frozen or active version.

```yaml
apiVersion: praxo.config/v1
contractVersion: "0.3.0"
agent:
  model:
    adapter: openai-compatible
    model: example-model
    baseUrl: https://models.example.com/v1
    credentials:
      apiKeyEnv: PRAXO_API_KEY
  governance:
    policy:
      mode: required
      binding: policy.catalog-read.v1
    toolScope:
      mode: named
      names: [catalog.lookup]
  tools:
    - name: catalog.lookup
      binding: tool.catalog-lookup.v1
  limits:
    maxSteps: 8
  requirements:
    - final-tool-reauthorization
```

Every field and capability identifier above awaits schema review. In particular,
the file's contract request must match the selected artifact's declared release
binding; editing a version field cannot upgrade an installed SDK.

## Representation Rules

JSON is the proposed canonical data model. YAML is optional authoring syntax
only if it can produce exactly the same validated model. An initial JSON-only
prototype is preferable to inconsistent YAML parsers across SDKs. A launcher
can translate approved YAML to JSON for native implementations such as C without
introducing a YAML dependency into each SDK.

The schema review must specify these rules before implementation:

- UTF-8 input, bounded input size and nesting, and rejection of duplicate keys.
- Rejection of unknown fields, non-finite numbers, conflicting fields, and
  unknown mandatory capabilities; no silent ignore or automatic downgrade.
- Explicit integer ranges, with booleans not treated as integers, and portable
  numeric bounds rather than dependence on JavaScript or native integer width.
- Milliseconds for proposed duration fields; separate provider-call timeout,
  run deadline, and shutdown grace. Omission, zero, disabled, and unlimited must
  each have defined semantics rather than inherit SDK defaults.
- One reviewed default table. Native defaults must not change normalized input.
- No arbitrary expression evaluation, recursive environment interpolation,
  executable YAML tags, implicit object construction, or automatic file includes.
- If YAML is adopted, reject merge keys and ambiguous implicit scalar conversions;
  approve aliases and nesting behavior explicitly rather than inherit a parser's
  defaults.

Normalized configuration is still a definition, not an authorization decision
or a verified execution plan. A redacted diagnostic view is not an executable
substitute for a configuration containing secret references.

## Governance And Binding

| Portable intent | Required assembly behavior |
| --- | --- |
| Policy omitted or required binding absent | Reject before model requests or tool execution. |
| Explicit no-policy mode | Valid only if the trusted host permits it; it disables no other checks. |
| Scope omitted | Reject; never interpret omission as all tools. |
| Scope `none` | Expose and invoke zero tools. |
| Scope `named` | Resolve all names and permit only those names, subject to policy and approval. |
| Scope `all-registered` | Snapshot the portable assembly's declared tool bindings, not every tool available in the process. |
| Supplied policy denies or fails | Fail closed even when other controls are explicitly relaxed. |

For portability, the definition's tool declarations are the complete tool set
to bind for that assembly. Runtime-specific implicit built-ins cannot enter an
all-registered scope. Prefer named scope for deployments needing a readily
reviewable permission set.

Binding IDs resolve through a trusted registry, not arbitrary class names,
import paths, shell commands, scripts, or downloaded code. Each binding needs
an identity, a versioned input/output contract, supported operations, and
behavioral tests. Matching IDs alone do not prove equivalent authorization or
business behavior.

Resolve and bind actual policy/tool instances before freezing the assembly.
Later registration or same-name replacement cannot change that assembly's
execution targets. Rebinding requires a new assembly. Existing native behavior
must be evaluated against this obligation before claiming loader acceptance.

### Binding Protocol (prototype)

The prototype formalizes host bindings as follows:

- IDs are versioned: `<kind>.<name>.v<major>`, for example
  `tool.catalog-lookup.v1`.
- The host registers tool and policy implementations by ID and supplies a model
  factory for the configured adapter. Configuration references IDs only.
- A tool registration also declares the expected tool name; resolving it for a
  different declared name rejects.
- Duplicate IDs reject. Replacing a binding requires a new registry and a new
  assembly.
- The registry declares supported capabilities; a required capability absent
  from that set rejects before model or tool resolution.
- Registration never loads code, commands, paths, URLs, or modules from
  configuration.

This is an in-process prototype protocol. A cross-process or service binding
protocol, dynamic version negotiation, and packaged artifact verification are
not implemented.

Callbacks, closures, cancellation objects, event sinks, and persistent stores
remain host-owned dependencies. Shared service or process protocols can make
their bindings portable, but do not transform arbitrary native code into another
language. Optional transport and isolation guarantees require their own evidence.

## Capability Preflight

A future machine-readable manifest must identify the exact implementation and
artifact version, supported config and execution contracts, supported fields,
binding protocols, and the precisely defined capabilities it can enforce.
Source tags, maturity labels, and a global capability list are insufficient.

Capability declarations are evidence-linked claims, not self-attestation of
security. The trusted host establishes which artifact and bindings are loaded.
Do not trust a manifest path or executable supplied by an untrusted definition.

- Required incremental streaming cannot degrade into whole-body buffering.
- Required parallel execution cannot degrade into sequential batching.
- Required approval cannot disappear because its handler is unavailable.
- A sandbox interface cannot substitute for required filesystem/network isolation.
- Required cancellation, deadlines, token accounting, and retry/effect rules need
  precise semantics and tests, not similarly named fields.
- Unknown or unavailable mandatory capabilities reject before execution.

The initial portable subset should exclude context-estimation algorithms,
automatic recovery, and other features without comparable semantics. An
unsupported cell remains unsupported, not a passing test or an inferred fallback.

## Declarative Extensions (proposal)

A definition may declare optional, host-registered extensions without adding
arbitrary keys or executable references to the core shape. Extensions are
additive: they cannot weaken policy, widen tool scope, raise host limits, or
replace a core binding.

```json
"extensions": [
  { "id": "middleware.pii-redaction.v1", "config": { "mode": "mask" } },
  { "id": "memory.vector.v1", "required": false, "config": { "storeRef": "primary" } }
]
```

- `extensions` is optional; omission means none.
- Each entry needs a unique `id` of the form `<namespace>.<name>.v<major>`,
  for example `middleware.pii-redaction.v1`; order is preserved.
- `required` is optional and defaults to `true`.
- `config` is optional and must be a JSON object; the host-registered extension
  contract validates it. The core schema does not understand extension-specific
  fields.
- The trusted host resolves `id` to a versioned implementation and validator.
  Configuration never supplies class names, import paths, URLs, commands,
  scripts, or code.
- An unknown `required` extension rejects before model or tool effects. An
  unknown optional extension is skipped and recorded as
  `optional_extension_unsupported`; it produces no partial effect.
- Duplicate IDs, malformed IDs, non-object config, and inline secrets reject.
- Extensions are resolved and frozen with bindings; later registration or
  same-name replacement cannot change the assembly.
- Extensions cannot add tools, change scope, or alter authorization. Tool
  exposure still comes only from `agent.tools` and named/all-registered scope;
  authorization still comes from the policy binding.
- Extension diagnostics are redacted and do not echo config values, secrets, or
  native causes.

This deliberately differs from DeerFlow-style `use:` import paths, middleware
class paths, plugin code, and environment interpolation. Those suit a trusted
Python operator but not a portable definition consumed by many native runtimes.
The layering is borrowed; executable references are not.

C0 does not require extensions. A loader that supports no extension profile must
reject a definition containing required extensions rather than ignore them.

## MCP Servers (proposal, host-bound)

A definition may declare optional `mcpServers` entries whose implementations are
resolved by the trusted host; configuration never supplies commands, URLs,
secrets, or executable references:

```json
"mcpServers": [
  {
    "id": "calendar.calendar-read.v1",
    "transport": "host-bound",
    "required": true,
    "capabilities": ["tools.list", "tools.call"],
    "binding": "calendar.remote.v1"
  }
]
```

- `id` is a unique versioned stable identifier of the form
  `<namespace>.<name>.v<major>`; `binding` is a host-registered identifier.
- First proposal transport is `host-bound`; unsupported transports reject.
- `required` defaults to `true`. Missing/incompatible host binding or capability
  for a required server rejects before model or tool effects; an optional server
  is recorded as skipped with zero effect.
- Server capabilities are a closed enum (`tools.list`, `tools.call`, `tools.read`
  in this proposal) and must be supplied by the host binding.
- Go (`internal/portableconfig`) and Python (`praxo.portable_config`) prototypes
  implement this schema/semantics and binding preflight only. Shared fake-server
  handshake/list/call contract tests, real transports, cancellation/cleanup, and
  other implementation support remain pending and are not claimed.

## Validation And Diagnostics

| Stage | Responsibility and failure boundary |
| --- | --- |
| Parse | Decode bounded input; reject syntax, duplicate keys, and unsupported authoring features. |
| Schema and normalization | Validate fields, ranges, explicit governance intent, and reviewed defaults without instantiating services. |
| Implementation resolution | Select an installed trusted artifact and check exact config/contract support and required capabilities. |
| Binding | Resolve declared factories and secret references; reject absent or incompatible dependencies. |
| Assembly | Bind targets, apply trusted ceilings, and freeze effective configuration before returning a runnable handle. |
| Run entry and execution | Revalidate runtime controls; preserve final authorization, approval, cancellation, and effect-boundary checks. |

Pure validation must not call models, invoke tools, start plugin processes,
or probe external endpoints. Network and process probing, if later provided,
must be a separately named opt-in operation with documented side effects.

Diagnostics need a stable stage, reviewed public classification, and safe field
location. Keep native causes local. Never derive a stable code by parsing a
message, replace a primary failure with a reporting failure, or print credentials,
provider response bodies, raw arguments, or tenant data.

Configuration diagnostics require a reviewed mapping or a separately versioned
namespace. They must not silently rename existing SDK identities such as
`AGENT_ABORTED`, conflate it with `AGENT_CANCELLED`, or extend frozen event/wire
envelopes without coordinated compatibility review.

## CLI And Embedded Use

These are proposed command shapes, not implemented commands:

```text
praxo config validate --file agent.json
praxo config check --file agent.json --implementation java
praxo run --config agent.json --implementation java
praxo run --config agent.json --implementation python
```

`validate` would mean pure validation. `check` would additionally inspect trusted
local artifact and binding declarations without activating them. `run` would
resolve and execute an installed native implementation. A successful validate
or check must never be reported as runtime conformance or provider connectivity.

An embedded host uses the same parsing/normalization rules and injects its own
bindings. It need not launch a CLI subprocess. Mobile and restricted platforms
can support embedded loading without supporting process-based runtime selection.

CLI flags should remain small: input path, implementation selection, output
format, and explicitly reviewed typed overrides. No arbitrary `--set`, shell
interpolation of input, credential arguments, or automatic package installation
is proposed for the initial scope. stdout carries machine results and stderr
carries diagnostics under a separately reviewed exit-code contract.

## Overrides And Trust

The trusted host sets ceilings; neither a config file nor CLI flag grants its
own authority. Within those ceilings, the proposed ordinary-value precedence
is reviewed defaults, explicit file values, then approved typed CLI overrides.
Environment access is limited to declared references, not a hidden override
layer that automatically changes governance.

Permission sets are intersected with host grants. Numeric limits cannot exceed
host ceilings. A required host policy cannot be removed by no-policy mode. No
override can remove a required capability, approval obligation, or containment.
Report conflicting overrides rather than silently converting a deployment into
a weaker one.

Effective-config diagnostics must be redacted and explain field provenance.
Any future normalized-definition hash must define canonicalization and exclude
resolved secret values; it proves definition identity, not model reproducibility
or artifact trust.

## Versioning And Acceptance

Config syntax/version, execution `SPEC_VERSION`, SDK package version, binding
contract version, and launcher protocol version are distinct. Supported
combinations need explicit bindings and tests, not a global latest-version
fallback. Unknown versions reject; migration is explicit and inspectable.

No file under the active wire contract or existing vector groups changes merely
because this proposal exists. Future experimental schemas/fixtures must stay
isolated from active runner inventories until coordinated adoption is approved.
Existing constructors, exception types, and legacy behavior remain subject to
the [compatibility policy](../project/status/compatibility-policy.md).

Proposed acceptance obligations, not active spec symbols:

| ID | Required evidence |
| --- | --- |
| PC-01 | Identical JSON fixtures normalize equivalently, including defaults and rejected inputs. |
| PC-02 | Missing policy/scope reject; explicit none and independent opt-outs have positive and negative cases. |
| PC-03 | Late registration, same-name replacement, and source-option mutation cannot widen the frozen assembly. |
| PC-04 | Missing bindings, incompatible versions, and mandatory capability gaps reject before model/tool effects. |
| PC-05 | The selected language executes its native loop; fixture transcripts verify equivalent final tool authorization. |
| PC-06 | Error stage, public classification, field location, primary precedence, and privacy are comparable. |
| PC-07 | CLI and embedded assembly use the same normalized semantics; CLI cannot bypass host ceilings. |
| PC-08 | Isolated packaged consumers reproduce allow/deny and implementation switching without checkout fallbacks. |
| EXT-01 | Omitted/none/required/optional extension cases; unknown required rejects, unknown optional is recorded with zero effect. |
| EXT-02 | Duplicate or malformed IDs, non-object config, and inline secrets reject before execution. |
| EXT-03 | Extensions cannot widen scope, raise limits, replace policy, or add tools; the frozen assembly is stable after late registration. |
| EXT-04 | Extension config never loads code, paths, URLs, commands, or secrets; diagnostics are redacted. |

Use deterministic models and instrumented fake tools for comparisons. Compare
normalized governance, final authorized calls, effect counts, and classified
outcomes. Do not require equal generated run IDs, timestamps, incidental
concurrency ordering, or live-model text. SDK and platform evidence remains
specific; one implementation's success does not certify the others.

## Decisions Before Implementation

1. Approve the smallest portable feature subset and its required capability IDs.
2. Approve schema dialect, config versioning, numeric/default rules, and JSON-only
   versus YAML authoring support.
3. Approve binding identity, version matching, trusted runtime discovery, and
   same-name-replacement protection.
4. Approve error-stage/code mapping, validation side-effect boundaries, and CLI
   exit/output behavior.
5. Select a named consumer and compare at least two native implementations before
   broadening support claims or implementing the full language portfolio.
6. Approve the extension ID grammar, `required` default, config object shape, and
   whether `extensions` stays in `praxo.config/v1` or needs a new version.

The expected value is reusable governed definitions and comparable integration
tests across deployment choices. Configuration without these acceptance gates
would merely reproduce SDK differences in another format.

## Working Decisions (2026-12-10)

- First prototype consumer: a `catalog-read` reference consumer using a
  deterministic fake model, tool, and policy. It is not a product adoption claim.
- Go schema handling for the prototype: internal struct decoding plus semantic
  checks; no JSON Schema dependency. Full schema validation remains the Python
  reference.
- No public `pkg/...` API is added by the prototype; the Go implementation is
  internal.
- Trusted host bindings are resolved through an internal `Binder` interface by
  stable identifiers; the prototype provides only a reference binder and rejects
  unknown bindings or real provider adapters.
- The first comparison is Go and Python against the shared fixture manifest, plus
  source-level reference consumers that assert the same proposal configs for named
  allow, policy denial, late registration, and no-policy opt-in. A Go/Python
  transcript comparison runs in the core Go test job when Python is available
  and skips otherwise. A prototype launcher exists for `validate`/`check` and a
  reference-only `run` limited to built-in bindings and adapter `reference`; real
  provider adapters and host bindings are rejected, and it is not a supported
  CLI. Packaged consumers and proposal-only CI triggering remain the next gate.

## Entry Audit (2026-12-25)

- Legacy public `praxo.config/v1` loaders (`0.3.0`, including Python
  `praxo.portable_config` and Go `language/go/internal/portableconfig`) are a
  separate legacy entry: they only accept `0.3.0` documents and reject `0.4.0`
  documents, and are not the active `0.4.0` portable-configuration entry.
- Reconciled 2026-12-30 (superseding the 2026-12-25 counts): the active `0.4.0`
  `portable-configuration` (CONFIG4) and MCP4 component is publicly claimed by
  all 31 current Core source bindings (31 public release claims, bound to
  `0.4.0` on pushed source tags), alongside governance and governed delegation
  (DELEG4). Go, Python, TypeScript and Java expose public native entry points
  (`contract04`, `praxo.contract04`, `dist/contract04`,
  `portableconfig.Contract04`), and the other 27 current Core implementations
  also claim CONFIG4/MCP4 and DELEG4 for their current `0.4.0` bindings. The 12
  Bridge/Sample snapshots carry `0.4.0` tags without Core component claims, and
  the 6 planned entries have neither release tags nor contract bindings.
- These 31 `0.4.0` claimants have native configuration, MCP lifecycle and
  isolated packaged-artifact/omission evidence in their declared scopes.
  Haskell's legacy `Praxo.PortableConfig` prototype modules are a separate
  legacy surface from its claimed `0.4.0` component. MATLAB shares code verified
  under GNU Octave 11.3.0 (native MATLAB is unverified), and declared claims do
  not establish production acceptance.
- `cmd/praxo` adds prototype `config validate` and `config check`; a supported
  `cmd/praxo run` remains unimplemented and must not be treated as an available
  CLI command.
- Extension declarations remain proposal-only: no implementation publishes them
  as an accepted component yet.

## Working Decisions (2026-12-11)

- `cmd/praxo` adds prototype `config validate` and `config check`. `run` remains
  unimplemented. `check` reports required extensions as unsupported unless the
  selected implementation declares them; unknown optional extensions are skipped
  without effect.
- `language/python/praxo/portable_config.py` adds an experimental loader with the
  same parse/schema/semantics rules and a host `Bindings` protocol. It is not yet
  in the stable Python API snapshot and is not a packaged consumer.
- Extensions remain a proposal: no SDK publishes them and no artifact acceptance
  exists.

## Working Decisions (2026-12-12)

- Go, Python, TypeScript, and the Nim/D/V/OCaml/Zig/C/C++/Objective-C/Swift/Delphi
  pilots reject an unsupported
  `contractVersion` before binding resolution, apply the prototype default
  `maxSteps` of 8, and compare that effective value with the host ceiling.
- Configuration parsing rejects input over 1 MiB and nesting beyond 64 container
  levels. Limits apply to these prototype loaders, not to every implementation.
- Go re-validates an already decoded definition and requires an explicit host
  opt-in for no-policy mode. Binding failures use the `binding` stage and do not
  echo native causes. Go, Python, TypeScript, Rust, C#, Java, Nim, D, V, OCaml,
  C, Zig, Objective-C, Swift, and Delphi expose an optional model-with-hints
  binding that receives `baseUrl`, `apiKeyEnv`, and `timeoutMs`;
  the host decides how to select an endpoint or credential source, and the
  loader never reads the credential value or treats hints as authorization.
  Go, Python, TypeScript, Rust, C#, Java, C++, Nim, D, V, OCaml, C, Zig,
  Objective-C, Swift, and Delphi also expose an optional extension installer with
  `plan` -> `install` -> `activate`; validation performs no installation I/O.
  The Go reference can additionally verify the plan digest/provenance through
  an optional ExtensionVerifier before install; other hosts must do the same.
- Parsing/validation and assembly are split into separate files for review. The
  Nim, D, V, OCaml, Zig, C, C++, Objective-C, Swift, and Delphi pilots consume
  the shared proposal fixture manifest and add tests that a rejected definition
  does not call the model or tool binding. No public `pkg/...` API or active
  wire contract changes.
- A local-only service prototype under `language/go/tests/portable-config/service`
  demonstrates assembling one definition with host bindings and serving
  `POST /run`. It rejects non-loopback addresses and supports optional bearer
  authentication, per-run timeout, concurrent run limits, a local TLS entry, an
  atomic `Reload` API, polling `WatchFile`, and per-tenant routing with separate
  Services. Routing is not a process/memory sandbox; there is no filesystem-event
  reload, certificate management, or remote code loading, and it is not a
  supported service.
- These remain prototype behaviors. They do not complete registry artifact
  acceptance or production service hosting. The installer pilot list above does
  not establish preflight, candidate cleanup, multi-configuration isolation, or
  packaged service acceptance; those require separate evidence.

## Source Remediation (2026-12-13)

Go, Python, TypeScript, Java, C#, Rust, C, C++, Nim, D, V, OCaml, Objective-C,
Swift, Delphi, Ruby, PHP, Lua, Dart, Perl, Julia, R, Elixir, Erlang, and the
shared MATLAB/Octave module now collect every declared extension first, resolve
model/tool/policy bindings, and construct their native assembly before executing
installation, activation, or resolver callbacks. Missing required bindings,
unsupported later required extensions, and rejected plans therefore cause zero
extension effects. Go additionally verifies all plans before installing any.
The installer callback sequence changes from per-extension plan/install/activate
to all plans first, then ordered install/activate; planning must remain
side-effect-free.

Python, TypeScript, and the development-time Python reference validator reject
numeric overflow to infinity even inside extension objects/arrays; finite exponent
values remain accepted. An opt-in `strict-numeric` fixture profile records those
cases separately from the active manifest. Other parsers still require review
before an all-language claim. The Go service prototype now bounds request-body read time,
reads the body before admitting a run, and rejects oversized configuration files
before parsing; the reference validator and the Ruby, R, PHP, Lua, Perl, and
Erlang file entry points also bound the read before parsing or allocation.

An install/activate/resolver callback can still fail after earlier callbacks have
effects. Every installer-bearing experimental loader now exposes an optional
failure-cleanup hook: already activated values are cleaned up in reverse order,
cleanup errors do not replace the primary diagnostic, and final teardown remains
host-owned. The Go assembly report also exposes a one-shot release callback. The
local service prototype keeps generation refcounts, retires a replaced assembly,
and runs its release only after in-flight runs finish; this is prototype
ownership, not a cross-language lifecycle contract. Covered implementations are Go, Python, TypeScript, Java, C#, Rust,
C, C++, Nim, D, V, OCaml, Zig, Swift, Objective-C, and Delphi; Nim runtime
evidence is delegated to CI, and Swift cleanup is typechecked but XCTest remains
environment-gated.
Transactional rollback is not implemented, and other implementations still rely
on host-owned cleanup.
Local verification covered Go, Python, TypeScript, Java, C#, Rust, C, C++, D, V,
Delphi, Octave, Ruby, R, Julia, PHP, Lua, Dart, Perl, Elixir, Erlang, Zig,
OCaml, and Objective-C. Zig tests pass after supplying the policy context the
Zig agent requires; OCaml passes with `OCAMLLIB` set to the existing DkML bytecode
library; Objective-C passes after replacing a runtime-sensitive
`containsObject:` capability check with an explicit string comparison. Swift
sources typechecked with the assembled Windows SDK, but its XCTest suite still
requires macOS or a working MSVC link environment. Nim compiled, yet the local
environment removed the produced executable before it could run, so its runtime
cell remains unverified. These cells are not equivalent evidence levels. These
repairs do not activate a contract, publish an artifact, or start the deferred
post-1.0 configurable service/API/UI work.
