# Elixir Execution Contract 0.3.0

This document describes the historical `0.3.0` entry and experimental loader.
Staged source `elixir/v0.25.0` declares `SPEC_VERSION` `0.4.0` through the
public native `Praxo.Contract04` entries documented in README.md. The
version-specific `Praxo.Candidate.target_spec_version/0` remains `0.3.0`.

`elixir/v0.14.0` releases the governed execution path that was previously
opt-in as `Praxo.Candidate`. The package version is 0.14.0 and the released
conformance binding is `SPEC_VERSION` 0.3.0. The `Praxo.Candidate` namespace is
kept as the released governed API name; it is no longer an unreleased target.

## Governed Entry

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
`{:error, %Praxo.Candidate.Error{}, options}` for governed failures.

For normal governed execution, provide `policy` and an explicit
`allowed_tools: ["read_document"]`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; an omitted scope (`allowed_tools: nil`) rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `Runner.run/3` entry,
before middleware, Policy, event sinks, model calls or tools.

`allowed_tools: []` is valid and advertises and permits no tools.
`allow_no_policy` and `allow_all_tools` are independent explicit opt-outs; they
do not disable a configured Policy, approval, selector, cancellation or resource
limit. `Options.all_registered_tools/1` snapshots the current tool names and
binds their tool instances at assembly. Later same-name replacement does not
change advertised specs or the executed tool instance, and later names do not
widen scope. Each `Runner.run/3` entry snapshots and sorts the selected bound
tools before callbacks.

## Execution Contract Behavior

- `Praxo.Candidate.Boundary` classifies otherwise unclassified failures at the
  owning boundary without parsing messages; trusted `Praxo.Error` and candidate
  identities are preserved.
- `Praxo.Candidate.Error.projection/1` exposes only `code`, `category` and
  `operation`. Native causes remain local.
- Final authorized tool call names, ids and arguments are written back to the
  recorded assistant message, and tool results pair with the effective ids. The
  original model proposal is not rewritten.
- Declared model middleware (`Options.model_middleware`) composes one ordered
  wrapper chain used by both streaming and non-streaming calls.
- `Options.on_tool_result` observes every started batch outcome, including
  outcomes after an earlier failure in the same batch; the first failure stays
  primary.
- Completion has one atomic terminal event. Pre-commit cancellation fails; a
  committed `run.completed` is not overwritten. A failed `run.completed` delivery
  returns `SINK_DELIVERY_FAILED` without emitting an opposite `run.failed`.
- `Praxo.Candidate.Error.outcome/2` and `Praxo.Candidate.Outcome` keep execution
  state, reason and effect certainty distinct. Effect certainty is `committed`,
  `no-effect` or `unknown`; it defaults to `unknown` and is never inferred from a
  code. Retry requires a verified effect and explicit retry safety.
- `Praxo.Candidate.Error.metric_labels/2` and `Praxo.Candidate.Metrics` allow
  only `code`, `category` and `operation` as metric labels.

## Verification

```powershell
$env:Path = 'D:\dev\Elixir\bin;D:\dev\Erlang OTP\bin;' + $env:Path
New-Item -ItemType Directory -Force -Path language/elixir/build/ebin | Out-Null
elixirc -o language/elixir/build/ebin (Get-ChildItem language/elixir/lib/praxo/*.ex).FullName (Get-ChildItem language/elixir/lib/praxo/adapters/*.ex).FullName
elixir -pa language/elixir/build/ebin language/elixir/tests/run_tests.exs
elixir -pa language/elixir/build/ebin language/elixir/conformance/run.exs
python language/elixir/api-snapshot.py --check
```

`language/elixir/tests/execution_contract_test.exs` carries the named EXEC-01
through EXEC-06, ERR-03 and OBS-01 regressions. The conformance command now runs
the eleven `SPEC_VERSION` 0.3.0 vector groups.

## Remaining Gaps

Full exporter privacy for arbitrary application sinks, execution-deadline
integration, remote framework-code handling, secondary-error storage, SPEC-01
capability claims, live provider verification and external registry publication
remain outside this per-SDK release. The Go reference tests remain reference
evidence; the native Elixir tests above establish the Elixir behavior. The
repository release binding and `spec/languages.md` matrix are updated by the
release operator.
