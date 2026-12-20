# Workspace and Session Contract (Evaluation)

**Status:** evaluation draft, 2026-10-24. This page is not an API commitment. It
records the problem, candidate shape, provider questions, and the criteria for
promoting a contract into `pkg/`.

## Run the workspace checks

From the repository root, run the two Go modules separately:

```sh
(cd adapters/workspace && GOWORK=off go test -v ./example)
(cd adapters/kelivela && GOWORK=off go test -v ./...)
```

The [workspace example](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace/example)
uses an in-memory provider to check command results, file transfers, attach and
close. The [KELIVELA client adapter](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/kelivela)
uses a local HTTP fixture to check the same operations across the service
boundary. Its `CleanupDestroy` policy requests destruction and waits for
confirmation, while `CleanupDetach` leaves the sandbox running.

Neither test needs provider credentials. For the direct E2B test described in
[issue #10](https://github.com/axisvela/praxo-core/issues/10), see the
[historical adapter and its test instructions](https://github.com/axisvela/praxo-core/tree/524278e0dd51748c8477b5bf5d756dfa66d8d83c/adapters/workspace/e2b)
at the revision immediately before the [migration to KELIVELA](https://github.com/axisvela/praxo-core/commit/23fc768ff359a1b67592631085d2d0081ad74e41).
Live provider verification now belongs to the KELIVELA service.

## Why Evaluate This

PRAXO-CORE currently separates two seams:

| Seam | Contract | Current use |
| --- | --- | --- |
| Virtual filesystem | `vfs.Backend` | Read, write, list, glob, grep, delete |
| Command execution | `vfs.Executor` | Optional shell execution on a VFS backend |
| Sandbox | `sandbox.Sandbox` | One `Run(ctx, Spec, command)` call |
| Interpreter | `sandbox.Interpreter` | Optional in-process script evaluation |

That is enough for stateless execution and local workspaces. Remote sandbox
services such as E2B, OpenSandbox, or CubeSandbox add a lifecycle:

```text
create or attach -> execute -> upload/download -> pause/resume -> close
```

Deep Agents models this as a pluggable backend protocol, with a sandbox backend
that adds execution. PRAXO-CORE should learn from that shape without copying
LangGraph state, a graph runtime, or a provider SDK.

The gap is not "more sandbox providers". The gap is a provider-neutral session
contract that can be verified against at least two implementations.

## Requirements

1. **Stateful lifecycle.** Create or attach to a session, run multiple commands,
   transfer files, and close it. Pause, resume, and snapshot are optional
   capabilities, not required methods.
2. **Composition over duplication.** A session should expose the existing
   `sandbox.Sandbox` and `vfs.Backend` behavior without redefining them.
3. **No provider leakage.** The public contract contains no E2B, OpenSandbox, or
   CubeSandbox types, credentials, endpoints, or control-plane fields.
4. **Caller-owned auth and tenancy.** Products pass credentials and tenant
   context through adapter configuration, never the core contract.
5. **Context and timeouts.** Every operation accepts `context.Context`; timeout
   and cancellation are observable and do not leak sessions.
6. **Error mapping.** Missing sessions, unsupported capabilities, policy
   failures, and provider errors are distinguishable.
7. **No control plane.** Pooling, image catalogs, snapshots, network policy,
   quotas, billing, multi-tenant isolation, audit, and SLAs are product-owned.
8. **Conformance.** A shared check suite must run against fakes and at least two
   live providers before promotion.

## Candidate Shape

The following is a design sketch, not an exported API.

```go
package workspace

type Spec struct {
    Image     string
    WorkDir   string
    Env       map[string]string
    Timeout   time.Duration
    Metadata  map[string]string
}

type Session interface {
    ID() string
    sandbox.Sandbox
    vfs.Backend
    Upload(ctx context.Context, path string, data []byte) error
    Download(ctx context.Context, path string) ([]byte, error)
    Close(ctx context.Context) error
}

type Provider interface {
    Create(ctx context.Context, spec Spec) (Session, error)
    Attach(ctx context.Context, id string) (Session, error)
}

type Pauser interface {
    Pause(ctx context.Context) error
    Resume(ctx context.Context) error
}
```

Alternatives to evaluate:

- **Embedding vs composition.** Embedding `sandbox.Sandbox` and `vfs.Backend` is
  convenient but forces every session to support both. Returning `Files()`
  and `Sandbox()` accessors is more flexible but less ergonomic.
- **Optional capabilities.** Pause/resume should be a separate interface, not a
  method that fails at runtime. The same applies to snapshots and port access.
- **Session identity.** Decide whether `ID()` is provider-local, globally unique,
  or opaque. Products must not parse it.
- **Attach semantics.** Attach may be unsupported, may require the same caller
  identity, or may resume a paused session. These are different capabilities.
- **File transfer.** Upload/download may be required for providers whose VFS
  operations are expensive or asynchronous. Do not assume they are cheap.
- **Resource and network policy.** Keep them in adapter configuration until two
  providers show a stable common subset.

## Runtime Profiles

The seams above can be composed into explicit runtime profiles. This is an
evaluation direction, not a `pkg/` API.

| Profile | Files | Commands | Isolation |
| --- | --- | --- | --- |
| State | In-memory or run-scoped `vfs.Backend` | None | None; data only |
| Local | `localfs` | Optional `vfs.Executor`, explicitly enabled | None; policy-gated host access |
| Sandbox | Workspace session or provider VFS | `sandbox.Sandbox` or session | Provider-dependent; verify the claim |

A profile should expose capabilities and trust metadata, not infer security from
a backend type. In particular, a backend that happens to implement
`vfs.Executor` should not silently add an execution tool when the profile does
not grant it. The evaluation `Tools` helper validates the profile first and
returns an error for invalid configuration; it does not fall back to a partial
or executable tool set. The implementation lives in
[`adapters/workspace/profile`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace/profile).

Do not collapse state, local filesystem, and sandbox into one core `Backend`
interface. Their authorization, lifecycle, failure, and isolation semantics are
different.

This repository retains the shared contract, fake, profile composition, and
Agent integration tests. OpenSandbox, CubeSandbox, Daytona, and E2B provider
adapters have moved to the KELIVELA service. No live provider, product wiring,
or isolation strength is verified here.

## Provider Evaluation

This table records what the offline adapter spikes exercised. "Offline" means
the operation passed the shared conformance suite against an in-process fake; it
does not prove live provider behavior.

| Question | E2B | Daytona |
| --- | --- | --- |
| Go Core or stable HTTP API | REST plus envd Connect/JSON; no official Go Core | Go Core `v0.226.1` |
| Create / attach / close | Offline pass; live pending | Offline pass; live pending |
| Repeated command execution | Offline pass | Offline pass |
| Upload / download | Offline pass | Offline pass |
| Pause / resume | Offline pass; live pending | Offline pass; live pending |
| Snapshot or template | Provider documented; adapter not mapped | Provider documented; adapter not mapped |
| Network and port policy | Provider documented; adapter not exposed | Provider documented; adapter not exposed |
| Timeout and cancellation | Context plus Connect timeout | Context plus execution timeout |
| Error taxonomy | Connect/envd errors; only not-found and closed are mapped | Core errors; only not-found and closed are mapped |
| Auth and tenancy model | API key plus envd access token | API key or JWT, organization and target |
| License compatibility | Apache-2.0 | Apache-2.0 outside `cli/`; `cli/` is AGPL-3.0 |
| Control-plane features | Provider-owned | Provider-owned |

The adapter spike must record the tested version, endpoint type, license, and
which capabilities are unavailable.

## Spike Findings

- The common subset matches the candidate `Session`: create/attach, execute,
  upload/download, VFS reads and writes, and pause/resume.
- Embedding `vfs.Backend` and `sandbox.Sandbox` fit both adapters. Optional
  `Pauser` also fit both.
- E2B required a custom Connect frame codec and envd headers. Daytona required
  a Core implementation wrapper because the Core returns one combined command output string.
- `Glob` and `Grep` are client-side walks on both adapters; neither exposes a
  portable server-side search contract.
- Snapshot and network policy are provider-specific and should not enter the
  first contract.
- Path and working-directory semantics differ. The adapters normalize relative
  paths; live verification must confirm home-directory and cwd behavior.
- Before promotion: run live conformance, define a minimal error taxonomy, test
  cancellation and concurrency, test large file transfer, and decide attach
  semantics.

## Further Candidates

Two more providers should join the next spike:

- **OpenSandbox** (Apache-2.0): Go Core
  `github.com/alibaba/OpenSandbox/sdks/sandbox/go`; lifecycle, execd, and
  egress APIs; Docker and Kubernetes deployment; Firecracker pause/resume and
  network policy. Adapter status: offline conformance adapter; live pending.
- **CubeSandbox** (Apache-2.0 except listed third-party components): Go Core
  `github.com/tencentcloud/CubeSandbox/sdk/go`; E2B-compatible API; RustVMM/KVM
  isolation; pause/resume, snapshots, volumes, and egress policy. Adapter
  status: moved to KELIVELA; offline service adapter; live pending.

OpenSandbox adds a self-hosted Go Core path with egress controls. CubeSandbox adds
hardware-level isolation and an E2B-compatible surface. Neither changes the core
contract; they are provider adapters and do not move the control plane into
`pkg/`.

### CubeSandbox and E2B Compatibility

The offline review found that CubeSandbox is E2B-compatible at the Core and data
plane level, but it is not a drop-in configuration for the current E2B adapter:

- CubeSandbox `Client.Create` and `Client.Connect` use `/sandboxes`, while the
  KELIVELA E2B adapter uses `/v2/sandboxes`. CubeSandbox does expose `/v2/sandboxes` for
  listing, but that does not prove the create/connect v2 path is identical.
- CubeSandbox data-plane calls send `X-Access-Token` and also
  `e2b-traffic-access-token` / `cube-traffic-access-token`; the KELIVELA E2B
  adapter sends only `X-Access-Token`.
- CubeSandbox accepts `E2B_API_URL` and `E2B_API_KEY` as configuration
  fallbacks, so a shared profile may be possible after live verification.

Recommendation: keep the dedicated CubeSandbox adapter. Do not treat the E2B
adapter as a CubeSandbox profile until a live CubeSandbox endpoint confirms the
v2 create/connect paths and traffic-token behavior.

## Prototype Plan

1. Keep language/client modules outside the core. Provider adapters live in
   KELIVELA Core, the wire SDK lives in KELIVELA Open, and this repository keeps
   only the optional client adapter. Tag artifacts independently.
2. Implement create/attach, execute, upload/download, and close against a
   caller-supplied credential. Do not add a provider SDK to the core module.
3. Add an in-memory fake that implements the same contract for offline tests.
4. Run one shared conformance suite against the fake and both adapters. Live
   provider tests are opt-in and must not run in default CI.
5. Record every capability that does not fit, every provider-specific field, and
   every error that cannot be mapped cleanly.
6. Only then propose an additive `pkg/` contract. The existing `pkg/vfs` and
   `pkg/sandbox` declarations remain unchanged.

## KELIVELA Adapter

Remote sessions use the optional `adapters/kelivela` module, which wraps the
KELIVELA Go SDK as a `vfs.Backend`, `vfs.Executor`, and `sandbox.Sandbox`. The
service owns provider credentials, idempotency, persistence, and isolation; the
framework adapter only maps the contract. The adapter does not prove isolation
or imply live provider verification.

## Promotion Criteria

A workspace/session contract is ready for `pkg/` only when:

- two providers implement it without provider-specific fields in the public
  contract;
- the fake and both adapters pass the same conformance checks;
- cancellation and timeout do not leak sessions;
- error mapping is documented and tested;
- the core module still has no provider SDK dependency;
- the API is additive and does not change `vfs.Backend`, `vfs.Executor`, or
  `sandbox.Sandbox`;
- the compatibility and migration notes are written.

Until then, the contract stays in an adapter or evaluation module. The current
spike lives in
[`adapters/workspace`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace)
and provides the candidate contract, an in-memory fake, conformance checks, and
profile composition. KELIVELA owns all four migrated remote provider adapters.
Neither path has been verified against a live provider in this environment.

Provider live checks belong to KELIVELA and must remain opt-in with explicit
credentials, budget, and cleanup authorization.

## Non-Goals

- A sandbox control plane, scheduler, warm pool, image registry, or billing
  system.
- A graph runtime or durable workflow engine.
- Provider-specific fields in `pkg/...`.
- A claim that a sandbox interface provides OS-level isolation. Isolation is
  provided by the provider or product.

## Open Questions

- Should `Session` embed both `vfs.Backend` and `sandbox.Sandbox`, or expose them
  as accessors?
- Is `Attach` a core lifecycle operation or a provider capability?
- Should pause/resume/snapshot share one optional capability interface?
- How are provider-side session IDs scoped across tenants and regions?
- What is the minimum portable error taxonomy?
- Which file-transfer semantics are safe to standardize: overwrite, atomic
  write, directory upload, or none?
- Does a workspace session need a lease or heartbeat, or is that product-owned?

## References

- [Deep Agents backends](https://docs.langchain.com/oss/python/deepagents/backends)
- [Sandbox seam security boundary](../security/index.md)
- [Containment assessment](../security/containment.md)
- [Event schema](events.md)
