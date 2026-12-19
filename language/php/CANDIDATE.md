# PHP Execution Contract 0.3.0

PHP `0.14.0` declares `SPEC_VERSION` `0.3.0` for the governed
`new Agent($options, new ExecutionControls(...))` path. The former opt-in
candidate surfaces are now part of the released `api/0.14.0.txt` snapshot. The
one-argument `new Agent($options)` constructor remains the legacy permissive
compatibility path; it is not the governed 0.3.0 default.

## Governed Entry

```php
require 'language/php/src/autoload.php';

use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\ExecutionControls;
use Praxo\Core\Session;
use Praxo\Core\StaticModel;

$options = new AgentOptions(new StaticModel('No tools are available.'));
$agent = new Agent($options, new ExecutionControls(
    toolScope: [],
    allowWithoutPolicy: true,
));
echo $agent->run(new Session('example'), 'Hello')->output;
```

For normal governed execution, provide `$options->policy` and an explicit
`toolScope: ['read_document']`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen on every `run` and `runStream` entry, before middleware,
Policy, event sinks, model calls or tools. Construction alone is not validation.
The required typed `AgentOptions::$model` is unchanged.

`toolScope: []` is valid and advertises and permits no tools, including when
`requireToolScope` is set. `allowWithoutPolicy` and `allowAllRegisteredTools` are
independent explicit opt-outs. Neither disables an existing Policy, approval,
selector, cancellation or resource limits. `requirePolicy` still prevents a
missing Policy even with the Policy opt-out.

`new ExecutionControls(allowAllRegisteredTools: true)` snapshots registry names
and binds matching tool instances when the Agent is assembled. Later
registrations or same-name replacements do not expand this Agent's authority or
change advertised specs or the executed tool instance, even if the snapshot was
empty. Build another Agent to refresh the snapshot. A scope and the all-tools
opt-out cannot be combined. Scope names must be nonempty strings; an unregistered
but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND` when used.

## Compatibility And Freeze

At governed run entry, the effective option record, registry membership,
ContextBudget, response-format data and StructuredOutput configuration are
copied. Middleware lists, limits, approval callbacks, model, Policy, sink and
other dependency references are selected before callbacks. Mutating the source
options during a run cannot swap these references, widen scope, replace registry
entries, or change the copied budgets/request configuration. Later runs take a
new configuration copy and repeat validation.

Models, tools, policies, arbitrary middleware, selectors, redactors, closures and
sinks remain caller-owned service objects. Their internal mutable state is not
deep-cloned or made thread-safe; these dependencies must enforce their own
invariants. This limitation prevents claiming a fully immutable runtime.

## Execution Behavior

The governed path rewrites the recorded assistant message to the final
authorized tool call name, id and arguments after middleware or approval edits,
and pairs each tool result with the effective call id. Streaming and
non-streaming calls use the same declared model middleware chain. All requested
calls are prepared before the first invocation; every started batch outcome is
observed even after an earlier error, with the first error remaining primary.

Cancellation is linearized against terminal commit. An accepted pre-commit
cancellation prevents completion; a committed completion is not overwritten and
emits exactly one terminal event. A `run.completed` delivery failure is reported
separately and does not emit an opposite `run.failed`. Secondary cleanup or
reporting failures do not replace the first primary error.

## Errors, Effects And Metrics

`ExecutionFailure` retains local native causes through `getPrevious()`. It is a
candidate-compatible `RuntimeException`, not a subclass of the legacy
`PraxoException`; consumers should handle both or catch `Throwable`. Covered
unclassified failures receive stable catalog codes at Policy evaluation, model
generation/provider streaming, tool invocation, tool-result serialization,
event-sink emission and stream-consumer delivery. Unsupported streaming has its
own code, distinct from delivery failure. Native timeouts and arbitrary
`praxoCode` properties do not establish deadline or cancellation identity.

`ExecutionFailure::project()` exposes only `code`, `category`, and `operation`.
Projection preserves a finite reviewed subset of unambiguous legacy
classifications; unsupported or unknown classifications project as
`EXECUTION_INTERNAL`. The original exception remains available locally. Candidate
`run.failed` events use this projection, never raw exception messages.

`ExecutionOutcome`, `EffectEvidence`, and `EffectCertainty` keep execution state,
reason code, and effect certainty separate. Cancellation, deadlines and generic
timeouts leave effect certainty `unknown`. No code alone proves zero effects or
authorizes retry; `retryAuthorized` requires verified effect evidence plus
explicit retry safety.

`ExecutionMetricLabels::project()` accepts only `{code, category, operation}` and
rejects run/session ids, messages, tool names, URLs, arguments, and causes. This
bounds metric labels; it is not an exporter and does not redact every event or
adapter payload.

## Verification And Gaps

```powershell
& D:/dev/php/php.exe language/php/tests/run.php
& D:/dev/php/php.exe language/php/tests/candidate.php
& D:/dev/php/php.exe language/php/conformance/run.php
& D:/dev/php/php.exe language/php/conformance/run.php --check-api
```

Conformance runs the active 0.3.0 vector groups. Named execution tests live in
`tests/execution.php` and run from both native test commands. The packaging
regression stages the split artifact and runs allow plus deny governance from an
isolated consumer. `tests/package_governance_consumer.php` loads a staged
packaged artifact through `PRAXO_PACKAGE_AUTOLOAD` and repeats the governed
allow plus deny scenarios without a checkout fallback.

Remaining honest gaps: the legacy constructor does not enforce governed defaults;
service dependencies are not deep-frozen; legacy classification covers a finite
reviewed subset; the metric-label helper is not a metrics exporter; and real
provider/exporters are not exercised by these deterministic tests.
