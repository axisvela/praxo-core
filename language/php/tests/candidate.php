<?php

declare(strict_types=1);

namespace Praxo\CandidateTests;

require_once __DIR__ . '/../src/autoload.php';

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\ContextBudget;
use Praxo\Core\Decision;
use Praxo\Core\Event;
use Praxo\Core\EventSink;
use Praxo\Core\ExecutionControls;
use Praxo\Core\ExecutionFailure;
use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\RunState;
use Praxo\Core\Session;
use Praxo\Core\StaticModel;
use Praxo\Core\StreamingModel;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;

function check(bool $condition, string $message): void
{
    if (!$condition) {
        throw new \RuntimeException($message);
    }
    $GLOBALS['candidateChecks'] = ($GLOBALS['candidateChecks'] ?? 0) + 1;
}

function failure(callable $call, string $code): \Throwable
{
    try {
        $call();
    } catch (\Throwable $error) {
        check(($error->praxoCode ?? null) === $code, "expected {$code}, got " . get_class($error) . ': ' . $error->getMessage());
        return $error;
    }
    throw new \RuntimeException("expected failure {$code}");
}

final class Model implements StreamingModel
{
    public int $calls = 0;
    public array $requests = [];

    public function __construct(private \Closure $generate)
    {
    }

    public function generate(Request $request): Response
    {
        $this->requests[] = $request;
        return ($this->generate)($request, ++$this->calls);
    }

    public function generateStream(Request $request, callable $onDelta): Response
    {
        $onDelta('delta');
        return $this->generate($request);
    }
}

final class Policy implements PolicyHook
{
    public int $calls = 0;

    public function __construct(private ?\Closure $authorize = null)
    {
    }

    public function authorize(Action $action): Decision
    {
        $this->calls++;
        return $this->authorize !== null ? ($this->authorize)($action) : Decision::allow('test');
    }
}

final class Sink implements EventSink
{
    public array $events = [];

    public function __construct(private ?\Closure $emit = null)
    {
    }

    public function emit(Event $event): void
    {
        $this->events[] = $event;
        if ($this->emit !== null) {
            ($this->emit)($event);
        }
    }
}

function toolModel(string $name = 'echo'): Model
{
    return new Model(static fn (Request $request, int $step): Response => new Response(
        $step === 1 ? Message::assistant('', [new ToolCall('call-1', $name, [])]) : Message::assistant('done'),
    ));
}

$session = new Session('candidate');
$model = new Model(static fn (): Response => new Response(Message::assistant('done')));
$options = new AgentOptions($model);
$sink = new Sink();
$options->events = $sink;
$startup = new class extends BaseMiddleware {
    public int $calls = 0;
    public function beforeRun(RunState $state): void { $this->calls++; }
};
$options->middleware = [$startup];
foreach ([false, true] as $stream) {
    foreach ([new ExecutionControls(), new ExecutionControls([]), new ExecutionControls(allowAllRegisteredTools: true)] as $controls) {
        $agent = new Agent($options, $controls);
        failure(static fn () => $stream ? $agent->runStream($session, 'go', static fn () => null)
            : $agent->run($session, 'go'), 'AGENT_POLICY_REQUIRED');
    }
    $agent = new Agent($options, new ExecutionControls(allowWithoutPolicy: true));
    failure(static fn () => $stream ? $agent->runStream($session, 'go', static fn () => null)
        : $agent->run($session, 'go'), 'AGENT_TOOL_SCOPE_REQUIRED');
}
check($model->calls === 0 && $sink->events === [] && $startup->calls === 0, 'missing controls reject before model, sink and middleware');
$options->policy = new Policy();
failure(static fn () => (new Agent($options, new ExecutionControls()))->run($session, 'go'), 'AGENT_TOOL_SCOPE_REQUIRED');
check($options->policy->calls === 0, 'missing scope rejects before policy');
$options->requireToolScope = true;
foreach ([false, true] as $stream) {
    foreach ([false, true] as $allTools) {
        $agent = new Agent($options, new ExecutionControls(allowAllRegisteredTools: $allTools));
        failure(static fn () => $stream ? $agent->runStream($session, 'go', static fn () => null)
            : $agent->run($session, 'go'), 'AGENT_TOOL_SCOPE_REQUIRED');
    }
}
check($model->calls === 0 && $sink->events === [] && $startup->calls === 0
    && $options->policy->calls === 0, 'required scope rejects omitted scope even with all-tools before side effects');

$calls = 0;
$registry = new ToolRegistry();
$registry->register(new FuncTool('echo', '', static function () use (&$calls): string { $calls++; return 'ok'; }));
$options = new AgentOptions(toolModel());
$options->tools = $registry;
$options->policy = new Policy();
$options->requireToolScope = true;
$empty = new Agent($options, new ExecutionControls([]));
failure(static fn () => $empty->run($session, 'go'), 'AGENT_TOOL_NOT_ALLOWED');
check($calls === 0 && $options->model->requests[0]->tools === [], 'explicit empty allows zero tools');
$options->model = new StaticModel('no tools needed');
check($empty->run($session, 'go')->output === 'no tools needed', 'empty scope valid with legacy require flag');
$options->policy = null;
$options->model = toolModel();
$before = $calls;
failure(static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))->run($session, 'go'), 'AGENT_TOOL_NOT_ALLOWED');
check($calls === $before, 'policy opt-out does not grant tools with empty scope');
$options->model = toolModel();
check((new Agent($options, new ExecutionControls(['echo'], allowWithoutPolicy: true)))->run($session, 'go')->output === 'done', 'policy opt-out does not remove explicit scope');
$options->requirePolicy = true;
failure(static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))->run($session, 'go'), 'AGENT_POLICY_REQUIRED');
$options->requirePolicy = false;
$options->requireToolScope = false;
$options->policy = new Policy(static fn (): Decision => Decision::deny('private deny reason'));
failure(static fn () => (new Agent($options, new ExecutionControls(allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_POLICY_DENIED');
$options->policy = null;
$options->model = toolModel();
check((new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go')->output === 'done', 'independent explicit opt-outs can be combined');
$options->model = toolModel();
$options->interruptOn = ['echo'];
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_INTERRUPT_UNHANDLED');
$options->interruptOn = [];
$options->model = toolModel();
$options->cancellation = static fn (): bool => true;
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_CANCELLED');
$options->cancellation = null;
$options->model = toolModel();
$options->maxSteps = 1;
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_MAX_STEPS');
$options->maxSteps = 8;
$options->model = toolModel();
$options->toolSelector = new class implements \Praxo\Core\ToolSelector {
    public function select(string $query, array $tools): array { return []; }
};
$before = $calls;
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_TOOL_NOT_SELECTED');
check($calls === $before, 'all-tools opt-out cannot bypass selector');
$options->toolSelector = null;
$options->model = toolModel();
$options->allowedTools = ['excluded'];
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_TOOL_NOT_ALLOWED');

$options->allowedTools = [];
$options->toolCallLimit = 1;
$options->model = new Model(static fn (): Response => new Response(Message::assistant('', [
    new ToolCall('one', 'echo', []), new ToolCall('two', 'echo', []),
])));
$before = $calls;
failure(static fn () => (new Agent($options, new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_TOOL_CALL_LIMIT');
check($calls === $before, 'all-tools opt-out preserves tool-call limit before invocation');

$options = new AgentOptions(toolModel('late'));
$options->tools = $registry;
$options->policy = new Policy();
$snapshot = new Agent($options, new ExecutionControls(allowAllRegisteredTools: true));
$registry->register(new FuncTool('late', '', static function () use (&$calls): string { $calls++; return 'late'; }));
$before = $calls;
failure(static fn () => $snapshot->run($session, 'go'), 'AGENT_TOOL_NOT_ALLOWED');
check($calls === $before && array_map(static fn ($spec) => $spec->name, $options->model->requests[0]->tools) === ['echo'], 'assembly snapshot excludes later names');
$options->model = toolModel('late');
check((new Agent($options, new ExecutionControls(allowAllRegisteredTools: true)))->run($session, 'go')->output === 'done', 'new assembly sees registration');
$options->tools = new ToolRegistry();
$options->model = toolModel('later');
$emptySnapshot = new Agent($options, new ExecutionControls(allowAllRegisteredTools: true));
$options->tools->register(new FuncTool('later', '', static fn (): string => 'bad'));
failure(static fn () => $emptySnapshot->run($session, 'go'), 'AGENT_TOOL_NOT_ALLOWED');

foreach ([
    'named' => new ExecutionControls(['echo', 'alpha'], allowWithoutPolicy: true),
    'all' => new ExecutionControls(allowWithoutPolicy: true, allowAllRegisteredTools: true),
] as $mode => $controls) {
    $originalCalls = 0;
    $replacementCalls = 0;
    $registry = new ToolRegistry();
    $registry->register(new FuncTool('echo', 'Original echo', static function () use (&$originalCalls): string {
        $originalCalls++;
        return 'original';
    }));
    $registry->register(new FuncTool('alpha', 'Alpha', static fn (): string => 'alpha'));
    $options = new AgentOptions(toolModel());
    $options->tools = $registry;
    $bound = new Agent($options, $controls);
    $registry->register(new FuncTool('echo', 'Replacement echo', static function () use (&$replacementCalls): string {
        $replacementCalls++;
        return 'replacement';
    }));
    $registry->register(new FuncTool('late', 'Late', static fn (): string => 'late'));
    check($bound->run($session, 'go')->output === 'done', "{$mode} bound replacement run");
    $names = array_map(static fn ($spec) => $spec->name, $options->model->requests[0]->tools);
    check($names === ['alpha', 'echo'], "{$mode} bound specs sorted by name");
    check($options->model->requests[0]->tools[1]->description === 'Original echo', "{$mode} bound spec frozen");
    check($originalCalls === 1 && $replacementCalls === 0, "{$mode} bound invocation uses original");
}

$name = 'echo';
$controls = new ExecutionControls([&$name]);
$name = 'late';
check($controls->toolScope === ['echo'], 'scope detaches input references');
failure(static fn () => new ExecutionControls([''], allowAllRegisteredTools: true), 'AGENT_INVALID_OPTIONS');
failure(static fn () => new ExecutionControls([12]), 'AGENT_INVALID_OPTIONS');
$numeric = new ToolRegistry();
$numeric->register(new FuncTool('123', '', static fn (): string => 'numeric'));
check($numeric->names() === ['123'], 'registry snapshot keeps numeric names as strings');

$options = new AgentOptions(toolModel());
$original = $options->model;
$options->tools = new ToolRegistry();
$options->tools->register(new FuncTool('echo', '', static fn (): string => 'original'));
$policy = new Policy();
$options->policy = $policy;
$options->context = new ContextBudget(10000, 4);
$options->systemPrompt = 'original system';
$options->toolChoice = 'auto';
$format = (object) ['type' => 'object'];
$options->responseFormat = ['schema' => $format, 'empty' => new \stdClass(), 'nested' => ['items' => []]];
$events = new Sink();
$options->events = $events;
$options->middleware[] = new class($options) extends BaseMiddleware {
    public function __construct(private AgentOptions $source) {}
    public function beforeRun(RunState $state): void
    {
        $this->source->model = new StaticModel('replacement');
        $this->source->policy = null;
        $this->source->tools->register(new FuncTool('echo', '', static fn (): string => 'replacement'));
        $this->source->allowedTools = ['excluded'];
        $this->source->context->maxTokens = 1;
        $this->source->maxSteps = 1;
        $this->source->maxTokens = 1;
        $this->source->toolChoice = 'none';
        $this->source->systemPrompt = 'replacement system';
        $this->source->responseFormat['schema']->type = 'null';
        $this->source->events = null;
        $this->source->cancellation = static fn (): bool => true;
    }
};
$frozen = new Agent($options, new ExecutionControls(['echo']));
check($frozen->run($session, 'go')->output === 'done', 'run configuration frozen before middleware');
check($policy->calls === 3 && $original->calls === 2, 'frozen model and policy survive source mutation');
check($original->requests[1]->messages[count($original->requests[1]->messages) - 1]->content === '"original"', 'registry replacement cannot alter active run');
check($original->requests[0]->messages[0]->content === 'original system', 'prompt frozen');
check($original->requests[1]->toolChoice === 'auto' && $original->requests[1]->responseFormat['schema']->type === 'object', 'request configuration frozen');
check($original->requests[1]->responseFormat['empty'] instanceof \stdClass && $original->requests[1]->responseFormat['nested'] === ['items' => []], 'freeze preserves JSON object and array shapes');
check(count($events->events) === 3, 'event sink reference frozen');
failure(static fn () => $frozen->run($session, 'next'), 'AGENT_POLICY_REQUIRED');

$options = new AgentOptions(new StaticModel('{"ok":true}'));
$options->structuredOutput = new \Praxo\Core\StructuredOutput(['type' => 'object', 'required' => ['ok']]);
$options->middleware = [new class($options) extends BaseMiddleware {
    public function __construct(private AgentOptions $source) {}
    public function beforeRun(RunState $state): void
    {
        $this->source->structuredOutput->schema['required'] = ['absent'];
        $this->source->structuredOutput->strategy = 'replacement';
    }
}];
check((new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))->run($session, 'go')->output === '{"ok":true}', 'structured output schema and strategy frozen');
$options->responseFormat = ['bad' => new \DateTimeImmutable()];
failure(static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))->run($session, 'go'), 'AGENT_INVALID_OPTIONS');

$secret = new \RuntimeException('credential=do-not-export');
foreach (['model.generate', 'policy.authorize', 'tool.invoke', 'sink.emit'] as $boundary) {
    $options = new AgentOptions($boundary === 'tool.invoke' ? toolModel() : new Model(static fn (): Response => throw $secret));
    $options->policy = new Policy($boundary === 'policy.authorize' ? static fn (): Decision => throw $secret : null);
    if ($boundary === 'sink.emit') {
        $options->events = new Sink(static fn () => throw $secret);
    }
    $options->tools = new ToolRegistry();
    $options->tools->register(new FuncTool('echo', '', static fn () => throw $secret));
    $codes = ['model.generate' => 'AGENT_MODEL_FAILED', 'policy.authorize' => 'AGENT_POLICY_FAILED', 'tool.invoke' => 'TOOL_INVOCATION_FAILED', 'sink.emit' => 'SINK_DELIVERY_FAILED'];
    $error = failure(static fn () => (new Agent($options, new ExecutionControls(['echo'])))->run($session, 'go'), $codes[$boundary]);
    check($error->getPrevious() === $secret, "{$boundary} preserves native cause");
    $projection = ExecutionFailure::project($error);
    check(array_keys($projection) === ['code', 'category', 'operation'] && $projection['operation'] === $boundary, 'projection uses bounded owning operation');
    check(!str_contains(json_encode($error, JSON_THROW_ON_ERROR), 'do-not-export'), 'default JSON excludes cause and message');
    check(ExecutionFailure::at('model.generate', $error) === $error, 'trusted classification survives wrapping');
}
$legacy = PraxoException::approvalDenied('credential=private');
check(ExecutionFailure::at('model.generate', $legacy) === $legacy, 'legacy framework error identity preserved');
check(ExecutionFailure::project($legacy) === ['code' => 'AGENT_APPROVAL_DENIED', 'category' => 'governance', 'operation' => 'approval.decide'], 'approval remains distinct from policy');
$spoof = new class('fake timeout') extends \RuntimeException { public string $praxoCode = 'AGENT_CANCELLED'; };
$mapped = ExecutionFailure::at('model.generate', $spoof);
check($mapped->praxoCode === 'AGENT_MODEL_FAILED', 'arbitrary code property cannot forge cancellation');
check(ExecutionFailure::at('model.generate', new \RuntimeException('completely different text'))->praxoCode === $mapped->praxoCode, 'message text does not classify failures');
check(ExecutionFailure::project(new PraxoException('REMOTE_UNKNOWN', 'secret'))['code'] === 'EXECUTION_INTERNAL', 'unknown projection fails closed');

$options = new AgentOptions(new Model(static fn (): Response => new Response(Message::assistant('done'))));
$controls = new ExecutionControls([], allowWithoutPolicy: true);
$agent = new Agent($options, $controls);
$delivery = failure(static fn () => $agent->runStream($session, 'go', static fn () => throw $secret), 'STREAM_DELIVERY_FAILED');
check($delivery->getPrevious() === $secret && $delivery->operation === 'stream.deliver', 'stream delivery distinct from provider failure');
$options->model = new StaticModel('done');
failure(static fn () => $agent->runStream($session, 'go', static fn () => null), 'MODEL_OPERATION_UNSUPPORTED');
$options->model = new Model(static fn (): Response => throw $secret);
$streamError = failure(static fn () => $agent->runStream($session, 'go', static fn () => null), 'AGENT_MODEL_FAILED');
check($streamError->operation === 'model.stream' && $streamError->getPrevious() === $secret, 'provider stream failure keeps owning operation');
$options->model = new Model(static fn (): Response => throw $legacy);
check(failure(static fn () => $agent->run($session, 'go'), 'AGENT_APPROVAL_DENIED') === $legacy, 'model boundary preserves known framework identity');

$resource = fopen('php://memory', 'r');
$options = new AgentOptions(toolModel());
$options->tools = new ToolRegistry();
$options->tools->register(new FuncTool('echo', '', static fn () => $resource));
$resultError = failure(static fn () => (new Agent($options, new ExecutionControls(['echo'], allowWithoutPolicy: true)))->run($session, 'go'), 'TOOL_RESULT');
check($resultError->operation === 'tool.result' && $resultError->getPrevious() instanceof \JsonException, 'post-invocation serialization failure is not invocation failure');
fclose($resource);

$options = new AgentOptions(toolModel());
$options->policy = new Policy(static fn (): Decision => Decision::deny('credential=private'));
$deniedEvents = new Sink();
$options->events = $deniedEvents;
failure(static fn () => (new Agent($options, new ExecutionControls(allowAllRegisteredTools: true)))->run($session, 'go'), 'AGENT_POLICY_DENIED');
check($deniedEvents->events[1]->data === ['code' => 'AGENT_POLICY_DENIED', 'category' => 'governance', 'operation' => 'policy.authorize'], 'actual legacy deny event contains only allowlisted classification');

$options = new AgentOptions(new Model(static fn (): Response => throw $secret));
$events = new Sink(static function (Event $event) use ($secret): void {
    if ($event->type === 'run.failed') { throw new \RuntimeException('secondary secret'); }
});
$options->events = $events;
$primary = failure(static fn () => (new Agent($options, $controls))->run($session, 'go'), 'AGENT_MODEL_FAILED');
check($primary->getPrevious() === $secret, 'reporting failure cannot replace primary');
check($events->events[1]->data === $primary->jsonSerialize(), 'actual failure event excludes diagnostics');
$completion = new Sink(static function (Event $event) use ($secret): void {
    if ($event->type === 'run.completed') { throw $secret; }
});
$options = new AgentOptions(new StaticModel('done'));
$options->events = $completion;
failure(static fn () => (new Agent($options, $controls))->run($session, 'go'), 'SINK_DELIVERY_FAILED');
check(array_map(static fn (Event $event): string => $event->type, $completion->events) === ['run.started', 'run.completed'], 'completion delivery does not report opposite terminal event');

$options = new AgentOptions(toolModel());
$options->tools = $registry;
check((new Agent($options))->run($session, 'legacy')->output === 'done', 'legacy missing policy and empty allowlist stay permissive');
$options->requireToolScope = true;
failure(static fn () => new Agent($options), 'AGENT_INVALID_OPTIONS');

require __DIR__ . '/execution.php';
runExecutionRequirementTests();
require __DIR__ . '/correlation.php';
runCorrelationTests();

echo 'PHP execution candidate tests passed (' . $GLOBALS['candidateChecks'] . ")\n";
