# Lua Execution Contract 0.3.0

This document records the Lua migration to execution contract `0.3.0`. The
release is Lua package `0.12.0-1`, `praxo.spec.version` is `0.3.0`, source tag
`lua/v0.12.0`, and `api/0.12.0.txt` is the released public API snapshot.

`require('praxo.candidate')` remains the stable entry for governed execution.
The name is retained for compatibility; it is no longer an unreleased opt-in.
Missing Policy and omitted scope are rejected, explicit empty scope authorizes
zero tools, and assembly snapshots registered tool names.

## Migrate From 0.11.0

The legacy path is unchanged:

```lua
local agent = require("praxo.agent")
local result = agent.run_agent(
  agent.agent_options(agent.static_model("done")),
  models.session({ id = "legacy" }),
  "go")
```

That path keeps permissive defaults. To adopt required governance and execution
classification, start with `candidate.options` and `candidate.run`:

```lua
package.path = "language/lua/?.lua;language/lua/?/init.lua;" .. package.path

local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local models = require("praxo.models")

local options = candidate.options(agent.static_model("No tools are available."))
options.policy = function(_action) return models.decision({ allowed = true }) end
options.allowed_tools = {}

local result = candidate.run(options, models.session({ id = "example" }), "Hello")
print(result.output)
```

`candidate.options` inherits the legacy surface through `agent.agent_options`.
Set `allowed_tools = nil` for omitted scope, `{}` for explicit empty scope, and a
name list for a bounded scope. Set `allow_no_policy = true` or
`allow_all_tools = true` only as independent explicit opt-outs. Both must be
booleans; neither disables a configured Policy, cancellation, approval, or the
other control.

Do not pass legacy options to `candidate.run`; it rejects them with
`AGENT_INVALID_OPTIONS`. Direct `candidate.run` calls repeat validation and copy
the effective configuration before callbacks.

## Execution Behavior

- EXEC-01 rewrites the recorded assistant `tool_calls` to final authorized
  names, ids, and arguments after middleware and approval edits. Tool results
  pair by the final id, and the original proposal is not mutated.
- EXEC-02 applies one declared `model_middleware` chain to both streaming and
  non-streaming calls. Each entry receives `(kind, request, callback, next_call)`.
- EXEC-03 observes every started parallel batch outcome, including after an
  earlier tool failure, and keeps the first error primary.
- EXEC-04 checks cancellation before the terminal commit. Pre-commit
  cancellation prevents completion; committed completion is not overwritten,
  and exactly one terminal event is delivered.
- EXEC-05 keeps the first primary error through cleanup, reporting, and event
  sink failures.
- EXEC-06 reports a `run.completed` delivery failure without emitting
  `run.failed` or claiming rollback.

`on_tool_result(call, value, error)` observes batch outcomes. When
`max_parallel_tools > 1`, the release runs its bounded batch observer so all
started entries are attempted; the Core still does not create threads.

## Errors, Effects And Metrics

`praxo.candidate.errors` provides candidate error records with `code`,
`category`, `operation`, a locally retained `cause`, and an allowlisted
`projection` with only `code`, `category`, and `operation`.

`candidate.effects(args)` and `candidate.outcome(args)` keep execution state,
reason code, and effect certainty independent. Effect certainty is
`committed`, `no-effect`, or `unknown`; it is never inferred from a code.
Cancellation, deadline, and generic timeout leave effects `unknown`. Retry is
authorized only with verified effect evidence and explicit `retry_safe = true`.

`candidate.metric_labels(args)` accepts only `code`, `category`, and
`operation`. Run/session ids, messages, tool names, URLs, arguments, and causes
are rejected. These are bounded projection helpers, not an exporter
implementation.

## Verification

```powershell
& D:/dev/lua/bin/lua.exe language/lua/tests/run.lua
& D:/dev/lua/bin/lua.exe language/lua/conformance/run.lua
& C:/Python314/python.exe language/lua/api-snapshot.py --check
& C:/Python314/python.exe language/lua/api-snapshot.py --candidate --check
```

The named EXEC/ERR/OBS tests run inside `language/lua/tests/run.lua`. Default
`--check` verifies the released `api/0.12.0.txt`; `--candidate` is a compatibility
alias because `CANDIDATE_VERSION` now equals the released `VERSION`.

Packaged consumer verification builds the prepared rock into an isolated tree,
copies `examples/consumer/candidate_starter.lua` and
`examples/consumer/test_candidate_starter.lua` outside the repository, and runs
the candidate test with `LUA_PATH` pointing only at that tree.

## Boundaries

- Models, tools, policies, middleware, hook handlers, and sinks remain
  caller-owned service objects. Their internal mutable state is not deep-cloned
  or made thread-safe.
- Parallel tools are a bounded batch observer in this release; the Core does
  not create native threads.
- Effect certainty and metric labels are structures the application supplies or
  projects. The Core does not provide durable execution, exactly-once effects,
  an effect ledger, or exporter-specific privacy.
- Default HTTP transport requires an external `curl` executable invoked through
  the platform shell via `io.popen`; curl config escaping and temporary-path
  quoting are not shell-free execution. The package has no local process-host
  or host argv-executor contract; process plugin execution remains caller-owned.
  Request values stay in the bounded curl config file and only the quoted
  temporary config path reaches the shell command; hosts needing shell-free
  execution inject a transport or own their platform argv integration.
  Security regression tests (`tests/http.lua` and `tests/http_failures.lua`)
  cover control-character rejection, platform path quoting, invalid Windows
  temporary paths, and shell metacharacters in request values.
- Go remains the reference implementation. Go v2 permissive defaults are not
  implied by this contract.
