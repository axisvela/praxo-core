# Perl Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Perl acceptance of spec 0.3.0. The distribution
version remains 0.10.0, the candidate API version is 0.11.0, and
`Praxo::Core::SPEC_VERSION` remains 0.2.0. Do not publish this working tree as
the existing release.

## Opt In

```perl
use Praxo::Candidate ();
use Praxo::Agent ();
use Praxo::Models ();

my $options = Praxo::Candidate::Options->new(
    Praxo::Agent::StaticModel->new('No tools are available.'),
);
$options->{allow_no_policy} = 1;
$options->{allowed_tools} = [];

my $result = Praxo::Candidate::Runner->new($options)->run(
    Praxo::Models::session(id => 'example'), 'Hello',
);
print $result->{output}, "\n";
```

For normal governed execution, provide `$options->{policy}` and an explicit
`$options->{allowed_tools} = ['read_document']`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `run` entry, before event
sinks, Policy, model calls or tools. Construction alone is not validation.

An explicit `[]` scope is valid and advertises and permits no tools, including
when `require_tool_scope` is set. `allow_no_policy` and `allow_all_tools` are
independent explicit opt-outs. Neither disables an existing Policy, approval,
selector, cancellation or resource limit. `require_policy` still prevents a
missing Policy even with the Policy opt-out. The legacy permissive default is
unchanged: `Praxo::Agent::AgentOptions` still treats a missing Policy and an
empty `allowed_tools` list as permissive.

`all_registered_tools` snapshots registry names when called, without invoking
tool `spec` implementations. Later registrations do not expand this candidate's
authority, even if the snapshot was empty. Call `all_registered_tools` again to
refresh the snapshot. A scope and the all-tools opt-out cannot be combined.
When the all-tools opt-out is used without an explicit list, run entry also
snapshots the current registry names before any callback. Scope names must be
nonempty strings; an unregistered but explicitly scoped name still fails lookup
with `TOOL_NOT_FOUND` when used. This is a name snapshot, not a permanent binding
to tool object identities.

## Compatibility And Freeze

`Praxo::Agent::run_agent` and `Praxo::Agent::Agent` remain the shipped
compatibility path. Candidate controls live only in
`Praxo::Candidate::Options`; they do not infer scope from legacy `allowed_tools`.

At candidate run entry, the effective option record, registry membership,
system prompt, tool choice, interrupt configuration and scoped tool bindings are
copied. Middleware-style service references, model, Policy, event sink and other
dependencies are selected before callbacks. Mutating the source options during a
run cannot swap these references, widen scope, replace registry entries, or
change copied configuration. Later runs take a new configuration copy and
repeat validation.

Models, tools, policies, callbacks and sinks remain caller-owned service
objects. Their internal mutable state is not deep-cloned or made thread-safe;
these dependencies must enforce their own invariants. This limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`Praxo::Candidate::Error` is a candidate-only error object that subclasses
`Praxo::Errors::Error`, so `Praxo::Errors::error_code` and stringification keep
working. It adds `category`, `operation`, `cause` and `projection`. The native
cause is retained locally through the `cause` accessor.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool resolution, tool invocation,
tool-result serialization, event-sink emission and stream-consumer delivery.
Unsupported streaming has its own candidate code, distinct from delivery
failure. Native timeouts and arbitrary `code` properties do not establish
deadline/cancellation identity.

`Praxo::Candidate::Boundary::classify` preserves existing framework objects and
their identities rather than classifying by message. Its boundary vocabulary is
finite. `projection` and `Praxo::Candidate::Boundary::project` expose only
`code`, `category` and `operation`. Projection preserves a finite subset of
unambiguous legacy classifications; unsupported or unknown classifications
project as `EXECUTION_INTERNAL`. In particular, multi-operation legacy codes are
not guessed from messages. The original error remains available locally.

Candidate `run.failed` events use this projection, never raw exception messages.
Failure-reporting sink errors do not replace an existing primary failure.
Failure delivering `run.completed` does not emit an opposite `run.failed` event.
These are limited safeguards, not an execution outcome/effect-certainty protocol.
Tool-call events can still contain arguments under the existing event contract;
this change is not a blanket redaction of every event or adapter exporter.

## Verification And Gaps

```powershell
& D:/dev/msys64/usr/bin/perl.exe language/perl/tests/run.pl
& D:/dev/msys64/usr/bin/perl.exe language/perl/conformance/run.pl
& D:/dev/msys64/usr/bin/perl.exe language/perl/api-snapshot.pl --check
```

The existing conformance command still runs the shipped 0.2.0 vector groups.
Candidate regressions run within the native suite through
`language/perl/tests/candidate.pl`; no new fixture groups or published release
declarations are implied. Candidate modules are additive and live outside the
released `api/0.10.0.txt` snapshot, so the default snapshot check still verifies
the untouched release. The checker normalizes CRLF for Windows checkouts without
rewriting released snapshots.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code. Default error projection alone does not establish
metrics/exporter conformance or full ERR/OBS acceptance.
