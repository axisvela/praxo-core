# PHP Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not PHP acceptance of spec 0.3.0. The Composer
package version remains 0.13.0 and the shipped conformance binding remains 0.2.0.
Do not publish this working tree as the existing release.

## Opt In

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
The required typed `AgentOptions::$model` is unchanged; no nullable-model API or
missing-model classification is introduced.

`toolScope: []` is valid and advertises and permits no tools, including when
`requireToolScope` is set. `allowWithoutPolicy` and `allowAllRegisteredTools` are
independent explicit opt-outs. Neither disables an existing Policy, approval,
selector, cancellation or resource limits. `requirePolicy` still prevents a
missing Policy even with the Policy opt-out.

`new ExecutionControls(allowAllRegisteredTools: true)` snapshots registry names
when the Agent is assembled, without calling tool `spec()` implementations.
Later registrations do not expand this Agent's authority, even if the snapshot
was empty. Build another Agent to refresh the snapshot. A scope and the all-tools
opt-out cannot be combined. Scope names must be nonempty strings; an unregistered
but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND` when used.
This is a name snapshot, not a permanent binding to tool object identities.

## Compatibility And Freeze

`new Agent($options)` remains the shipped compatibility path: missing Policy and
an empty `allowedTools` list are permissive; legacy required-control constructor
checks and error identities remain unchanged. Adopting the second constructor
argument is explicit and can introduce earlier rejections. Do not switch all
consumers implicitly. Candidate controls do not infer scope from legacy
`allowedTools`; a nonempty legacy list only further restricts candidate scope.

At candidate run entry, the effective option record, registry membership,
ContextBudget, response-format data and StructuredOutput configuration are
copied. Middleware lists, limits, approval callbacks, model, Policy, sink and
other dependency references are selected before callbacks. Mutating the source
options during a run cannot swap these references, widen scope, replace registry
entries, or change the copied budgets/request configuration. Later runs take a
new configuration copy and repeat validation. Each run builds its middleware
assembly from that copy.

Response-format and schema data must use plain JSON values (arrays, `stdClass`
objects and scalars), with bounded nesting. Copies preserve object/array shapes;
custom objects and resources in configuration are rejected rather than executing
their serialization or clone callbacks.

Models, tools, policies, arbitrary middleware, selectors, redactors, closures and
sinks remain caller-owned service objects. Their internal mutable state is not
deep-cloned or made thread-safe; these dependencies must enforce their own
invariants. This limitation prevents claiming complete GOV-04 acceptance or a
general immutable runtime.

## Candidate Errors

`ExecutionFailure` is a candidate-only RuntimeException with local native causes
available through `getPrevious()`. It is not a subclass of the final legacy
`PraxoException`; candidate consumers should handle both or catch `Throwable`.
The existing `PraxoException` API and wire serialization are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool invocation, tool-result serialization,
event-sink emission and stream-consumer delivery. Unsupported streaming has its
own candidate code, distinct from delivery failure. Native timeouts and arbitrary
`praxoCode` properties do not establish deadline/cancellation identity.

`ExecutionFailure::at` preserves existing framework exception objects and their
identities rather than classifying by message. Its boundary vocabulary is finite;
unknown boundary labels are rejected. `jsonSerialize()` and
`ExecutionFailure::project()` expose only `code`, `category`, and `operation`.
Projection preserves a finite subset of unambiguous legacy classifications;
unsupported or unknown classifications project as `EXECUTION_INTERNAL`. In
particular, multi-operation legacy codes are not guessed from messages. The
original exception remains available locally.

Candidate `run.failed` events use this projection, never raw exception messages.
Failure-reporting sink errors do not replace an existing primary failure.
Failure delivering `run.completed` does not emit an opposite `run.failed` event.
These are limited safeguards, not an execution outcome/effect-certainty protocol.
Tool-call events can still contain arguments under the existing event contract;
this change is not a blanket redaction of every event or adapter exporter.

## Verification And Gaps

```powershell
& D:/dev/php/php.exe language/php/tests/run.php
& D:/dev/php/php.exe language/php/tests/candidate.php
& D:/dev/php/php.exe language/php/conformance/run.php
& D:/dev/php/php.exe language/php/conformance/run.php --check-api
```

The existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run separately and within the native suite; no new fixture
groups or published release declarations are implied. API candidate metadata in
`api/candidate.json` selects the unreleased 0.14.0 snapshot, leaving released
snapshots intact. Regenerate through the existing reflection runner:

```powershell
& D:/dev/php/php.exe language/php/conformance/run.php --write-candidate-api
```

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code. Default error projection alone does not establish
metrics/exporter conformance or full ERR/OBS acceptance.
