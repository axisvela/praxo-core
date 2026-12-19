# December 2026 Plugin Boundary Review

This engineering review covers the process plugin boundary in PRAXO-CORE
(praxo-core, praxocore). It is not a penetration test or independent security
sign-off. Independent containment review remains tracked in issue #8.

The follow-up review uses source revision `98933c5b` and PR #275. Earlier
statements that all remediation was complete are withdrawn: local test passes
did not establish cross-platform package acceptance or complete I/O deadlines.

## Findings

- Default child environments previously exposed ambient variables across
  multiple Framework Implementations. Callers must explicitly provide variables
  required by plugins; token injection does not authorize ambient inheritance.
- V and OCaml still had synchronous writes outside an interruptible deadline.
- Delphi's threaded exchanges required a Unix thread driver. Timeout cleanup
  also used an unbounded worker join.
- Julia imported `Random` without declaring the standard-library dependency,
  preventing ordinary package loading in hosted CI.
- Dart serialized exchanges but did not bound queue capacity or queue waiting.
- Haskell retained active state after transport or malformed-response errors.
- Rust's Linux backpressure fixture failed while spawning its descendant;
  a Windows-only local pass did not close the hosted failure.
- V API snapshot and bilingual documentation checks failed.

These are availability, lifecycle, packaging, and validation findings. This
review has not established a new remote-code-execution, privilege-escalation,
or authorization-bypass vulnerability. That is not a guarantee of their absence.

## Required Boundary Properties

Each exchange needs a deadline that covers admission, writing, and response
reading. Retained queues and frames must be bounded. Response correlation and
protocol version must be checked. Terminal transport failures must close call
admission and initiate bounded cleanup without freeing resources still used by
workers. A normal plugin business denial is not itself a transport failure.

Default tokens must use an operating-system cryptographic source. Process-tree
cleanup is not equivalent to an OS sandbox or hard containment guarantee.

## Verification Status

Follow-up changes address Julia dependency declaration, Haskell error-state
cleanup, Dart bounded admission and queue-inclusive deadlines, and Rust's test
interpreter resolution. Delphi now uses nonblocking writes and deadline-polled
reads rather than background workers and unbounded joins. V and OCaml use
nonblocking writes on POSIX. Their follow-up Windows changes use `PIPE_NOWAIT`
and bounded progress loops, without background writers; OCaml packages its
native pipe helper through Dune. V's internal frame limit does not expand the
public API.

Local Windows checks passed for Julia package loading and plugin tests, Dart's
core and queue regressions, Haskell regressions and conformance vectors, Rust's
seven plugin tests, Delphi plugin/MCP tests, and V runtime/API checks. V's Linux
semantic check passed, but is not native Linux runtime verification.

Hosted Linux checks subsequently passed for V/OCaml at `f003f0dc` and Delphi at
`001e65ba`. Local Windows checks passed for the new V/OCaml pipe-I/O paths.
At `53b2d98e`, targeted hosted Windows checks passed for both V and OCaml
([run 50428533448](https://github.com/axisvela/praxo-core/actions/runs/50428533448)).
OCaml package checks also passed on Linux with 4.14.2 and 5.5.0, including Dune,
source-package installation, and an external consumer
([run 50428533680](https://github.com/axisvela/praxo-core/actions/runs/50428533680)).
These results close the Windows blocking-write follow-up for the tested source;
they do not establish independent security sign-off or registry publication.
A passing aggregate PR gate must not replace failed language or packaging checks.

## Compatibility and Limits

- Environment-dependent plugins must supply required variables explicitly or
  use absolute executable paths. No shared wire field, error code, or
  `SPEC_VERSION` change is intended.
- Julia's Windows/libuv runtime may retain system and user-environment variables
  despite an explicit environment. Marker isolation tests do not prove strict
  token-only environments on that platform.
- MATLAB has not been run natively; Octave results are not MATLAB verification.
- OCaml source builds now require the matching C compiler for the packaged
  native pipe helper; Dune builds it automatically. Manually linked bytecode
  needs that helper in its custom runtime.
- Swift cancellation is neither a pass nor a confirmed code failure. Hosted
  OCaml, C++, Nim, and Zig passes supplement local toolchain limitations only
  for the revisions actually tested.
- Registry artifacts have not been republished with these changes. Source
  checks, version agreement, and upload success do not establish artifact
  acceptance.

See [boundary hardening](../../security/boundary-hardening.md) and the
[previous audit](sdk-boundary-audit-2026-11.md). Internal execution sequencing and
operator records are maintained outside this public repository.
