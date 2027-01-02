# Framework Threat Model

**Status:** working security baseline for the `2.27.x` Go reference source/module line
— Go reference source/module release: `2.27.0` (source tag `go/v2.27.0`, published module/proxy `v2.27.0`);
root common part release: `2.24.0` (GitHub Latest), reconciled 2027-01-01. This is a threat model,
not independent security sign-off or re-verification of every Framework Implementation.

Contract `0.5.0` correlation, lifecycle observation and governed delegation do
not create an authentication boundary. Correlation identifiers are untrusted
metadata, not credentials; telemetry export needs an explicit data/identifier
allowlist and a caller-owned trusted transport. Delegated scope and shared
budgets do not isolate hostile in-process code. KELIVELA adapters map a service
contract; actual provider isolation and physical safety remain external.

## Assets

- local files, processes, and shell execution
- provider and adapter credentials
- plugin payloads and manifests
- session, memory, and checkpoint data
- policy decisions and audit/event facts

## Trust Boundaries

1. **Application -> agent loop.** Model output, tool names, and tool arguments
   are untrusted input.
2. **Agent -> tool/policy.** The framework enforces the policy decision and the
   tool allowlist; it does not implement authorization policy.
3. **Framework -> plugin host.** Core hosts expect an already-verified payload.
   Signature, SBOM, and trust-store checks are product-owned.
4. **Plugin host -> OS.** Process and WASM hosts apply containment, timeouts,
   cancellation, and resource bounds.
5. **Framework -> HTTP adapters.** The shared client uses default TLS
   verification and sends caller-supplied credentials.
6. **Framework -> sandbox.** `pkg/sandbox` is an interface; the embedding
   product owns the concrete isolation.

## Security Invariants

- Policy denial fails closed; every model/tool action can be authorized.
- Allowed tools are both advertised and enforced.
- A plugin host admits calls only in `ACTIVE` state; every other state rejects.
- Process tokens are passed by environment, never argv. Child environments are
  not inherited unless the caller supplies them.
- Process hosts apply platform limits when required and fail to start when the
  platform cannot enforce them.
- WASM guests are bounded by linear-memory pages and context cancellation.
- `policy.PathChecker` resolves symlinks, rejects traversal and sibling-prefix
  escapes, and is deny-by-default.
- The HTTP client does not disable TLS verification. Callers choose the base
  URL and credentials.
- The framework stores no provider credentials, tenant policy, or trust roots.

## Known Limitations

- **Governed defaults are not deployment security.** Current Go source requires
  Policy unless `AllowNoPolicy` is explicit, and requires explicit tool scope;
  `ToolScopeNone` exposes no tools. `NewLegacy` retains the earlier permissive
  behavior for migration, including unrestricted scope for empty legacy
  `AllowedTools`. Older published packages retain their release-specific contract.
  A governed application still needs a trusted mandatory assembly entry and actual
  effect-boundary enforcement; the framework is not an authorization service.
  See [contract evolution](../reference/contract-evolution.md).
- **Final tool-call checks since 2.3.3.** Original policy denials still stop
  preparation. Changes to a tool name or JSON arguments during preparation are
  rechecked before the batch executes; unchanged calls keep one policy request.
  This fix is not included in the older 2.3.2 tag.
  Hook arguments must remain JSON-serializable when policy is enabled. Callbacks
  must not mutate retained arguments asynchronously, and tools still own their
  internal side effects and resource-level checks.
- **No signature/SBOM verification in core.** A product must verify the
  descriptor, signature, and SBOM before starting a host. Unsigned local
  development is an explicit product trust-profile decision.
- **PathChecker is check-then-use.** A symlink can change between the check and
  the file operation. `pkg/vfs/localfs` mitigates this by performing the actual
  operation through `os.Root`; other callers should combine PathChecker with
  OS-level confinement or open-by-handle APIs.
- **Linux process containment is weaker than Windows.** A `RequireLimits` host
  applies rlimits in a trusted POSIX shell before exec, so early descendants
  inherit them; a host without a POSIX shell fails to start. The process group
  is still advisory: a descendant that calls `setsid` can leave it, and
  `RLIMIT_NPROC` is UID-wide rather than per tree. This is not the same hard
  per-tree guarantee as a Windows Job Object; see
  `pkg/plugin/host/process/launcher_linux.go` and `limits_linux.go`.
- **No WASM CPU fuel.** A CPU-bound guest relies on context cancellation and
  forced termination, not deterministic fuel accounting.
- **Julia Windows environment runtime.** The Julia process-plugin host passes an
  explicit token-only environment, but Julia's Windows/libuv runtime retains
  system and user-environment variables, including `PATH`, `SYSTEMROOT`,
  `HOME`, `TEMP`, and `USERPROFILE`. Passing a marker-isolation test does not
  prove a strictly token-only environment. Strict Windows environment clearing
  requires an OS-level boundary or a launcher change.
- **HTTP redirects.** `pkg/httpclient` and the built-in OpenAI-compatible
  adapter reject cross-origin and HTTPS-to-HTTP redirects by default, so
  credentials and request bodies are not forwarded to another scheme, host, or
  port. A caller-supplied `*http.Client` that sets its own `CheckRedirect` owns
  that policy. Response bodies are bounded by default (32 MiB) and can be
  overridden with `Config.MaxBodyBytes`; callers should still use trusted base
  URLs.
- **Virtual filesystem confinement.** `pkg/vfs/localfs` rejects absolute paths, traversal, sibling prefixes, and symlink escapes via `policy.PathChecker`. It also rejects NUL bytes and, on Windows, drive-relative paths, reserved device names, alternate data streams, and trailing dots or spaces. Actual VFS operations use an `os.Root` rooted handle, so a symlink swapped after the check cannot escape the workspace root; absolute symlinks are rejected. High-risk callers should still add OS-level confinement.
- **Offloaded tool results.** The `Offloader` is caller-owned; stored bytes may
  contain sensitive data. The framework only replaces prompt content and does
  not choose storage, encryption, or retention.
- **Go standard-library fixes.** CI and release builds use Go `1.26.11` so the
  `net/http` fixes in Go 1.26.9+, the `crypto/x509` fix for GO-2026-6809, and
  the standard-library fix for GO-2026-6859 are present. Consumers on older toolchains should upgrade before deploying the
  HTTP client.
- **Prompt injection is not a framework vulnerability by itself.** The
  enforcement boundary is policy plus tool allowlisting, not model text.
- **No plugin-to-plugin calls and no dynamic capability escalation** in the
  current plugin hosts.

## Release Review Checklist

Historical release-review evidence below does not attest to every later revision
or establish that a matching GitHub Release and assets exist for source `2.20.0`.
See [current contract and distribution status](../project/status/contract-status.md).

- [x] exported API doc-comment audit
- [x] fuzz tests added: manifest parser, tool-call parser, JSON Schema, path checker
- [x] race tests passing in CI
- [x] CI matrix configured: Linux, Windows, macOS
- [x] `go vet`, `staticcheck`, and `govulncheck` locally
- [x] SBOM/checksum tooling verified locally
- [x] release published with SBOM/checksums (annotated tag)
- [ ] independent review of host containment and path containment
- [x] external integrator example added; least-privilege assembly demonstrated
  with the fail-closed `RequirePolicy` and `RequireToolScope` options

## Reporting

See the proposed [boundary hardening design](boundary-hardening.md) for future
acceptance criteria. It does not change the current baseline or close review items.

See [SECURITY.md](https://github.com/axisvela/praxo-core/blob/main/SECURITY.md).
