# Lua Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Lua acceptance of spec 0.3.0. The Lua package
version remains 0.11.0, `praxo.spec.version` remains 0.2.0, and the shipped
conformance binding still targets the eleven 0.2.0 vector groups. Do not publish
this working tree as the existing release.

Candidate API metadata is `language/lua/CANDIDATE_VERSION` (`0.12.0`) and
`candidate.VERSION`; the additive snapshot is `language/lua/api/0.12.0.txt`.
These values do not select a rock release or contract binding.

## Opt In

```lua
package.path = "language/lua/?.lua;language/lua/?/init.lua;" .. package.path

local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local models = require("praxo.models")

local options = candidate.options(agent.static_model("No tools are available."))
options.policy = function(_action) return models.decision({ allowed = true }) end
options.allowed_tools = {}

local result = candidate.run(
  options, models.session({ id = "example" }), "Hello")
print(result.output)
```

`require('praxo.agent')` with `agent.agent_options` and `agent.run_agent` remains
the explicit legacy compatibility path. It retains shipped permissive defaults,
including an empty legacy `allowed_tools` list meaning all tools. Do not pass
legacy options to `candidate.run`; it rejects them with `AGENT_INVALID_OPTIONS`.

## Governance Changes

- Missing model, missing Policy and omitted scope fail at every direct
  `candidate.run` entry, before middleware, model calls, tools or event delivery.
- Candidate `allowed_tools = nil` means omitted. `allowed_tools = {}` explicitly
  authorizes and advertises zero tools. A nonempty list authorizes only its names.
- Set `allow_no_policy = true` to permit missing Policy independently. Separately,
  set `allow_all_tools = true` with omitted `allowed_tools` to opt out of explicit
  scope. Both flags must be booleans. Neither disables a configured Policy,
  cancellation, approval, or the other required control. Legacy `require_policy`
  and `require_tool_scope` still enforce their respective controls when enabled.
- `candidate.all_registered_tools(options)` snapshots registry names at assembly
  time without calling tool `spec` implementations. Later registrations do not
  widen this Agent's authority, even if the snapshot was empty. A scope and the
  all-tools opt-out cannot be combined. Scope names must be nonempty strings; an
  unregistered but explicitly scoped name still fails lookup with
  `TOOL_NOT_FOUND` when used.
- At run entry, the effective option record, registry membership, configuration
  containers, callbacks and scoped tool bindings are copied before callbacks.
  Mutating the source options during a run cannot swap these references, widen
  scope, replace registry entries, or change the copied configuration. Later runs
  take a new copy and repeat validation.

Models, tools, policies, middleware, hook handlers and sinks remain caller-owned
service objects. Their internal mutable state is not deep-cloned or made
thread-safe; these dependencies must enforce their own invariants. This prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`praxo.candidate.errors` provides candidate-only error records with `code`,
`category`, `operation`, a locally retained `cause`, and a `projection` table
containing only `code`, `category`, and `operation`. The existing `praxo.errors`
API is unchanged; `errors.code` still reads the stable `code` field.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool invocation, tool-result serialization,
middleware, approval hooks, event-sink emission and stream-consumer delivery.
Unsupported streaming has its own code, distinct from delivery failure. Native
timeouts and arbitrary `code` properties do not establish deadline,
cancellation or trusted framework identity. Framework errors carry local
provenance from `errors.raise`; classifications retain known identities through
wrapping and require explicit operation context for multi-operation codes.
Candidate error records use a private metatable token; deliberate forging of the
internal framework provenance marker is outside the tested trust model.

Candidate `run.failed` events use the allowlisted projection, never raw exception
messages. Failure-reporting sink errors do not replace an existing primary
failure. Failure delivering `run.completed` does not emit an opposite
`run.failed` event. These are limited safeguards, not an execution
outcome/effect-certainty protocol. Tool-call events can still contain arguments
under the existing event contract; this change is not a blanket redaction of
every event or adapter exporter.

## Verification And Gaps

```powershell
& D:/dev/lua/bin/lua.exe language/lua/tests/run.lua
& D:/dev/lua/bin/lua.exe language/lua/conformance/run.lua
& C:/Python314/python.exe language/lua/api-snapshot.py --check
& C:/Python314/python.exe language/lua/api-snapshot.py --candidate --check
```

Generate only the candidate API with
`python language/lua/api-snapshot.py --candidate`; do not overwrite released
snapshots. Default `--check` still verifies the untouched released snapshot.

The existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run within the native suite and add no fixture groups or
published release declarations.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings,
`on_stream` part delivery classification, execution deadline integration,
remote-code handling, and separate execution/delivery/effect outcomes. No
retries or zero-effects guarantee can be inferred from any code. Default error
projection alone does not establish metrics/exporter conformance or full ERR/OBS
acceptance.
