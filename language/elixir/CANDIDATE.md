# Elixir Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Elixir acceptance of spec 0.3.0. The package
version remains 0.13.0, the shipped conformance binding remains 0.2.0, and the
candidate API version is 0.14.0. Do not publish this working tree as the existing
release.

## Opt In

The candidate lives in separate modules under `Praxo.Candidate`; the shipped
`Praxo.Agent` surface is unchanged.

```elixir
alias Praxo.{Agent, Models}
alias Praxo.Candidate.{Options, Runner}

options = %Options{
  model: Agent.static_model("No tools are available."),
  allowed_tools: [],
  allow_no_policy: true
}

{:ok, result, _options} = Runner.run(options, Models.session("example"), "Hello")
IO.puts(result.output)
```

`Runner.run/3` returns `{:ok, result, options}` on success and
`{:error, %Praxo.Candidate.Error{}, options}` for candidate failures.

For normal governed execution, provide `policy` and an explicit
`allowed_tools: ["read_document"]`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; an omitted scope (`allowed_tools: nil`) rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `Runner.run/3` entry,
before middleware, Policy, event sinks, model calls or tools. Building options is
not validation; every call revalidates the current record.

`allowed_tools: []` is valid and advertises and permits no tools, including when
`require_tool_scope` is set. `allow_no_policy` and `allow_all_tools` are
independent explicit opt-outs. Neither disables a configured Policy, approval,
selector, cancellation or resource limit. `require_policy` still prevents a
missing Policy even with the Policy opt-out, and `require_tool_scope` still
prevents an omitted scope even with the all-tools opt-out.

`Options.all_registered_tools/1` snapshots the current tool names at assembly.
Later additions do not expand this option record's authority, even if the
snapshot was empty. Build another set of options to refresh the snapshot. A scope
and the all-tools opt-out cannot be combined. Scope names must be nonempty
strings; an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. The scope is a name snapshot, not a permanent binding
to tool object identities.

## Compatibility And Freeze

`Praxo.Agent.run_agent/3` remains the shipped compatibility path: missing Policy
and an empty legacy `allowed_tools` list are permissive; legacy required-control
checks and error identities remain unchanged. Adopting `Praxo.Candidate.Runner`
is explicit and can introduce earlier rejections. Do not switch all consumers
implicitly. Candidate controls do not infer scope from legacy `allowed_tools`; a
nonempty legacy list only further restricts candidate scope.

At candidate run entry, the effective option record, scoped tool bindings,
advertised names, ContextBudget, and callback references are copied into an
execution snapshot. Elixir data is immutable, so later source changes cannot
mutate a running snapshot, and later runs take a new snapshot and repeat
validation. Models, tools, policies, arbitrary middleware, selectors, redactors,
functions and sinks remain caller-owned service objects. Their external mutable
state (for example ETS tables or process state captured by a closure) is not
deep-cloned or made thread-safe; these dependencies must enforce their own
invariants. This limitation prevents claiming complete GOV-04 acceptance or a
general immutable runtime.

## Candidate Errors

`Praxo.Candidate.Error` is a candidate-only exception with local `cause` and
`projection/1`. It is not the legacy `Praxo.Error`; candidate consumers should
handle both where they mix paths. The existing `Praxo.Error` API is unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool invocation, tool-result serialization,
middleware, approval callbacks, event-sink emission and stream-consumer delivery.
Unsupported streaming has its own candidate code, distinct from delivery
failure. Native timeouts and arbitrary exception properties do not establish
deadline or cancellation identity.

`Praxo.Candidate.Boundary.classify/2` preserves trusted `Praxo.Error` and
candidate identities through wrapping rather than parsing messages. Its boundary
vocabulary is finite; unknown operations fall back to `EXECUTION_INTERNAL`.
`projection/1` exposes only `code`, `category` and `operation`. Unsupported or
unknown legacy classifications project as `EXECUTION_INTERNAL`; multi-operation
codes are not guessed from messages. The original native cause remains available
locally.

Candidate `run.failed` events use this projection, never raw exception messages.
A reporting-sink failure does not replace an existing primary failure. A failure
delivering `run.completed` does not emit an opposite `run.failed` event. These
are limited safeguards, not an execution outcome/effect-certainty protocol.
Tool-call events can still contain arguments under the existing event contract;
this change is not a blanket redaction of every event or adapter exporter.

## Verification And Gaps

```powershell
$env:Path = 'D:\dev\Elixir\bin;D:\dev\Erlang OTP\bin;' + $env:Path
New-Item -ItemType Directory -Force -Path language/elixir/build/ebin | Out-Null
elixirc -o language/elixir/build/ebin (Get-ChildItem language/elixir/lib/praxo/*.ex).FullName (Get-ChildItem language/elixir/lib/praxo/adapters/*.ex).FullName
elixir -pa language/elixir/build/ebin language/elixir/tests/run_tests.exs
elixir -pa language/elixir/build/ebin language/elixir/conformance/run.exs
python language/elixir/api-snapshot.py --check
python language/elixir/api-snapshot.py --candidate --check
```

The existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run separately within the native suite; no new fixture
groups or published release declarations are implied. The additive candidate
snapshot `api/0.14.0.txt` is generated through the existing snapshot generator:

```powershell
python language/elixir/api-snapshot.py --candidate
```

Default `--check` excludes candidate files and still verifies the untouched
released snapshot.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, complete legacy
and adapter mappings, and separate execution/delivery/effect outcomes. No retries
or zero-effects guarantee can be inferred from any code. Default error projection
alone does not establish metrics/exporter conformance or full ERR/OBS acceptance.
