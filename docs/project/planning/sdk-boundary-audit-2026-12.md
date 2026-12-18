# SDK Plugin Boundary Audit and Remediation Plan

**Status:** active remediation plan, recorded 2026-12-19 against source revision
`d1ce801c36b18a71ddecabb13c287a45b9551b1f` (Go reference `2.18.0`). This is an
engineering review, not a penetration test or independent security sign-off.
Independent containment review remains tracked in issue #8.

This plan covers the process plugin boundary across the maintained Framework
Implementations. It complements the [boundary hardening design](../../security/boundary-hardening.md)
and the historical [2026-11 audit](sdk-boundary-audit-2026-11.md). Previously
recorded audit findings remain historical context; this document records the
current scope and implementation status.

## Confirmed Findings

### Process Environment Isolation

`docs/security/index.md` states that child process environments are not
inherited unless the caller supplies them. The actual hosts diverged:

- Go, Python, TypeScript, Java, C#, Rust, Swift, Haskell, V, OCaml, and C
  inherited the parent environment when no environment was supplied. C++,
  Objective-C, Nim, Zig, D, Fortran, PowerShell (via C#), and other C-core
  consumers inherit the same behavior through their host implementation.
- Ruby and PHP attempted an allowlist but still passed ambient variables or
  failed to unset unspecified variables. Dart merged `Platform.environment`
  even when an explicit environment was supplied.
- D passed an environment map to `std.spawnProcess` without `Config.newEnv`,
  which still merged the parent environment.
- MATLAB/Octave added the token to a Java `ProcessBuilder` without clearing its
  inherited environment.

The result is cross-language exposure of ambient credentials, proxy settings,
and other environment state to plugins that the application did not grant.

### Protocol Bounds, Deadlines, and State

- Delphi `TPraxoPluginProcess` accepts start/invoke timeout fields but performs
  blocking pipe writes/reads without deadlines. Its stdio MCP transport also
  ignores `TimeoutMs`.
- Haskell reads response lines with an unbounded `hGetLine`; its timeout branch
  returns an error without terminating the child or clearing active state.
- V writes before establishing the deadline, accumulates response data without
  a bounded frame limit, and leaves active state unchanged on timeout.
- Julia generates the default authentication token with `rand(UInt8, 32)`,
  performs blocking write/flush outside the response timeout, and does not
  validate response `id` or `version`.
- Delphi and several other hosts do not validate response envelope version;
  response ID mismatches must not be delivered to another call.

### Concurrency and Lifecycle

- C# and Dart share one process pipe pair across calls without serializing the
  exchange or dedicating a single response reader. Concurrent calls can steal
  each other's response frames.
- C# terminates with `Kill(entireProcessTree: true)`. Rust terminates only the
  direct child, and Ruby/PHP/OCaml/Delphi/V have platform-specific gaps in
  process-tree cleanup. Hard per-tree containment remains platform-specific and
  is not inferred from best-effort cleanup.

### Separately Documented API Decisions

The following are recorded as design boundaries rather than silently expanded
in this remediation:

- Go, Python, and TypeScript auxiliary model calls (summarization, tool
  selection, fallback) have their own governance semantics. Whether every
  auxiliary call requires an independent `model.generate` authorization is a
  contract decision, not an automatic authorization-bypass finding.
- Rust `Registry::specs` currently omits tool parameter schemas and risk
  metadata, and `GatewayTool::invoke` passes an empty gateway token. Changing
  these requires a reviewed public API or contract decision.
- Julia's Windows/libuv process runtime retains `PATH` and `SYSTEMROOT` from the
  parent even when an explicit environment is passed. Arbitrary parent markers
  are isolated, but strict Windows environment clearing requires an OS-level
  boundary or a future launcher change.
- The wire protocol, shared error codes, and `SPEC_VERSION` remain unchanged.
  Existing callers that relied on inherited environment variables must pass an
  explicit environment or an absolute executable path.

## Target Design

### 1. Default-deny Environment Base

When a caller does not supply an environment, spawn the plugin with no ambient
parent variables and add only the configured token variable. When the caller
supplies an environment, use that environment as the complete base and still
inject the token variable. Hosts must not implicitly add `PATH`, `HOME`,
`SYSTEMROOT`, proxy variables, or credentials.

Callers that need a runtime variable must pass it explicitly. Tests cover both
default isolation (a parent-only marker is absent in the child) and explicit
environment replacement (only supplied variables and the token are present).

### 2. Complete Exchange Deadline and Bounded Frames

Each request exchange is bounded from before the first byte is written until
the matching response completes. A write that cannot make progress fails at the
same deadline as a read. Request and response frames are bounded before
retention; oversized or malformed frames fail closed or are ignored where the
host contract specifies ignore-and-continue behavior. A response is accepted
only when its `id` matches the request and its envelope version is valid.
Terminal failures clear active state, close call admission, and initiate bounded
children cleanup.

### 3. Serialized Request/Response Correlation

A process host admits one in-flight exchange at a time on its shared pipes.
The serialization boundary covers the complete write/read cycle; it is not
sufficient to lock only the write or to rely on per-call reader loops.
Concurrent callers either wait for their turn or fail with `NOT_ACTIVE` after a
terminal host failure. A timeout or protocol failure is terminal for the host.

### 4. Cryptographic Tokens and Cleanup

Default tokens come from an operating-system cryptographic random source. Token
generation failure fails closed rather than falling back to a non-cryptographic
PRNG. Timeout, cancellation, malformed transport, EOF, and shutdown all move
the host to an inactive state and attempt bounded process-tree cleanup. Where a
platform cannot provide hard tree containment, documentation must state that
limitation instead of claiming a guarantee.

### 5. Compatibility and Release Notes

These are behavioral restrictions on defaults. Existing callers that relied on
inherited environment variables must supply an explicit environment. The change
does not alter the wire protocol, shared error codes, or `SPEC_VERSION`.
Affected implementations record the change in their changelog and release
notes when the implementation is next released; registry publication remains a
separate post-publication claim.

## Remediation Work Plan

Each row is committed and pushed independently by implementation and semantic
change. Local checks are recorded only after they actually run; platform-blocked
checks remain open.

| Work item | Scope | Status |
| --- | --- | --- |
| Design and plan | This document, boundary-hardening design, planning index | complete |
| Go reference | Default-empty child environment; regression tests | complete; `go test ./pkg/plugin/host/process` and example plugin passed |
| Python | Default-empty child environment; regression tests | complete; plugin process tests 8/8 passed |
| TypeScript | Default-empty child environment; regression tests | complete; build and plugin process tests 9/9 passed |
| Java | Default-empty child environment; regression tests | complete; offline test-compile and `ProcessHostSelfTest` passed |
| C# and PowerShell | Default-empty environment, serialized exchanges, regression tests | complete; C# suite 495 checks passed; PowerShell runner passed |
| Rust | Default-empty environment, process-group cleanup, regression tests | complete; `cargo test --locked --offline --test plugin_process` passed |
| C and C-core consumers | POSIX and Windows token-only environment; C/C++/Objective-C/Nim/Zig/D/Fortran checks | C host complete; C plugin tests passed; D plugin tests passed; wrapper link checks depend on platform-specific C runtime flags |
| Ruby | `unsetenv_others` isolation; regression tests | complete; Ruby core suite passed |
| PHP | Remove ambient allowlist; isolation regression tests | complete; PHP plugin process test passed |
| Dart | `includeParentEnvironment: false`, serialized exchanges; regression tests | complete; Dart core suite passed |
| Swift | Default-empty environment; regression tests | complete in source; macOS Swift CI remains the runtime gate |
| OCaml | Default-empty environment; regression tests | complete in source; local DkML compile remains blocked, hosted CI is the gate |
| Haskell | Default-empty environment, bounded response lines, timeout termination/state; tests | complete; Haskell regression suite and vector groups passed |
| V | Default-empty environment, bounded buffer, deadline-before-write, timeout state; tests | complete; V test runner passed |
| Julia | CSPRNG token, default-empty environment, full deadline, response id/version checks; tests | complete; plugin process tests passed; Windows libuv limitation documented |
| Delphi | Plugin/MCP timeout enforcement, response validation; environment already replaced by FPC `TProcess`; tests | complete; plugin and MCP tests passed; API snapshot current |
| MATLAB / Octave | Clear Java ProcessBuilder environment; isolation test | complete; Octave core/package/consumer tests passed; MATLAB runtime not run |
| Erlang / Elixir | Explicitly unset inherited OTP `Port` environment variables before setting token; tests | complete; both suites passed |
| Final verification | Focused native suites, git status, release metadata/mirror checks | complete for locally available gates; remaining platform/CI gates are listed in Known Verification Limits |

## Known Verification Limits

- Swift and OCaml changes are source- and test-complete but were not compiled
  locally on this workstation; hosted platform CI remains the execution gate.
- MATLAB was not run natively; Octave passed.
- C++/Nim/Zig plugin wrappers link the C archive with platform-specific C
  runtime flags; direct C host tests passed, while ad hoc local wrapper link
  probes on Windows hit existing `BCryptGenRandom`/compiler-runtime link flags
  rather than a host-code failure.
- Julia on Windows inherits `PATH` and `SYSTEMROOT` through libuv even with an
  explicit environment; arbitrary parent variables are isolated. Strict
  Windows isolation requires an OS-level boundary or a launcher change.
- These checks do not close independent containment review (issue #8) or
  establish published-registry artifact acceptance.

## Verification Criteria

1. Each implementation has a regression test that proves a parent-only marker is
   not visible to a default plugin while the token is visible.
2. Each environment test also proves an explicitly supplied environment is used
   as the complete base.
3. Deadline/state tests prove timeout/EOF clears active state and terminates or
   rejects subsequent calls.
4. Frame-bound tests reject oversized input without unbounded retention.
5. Concurrent-call tests prove C# and Dart keep response IDs matched.
6. Julia tests prove response ID/version mismatch does not return a payload and
   token generation uses the OS CSPRNG.
7. Native test results, platform limitations, and any unexecuted checks are
   reported explicitly. No local pass is treated as a release or security
   sign-off.

## Out of Scope

- Live provider, workspace-provider, load, and production testing.
- Hard per-tree OS containment for platforms whose existing host lacks it.
- Release publication, registry acceptance, and independent containment review
  (issue #8).
- Rewriting the wire protocol or adding new shared error codes.
