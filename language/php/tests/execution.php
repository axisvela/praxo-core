<?php

declare(strict_types=1);

namespace Praxo\CandidateTests;

use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\EffectCertainty;
use Praxo\Core\EffectEvidence;
use Praxo\Core\Event;
use Praxo\Core\ExecutionControls;
use Praxo\Core\ExecutionDeadline;
use Praxo\Core\ExecutionFailure;
use Praxo\Core\ExecutionMetricLabels;
use Praxo\Core\ExecutionOutcome;
use Praxo\Core\ExecutionSecondaryErrors;
use Praxo\Core\MemoryOutcomeLedger;
use Praxo\Core\OutcomeLedger;
use Praxo\Core\OutcomeRecord;
use Praxo\Core\FuncTool;
use Praxo\Core\Interrupt;
use Praxo\Core\InterruptAction;
use Praxo\Core\InterruptDecision;
use Praxo\Core\Json;
use Praxo\Core\Message;
use Praxo\Core\MiddlewareToolCall;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Roles;
use Praxo\Core\RunResult;
use Praxo\Core\Session;
use Praxo\Core\StaticModel;
use Praxo\Core\StreamingModel;
use Praxo\Core\StreamKinds;
use Praxo\Core\StreamPart;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;
use Praxo\Core\ToolResult;

final class HistoryModel implements StreamingModel
{
    public array $requests = [];

    public function __construct(private Message $proposal)
    {
    }

    public function generate(Request $request): Response
    {
        $this->requests[] = $request;
        if (count($this->requests) === 1) {
            return new Response($this->proposal);
        }
        return new Response(Message::assistant('final'));
    }

    public function generateStream(Request $request, callable $onDelta): Response
    {
        $onDelta('delta');
        return $this->generate($request);
    }
}

final class CancelFlag
{
    public bool $value = false;
}

final class ToolObserver extends BaseMiddleware
{
    public array $names = [];

    public function afterTool(MiddlewareToolCall $call, ToolResult $result): void
    {
        $this->names[] = $call->call->name;
    }
}

final class AfterRunProbe extends BaseMiddleware
{
    public int $calls = 0;
    public bool $sawResult = false;
    public bool $sawError = false;

    public function afterRun(?RunResult $result, ?PraxoException $error): void
    {
        $this->calls++;
        $this->sawResult = $result !== null;
        $this->sawError = $error !== null;
    }
}

function exec01_effective_call_history(): void
{
    foreach (['middleware-replace', 'hitl-edit', 'middleware-skip'] as $mode) {
        $executed = ['echo' => 0, 'replacement' => 0, 'untouched' => 0, 'edit' => 0];
        $registry = new ToolRegistry();
        $registry->register(new FuncTool('echo', '', static function (array $arguments) use (&$executed): string {
            $executed['echo']++;
            return 'echo-result';
        }));
        $registry->register(new FuncTool('replacement', '', static function (array $arguments) use (&$executed): string {
            $executed['replacement']++;
            return 'replacement-result';
        }));
        $registry->register(new FuncTool('untouched', '', static function (array $arguments) use (&$executed): string {
            $executed['untouched']++;
            return 'untouched-result';
        }));
        $registry->register(new FuncTool('edit', '', static function (array $arguments) use (&$executed): string {
            $executed['edit']++;
            return 'edit-result';
        }));

        $first = $mode === 'hitl-edit'
            ? new ToolCall('edit-id', 'edit', ['value' => 'original'])
            : new ToolCall('original-id', 'echo', ['value' => ['text' => 'original']]);
        $proposal = Message::assistant('proposal', [
            $first,
            new ToolCall('untouched-id', 'untouched', ['value' => 'untouched']),
        ]);

        $model = new HistoryModel($proposal);
        $options = new AgentOptions($model);
        $options->tools = $registry;
        $options->policy = new Policy();
        if ($mode === 'middleware-replace' || $mode === 'middleware-skip') {
            $options->middleware = [new class($mode) extends BaseMiddleware {
                public function __construct(private string $mode)
                {
                }

                public function beforeTool(MiddlewareToolCall $call): void
                {
                    if ($call->call->id !== 'original-id') {
                        return;
                    }
                    $call->call = new ToolCall('replacement-id', 'replacement', ['value' => ['text' => 'edited']]);
                    if ($this->mode === 'middleware-skip') {
                        $call->skip = true;
                        $call->result = 'synthetic';
                    }
                }
            }];
        } else {
            $options->interruptOn = ['edit'];
            $options->onInterruptDecision = static fn (Interrupt $interrupt): InterruptDecision
                => new InterruptDecision(InterruptAction::EDIT, ['value' => 'edited']);
        }
        $scope = $mode === 'hitl-edit' ? ['edit', 'untouched'] : ['echo', 'replacement', 'untouched'];
        $agent = new Agent($options, new ExecutionControls($scope));
        $result = $agent->run(new Session('exec01'), 'go');
        check($result->output === 'final', "EXEC-01 {$mode}: run completes");
        check(count($model->requests) === 2, "EXEC-01 {$mode}: two model calls");

        $next = $model->requests[1];
        $assistant = null;
        $assistantCount = 0;
        $byId = [];
        foreach ($next->messages as $message) {
            if ($message->role === Roles::ASSISTANT && $message->toolCalls !== []) {
                $assistant = $message;
                $assistantCount++;
            }
            if ($message->role === Roles::TOOL) {
                $byId[$message->toolId] = $message->content;
            }
        }
        check($assistant !== null, "EXEC-01 {$mode}: assistant history present");
        check($assistantCount === 1, "EXEC-01 {$mode}: proposal history recorded once");
        $calls = $assistant->toolCalls;
        check(count($calls) === 2, "EXEC-01 {$mode}: both calls recorded");
        $firstCall = $calls[0];
        if ($mode === 'middleware-replace' || $mode === 'middleware-skip') {
            check(
                $firstCall->id === 'replacement-id'
                && $firstCall->name === 'replacement'
                && $firstCall->arguments === ['value' => ['text' => 'edited']],
                "EXEC-01 {$mode}: effective replacement recorded",
            );
        } else {
            check(
                $firstCall->id === 'edit-id'
                && $firstCall->name === 'edit'
                && $firstCall->arguments === ['value' => 'edited'],
                "EXEC-01 {$mode}: approval edit recorded",
            );
        }
        check(
            $calls[1]->id === 'untouched-id' && $calls[1]->name === 'untouched',
            "EXEC-01 {$mode}: untouched call preserved",
        );
        $ids = array_map(static fn (ToolCall $call): string => $call->id, $calls);
        $names = array_map(static fn (ToolCall $call): string => $call->name, $calls);
        check(!in_array('original-id', $ids, true), "EXEC-01 {$mode}: no stale original id");
        check(!in_array('echo', $names, true), "EXEC-01 {$mode}: no stale original name");
        $historyIds = [];
        foreach ($next->messages as $message) {
            foreach ($message->toolCalls as $call) {
                $historyIds[] = $call->id;
            }
            if ($message->toolId !== null) {
                $historyIds[] = $message->toolId;
            }
        }
        check(!in_array('original-id', $historyIds, true), "EXEC-01 {$mode}: no stale original id anywhere in history");

        if ($mode === 'middleware-skip') {
            check(($byId['replacement-id'] ?? null) === Json::encode('synthetic'), "EXEC-01 {$mode}: synthetic result pairs");
            check($executed['replacement'] === 0 && $executed['echo'] === 0, "EXEC-01 {$mode}: skipped tool not executed");
        } elseif ($mode === 'middleware-replace') {
            check(($byId['replacement-id'] ?? null) === Json::encode('replacement-result'), "EXEC-01 {$mode}: replacement result pairs");
            check($executed['replacement'] === 1 && $executed['echo'] === 0, "EXEC-01 {$mode}: replacement executed once");
        } else {
            check(($byId['edit-id'] ?? null) === Json::encode('edit-result'), "EXEC-01 {$mode}: edit result pairs");
            check($executed['edit'] === 1, "EXEC-01 {$mode}: edited tool executed once");
        }
        check(($byId['untouched-id'] ?? null) === Json::encode('untouched-result'), "EXEC-01 {$mode}: untouched result pairs");

        $original = $proposal->toolCalls;
        check($original[0]->id === ($mode === 'hitl-edit' ? 'edit-id' : 'original-id'), "EXEC-01 {$mode}: proposal id not mutated");
        check($original[0]->name === ($mode === 'hitl-edit' ? 'edit' : 'echo'), "EXEC-01 {$mode}: proposal name not mutated");
        check(
            $original[0]->arguments === ($mode === 'hitl-edit' ? ['value' => 'original'] : ['value' => ['text' => 'original']]),
            "EXEC-01 {$mode}: proposal arguments not mutated",
        );
    }
}

function exec02_stream_model_middleware(): void
{
    foreach ([false, true] as $stream) {
        $order = [];
        $model = new Model(static fn (): Response => new Response(Message::assistant('done')));
        $options = new AgentOptions($model);
        $wrap = static function (string $name) use (&$order): callable {
            return static function (callable $next) use (&$order, $name): callable {
                return static function (Request $request) use (&$order, $name, $next): Response {
                    $order[] = $name;
                    return $next($request);
                };
            };
        };
        $options->modelMiddleware = [$wrap('outer'), $wrap('inner')];
        $agent = new Agent($options, new ExecutionControls([], allowWithoutPolicy: true));
        if ($stream) {
            $deltas = [];
            $result = $agent->runStream(new Session('exec02'), 'go', static function (string $delta) use (&$deltas): void {
                $deltas[] = $delta;
            });
            check($deltas === ['delta'], 'EXEC-02 streaming delivers deltas');
        } else {
            $result = $agent->run(new Session('exec02'), 'go');
        }
        check($result->output === 'done', 'EXEC-02 run completes');
        check($order === ['outer', 'inner'], ($stream ? 'stream' : 'non-stream') . ' EXEC-02 model middleware ordering');
    }
}

function exec03_batch_outcome_observation(): void
{
    $primary = new \RuntimeException('first failure');
    $calls = ['fail' => 0, 'ok' => 0];
    $registry = new ToolRegistry();
    $registry->register(new FuncTool('fail', '', static function (array $arguments) use (&$calls, $primary): string {
        $calls['fail']++;
        throw $primary;
    }));
    $registry->register(new FuncTool('ok', '', static function (array $arguments) use (&$calls): string {
        $calls['ok']++;
        return 'ok-result';
    }));
    $model = new Model(static fn (Request $request, int $step): Response => new Response(
        $step === 1
            ? Message::assistant('', [new ToolCall('f1', 'fail', []), new ToolCall('o1', 'ok', [])])
            : Message::assistant('done'),
    ));
    $observer = new ToolObserver();
    $options = new AgentOptions($model);
    $options->tools = $registry;
    $options->maxParallelTools = 2;
    $options->middleware = [$observer];
    $options->batchToolInvoker = static function (array $invocable, int $maxParallel): array {
        $values = [];
        foreach ($invocable as $entry) {
            try {
                $values[] = $entry['tool']->invoke($entry['call']->arguments);
            } catch (\Throwable $error) {
                $values[] = new ToolResult(null, $error);
            }
        }
        return $values;
    };
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls(['fail', 'ok'], allowWithoutPolicy: true)))
            ->run(new Session('exec03'), 'go'),
        'TOOL_INVOCATION_FAILED',
    );
    check($error->getPrevious() === $primary, 'EXEC-03 first tool error is primary');
    check($calls['fail'] === 1 && $calls['ok'] === 1, 'EXEC-03 both started tools executed once');
    check($observer->names === ['fail', 'ok'], 'EXEC-03 every started outcome observed after failure');
}

function exec04_cancellation_commit_ordering(): void
{
    $flag = new CancelFlag();
    $trace = [];
    $sink = new Sink(static function (Event $event) use (&$trace): void {
        $trace[] = 'event:' . $event->type;
    });
    $projections = [];
    $options = new AgentOptions(new StaticModel('done'));
    $options->events = $sink;
    $options->cancellation = static fn (): bool => $flag->value;
    $options->onStream = static function (StreamPart $part) use (&$projections, &$trace): void {
        if ($part->kind === StreamKinds::VALUES
            && is_array($part->data)
            && ($part->data['status'] ?? null) === 'cancelled') {
            $projections[] = [$part->step, $part->data];
            $trace[] = 'stream:cancelled';
        }
    };
    $options->middleware = [new class($flag) extends BaseMiddleware {
        public function __construct(private CancelFlag $flag)
        {
        }

        public function afterRun(?RunResult $result, ?PraxoException $error): void
        {
            $this->flag->value = true;
        }
    }];
    failure(
        static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('exec04'), 'go'),
        'AGENT_CANCELLED',
    );
    $types = array_map(static fn (Event $event): string => $event->type, $sink->events);
    check($types === ['run.started', 'run.failed'], 'EXEC-04 pre-commit cancellation prevents completion');
    check(count(array_filter($types, static fn (string $type): bool => $type === 'run.failed')) === 1, 'EXEC-04 exactly one terminal event');
    check(
        $projections === [[0, ['status' => 'cancelled', 'reason' => 'AGENT_CANCELLED']]],
        'EXEC-04 cancellation emits values projection',
    );
    check(
        $trace === ['event:run.started', 'stream:cancelled', 'event:run.failed'],
        'EXEC-04 cancellation projection precedes run.failed',
    );

    $throwingFlag = new CancelFlag();
    $throwingSink = new Sink();
    $throwingOptions = new AgentOptions(new StaticModel('done'));
    $throwingOptions->events = $throwingSink;
    $throwingOptions->cancellation = static fn (): bool => $throwingFlag->value;
    $throwingOptions->middleware = [new class($throwingFlag) extends BaseMiddleware {
        public function __construct(private CancelFlag $flag)
        {
        }

        public function afterRun(?RunResult $result, ?PraxoException $error): void
        {
            $this->flag->value = true;
        }
    }];
    $throwingOptions->onStream = static function (StreamPart $part): void {
        if ($part->kind === StreamKinds::VALUES
            && is_array($part->data)
            && ($part->data['status'] ?? null) === 'cancelled') {
            throw new \RuntimeException('stream failed');
        }
    };
    $throwing = failure(
        static fn () => (new Agent($throwingOptions, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('exec04-stream'), 'go'),
        'AGENT_CANCELLED',
    );
    check($throwing instanceof PraxoException, 'EXEC-04 stream failure preserves cancellation error');
    check(
        array_map(static fn (Event $event): string => $event->type, $throwingSink->events) === ['run.started', 'run.failed'],
        'EXEC-04 stream failure still emits run.failed',
    );

    $committed = new CancelFlag();
    $secondSink = new Sink(static function (Event $event) use ($committed): void {
        if ($event->type === 'run.completed') {
            $committed->value = true;
        }
    });
    $secondOptions = new AgentOptions(new StaticModel('done'));
    $secondOptions->events = $secondSink;
    $secondOptions->cancellation = static fn (): bool => $committed->value;
    $result = (new Agent($secondOptions, new ExecutionControls([], allowWithoutPolicy: true)))
        ->run(new Session('exec04'), 'go');
    check($result->output === 'done', 'EXEC-04 committed completion is not overwritten');
    $secondTypes = array_map(static fn (Event $event): string => $event->type, $secondSink->events);
    check($secondTypes === ['run.started', 'run.completed'], 'EXEC-04 no opposite terminal event after commit');
}

function exec05_primary_error_precedence(): void
{
    $primary = new \RuntimeException('primary tool failure');
    $registry = new ToolRegistry();
    $registry->register(new FuncTool('boom', '', static function (array $arguments) use ($primary): string {
        throw $primary;
    }));
    $sink = new Sink(static function (Event $event): void {
        if ($event->type === 'run.failed') {
            throw new \RuntimeException('reporting failure');
        }
    });
    $options = new AgentOptions(new Model(
        static fn (): Response => new Response(Message::assistant('', [new ToolCall('b1', 'boom', [])])),
    ));
    $options->tools = $registry;
    $options->events = $sink;
    $options->middleware = [new class extends BaseMiddleware {
        public function afterRun(?RunResult $result, ?PraxoException $error): void
        {
            throw new \RuntimeException('cleanup failure');
        }
    }];
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls(['boom'], allowWithoutPolicy: true)))
            ->run(new Session('exec05'), 'go'),
        'TOOL_INVOCATION_FAILED',
    );
    check($error->getPrevious() === $primary, 'EXEC-05 primary tool error survives cleanup and reporting failures');
    $types = array_values(array_filter(
        array_map(static fn (Event $event): string => $event->type, $sink->events),
        static fn (string $type): bool => str_starts_with($type, 'run.'),
    ));
    check($types === ['run.started', 'run.failed'], 'EXEC-05 reporting failure keeps the primary terminal event');
}

function exec06_completion_delivery_failure(): void
{
    $delivery = new \RuntimeException('sink down');
    $sink = new Sink(static function (Event $event) use ($delivery): void {
        if ($event->type === 'run.completed') {
            throw $delivery;
        }
    });
    $probe = new AfterRunProbe();
    $options = new AgentOptions(new StaticModel('done'));
    $options->events = $sink;
    $options->middleware = [$probe];
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('exec06'), 'go'),
        'SINK_DELIVERY_FAILED',
    );
    check($error->getPrevious() === $delivery, 'EXEC-06 completion delivery failure is reported separately');
    $types = array_map(static fn (Event $event): string => $event->type, $sink->events);
    check($types === ['run.started', 'run.completed'], 'EXEC-06 delivery failure does not emit opposite run.failed');
    check(
        $probe->calls === 1 && $probe->sawResult && !$probe->sawError,
        'EXEC-06 completion is not rolled back after delivery failure',
    );
}

function err03_effect_certainty(): void
{
    $cancellation = new PraxoException('AGENT_CANCELLED', 'cancelled');
    $modelFailure = ExecutionFailure::at('model.generate', new \RuntimeException('timeout'));
    $unknown = new EffectEvidence();
    $cancelOutcome = ExecutionOutcome::fromFailure($cancellation, $unknown, ExecutionOutcome::STATE_CANCELLED);
    check($cancelOutcome->executionState === 'cancelled', 'ERR-03 explicit execution state retained');
    check($cancelOutcome->reasonCode === 'AGENT_CANCELLED', 'ERR-03 reason code retained');
    check($cancelOutcome->effectCertainty === EffectCertainty::UNKNOWN, 'ERR-03 cancellation does not prove zero effect');
    check($cancelOutcome->retryAuthorized === false, 'ERR-03 cancellation alone does not authorize retry');
    check(
        $cancelOutcome->jsonSerialize() === [
            'executionState' => 'cancelled',
            'reasonCode' => 'AGENT_CANCELLED',
            'effectCertainty' => 'unknown',
            'retryAuthorized' => false,
        ],
        'ERR-03 outcome keeps state, reason and effects separate',
    );

    $timeoutOutcome = ExecutionOutcome::fromFailure($modelFailure, $unknown);
    check($timeoutOutcome->effectCertainty === EffectCertainty::UNKNOWN, 'ERR-03 timeout leaves effect certainty unknown');
    check($timeoutOutcome->retryAuthorized === false, 'ERR-03 timeout does not authorize retry');

    $committed = ExecutionOutcome::fromFailure($modelFailure, new EffectEvidence(effectVerified: true));
    check(
        $committed->effectCertainty === EffectCertainty::COMMITTED && $committed->retryAuthorized === false,
        'ERR-03 committed effect without explicit retry safety',
    );

    $noEffect = ExecutionOutcome::fromFailure($modelFailure, new EffectEvidence(preEffectVerified: true));
    check(
        $noEffect->effectCertainty === EffectCertainty::NO_EFFECT && $noEffect->retryAuthorized === false,
        'ERR-03 verified pre-effect failure reports no-effect',
    );

    $retry = ExecutionOutcome::fromFailure($modelFailure, new EffectEvidence(effectVerified: true, retrySafe: true));
    check($retry->retryAuthorized === true, 'ERR-03 explicit retry safety authorizes retry');
    $noEffectRetry = ExecutionOutcome::fromFailure($modelFailure, new EffectEvidence(preEffectVerified: true, retrySafe: true));
    check($noEffectRetry->retryAuthorized === true, 'ERR-03 verified no-effect with retry safety authorizes retry');

    try {
        new EffectEvidence(effectVerified: true, preEffectVerified: true);
        check(false, 'ERR-03 contradictory effect evidence accepted');
    } catch (\InvalidArgumentException) {
        check(true, 'ERR-03 contradictory effect evidence rejected');
    }
    try {
        new ExecutionOutcome(ExecutionOutcome::STATE_FAILED, 'X', EffectCertainty::UNKNOWN, true);
        check(false, 'ERR-03 retry with unknown effects accepted');
    } catch (\InvalidArgumentException) {
        check(true, 'ERR-03 retry with unknown effects rejected');
    }
    try {
        new ExecutionOutcome(ExecutionOutcome::STATE_FAILED, 'X', 'maybe', false);
        check(false, 'ERR-03 invalid effect certainty accepted');
    } catch (\InvalidArgumentException) {
        check(true, 'ERR-03 invalid effect certainty rejected');
    }

    $fromCancellation = ExecutionOutcome::fromFailure($cancellation, $unknown);
    $fromModel = ExecutionOutcome::fromFailure($modelFailure, $unknown);
    check(
        $fromCancellation->effectCertainty === $fromModel->effectCertainty
        && $fromCancellation->retryAuthorized === $fromModel->retryAuthorized,
        'ERR-03 effect certainty is independent of the reason code',
    );
    $success = ExecutionOutcome::fromSuccess('COMPLETED', new EffectEvidence(effectVerified: true));
    check(
        $success->executionState === 'completed'
        && $success->reasonCode === 'COMPLETED'
        && $success->effectCertainty === EffectCertainty::COMMITTED,
        'ERR-03 success outcome keeps state and certainty separate',
    );
}

function obs01_metric_labels(): void
{
    $error = ExecutionFailure::at('tool.invoke', new \RuntimeException('credential=do-not-export'));
    $labels = ExecutionMetricLabels::fromFailure($error);
    check(
        $labels === ['code' => 'TOOL_INVOCATION_FAILED', 'category' => 'tool', 'operation' => 'tool.invoke'],
        'OBS-01 bounded classification projection',
    );
    check(array_keys($labels) === ['code', 'category', 'operation'], 'OBS-01 only classification labels allowed');
    check(!str_contains(json_encode($labels, JSON_THROW_ON_ERROR), 'do-not-export'), 'OBS-01 projection excludes diagnostics');

    $rejected = [
        'runId' => 'run-123',
        'sessionId' => 'session-123',
        'message' => 'credential=do-not-export',
        'toolName' => 'echo',
        'url' => 'https://example.test/private',
        'arguments' => ['secret' => true],
        'cause' => 'do-not-export',
    ];
    foreach ($rejected as $key => $value) {
        $input = $labels;
        $input[$key] = $value;
        try {
            ExecutionMetricLabels::project($input);
            check(false, "OBS-01 accepted unbounded label {$key}");
        } catch (\InvalidArgumentException) {
            check(true, "OBS-01 rejected unbounded label {$key}");
        }
    }

    $missing = $labels;
    unset($missing['operation']);
    try {
        ExecutionMetricLabels::project($missing);
        check(false, 'OBS-01 accepted a missing label');
    } catch (\InvalidArgumentException) {
        check(true, 'OBS-01 rejected a missing label');
    }

    $nonString = $labels;
    $nonString['operation'] = 42;
    try {
        ExecutionMetricLabels::project($nonString);
        check(false, 'OBS-01 accepted a non-string label');
    } catch (\InvalidArgumentException) {
        check(true, 'OBS-01 rejected a non-string label');
    }
}

function p03_deadline_success_ledger(): void
{
    $remaining = null;
    $owned = false;
    $model = new Model(static function () use (&$remaining, &$owned): Response {
        $remaining = ExecutionDeadline::remaining();
        $owned = ExecutionDeadline::owned();
        return new Response(Message::assistant('done'));
    });
    $ledger = new MemoryOutcomeLedger();
    $options = new AgentOptions($model);
    $options->deadline = 1.0;
    $options->outcomeLedger = $ledger;
    $result = (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
        ->run(new Session('p03'), 'go');
    check($result->output === 'done', 'P0-3 deadline success output');
    check($remaining !== null && $remaining > 0.0, 'P0-3 deadline remaining propagated');
    check($owned, 'P0-3 deadline ownership propagated');
    check(!ExecutionDeadline::expired(), 'P0-3 deadline cleared expired');
    check(ExecutionDeadline::current() === null, 'P0-3 deadline context cleared');
    $records = $ledger->allRecords();
    check(count($records) === 1, 'P0-3 success ledger record count');
    check(
        $records[0]->state === 'succeeded'
        && $records[0]->reason === 'OK'
        && $records[0]->effectCertainty === EffectCertainty::UNKNOWN
        && $records[0]->retryAuthorized === false,
        'P0-3 success ledger fields',
    );
    $loaded = $ledger->loadOutcome($result->runId);
    check($loaded !== null && $loaded->state === 'succeeded', 'P0-3 ledger load');
}

function p03_deadline_expired_ledger(): void
{
    $ledger = new MemoryOutcomeLedger();
    $options = new AgentOptions(new Model(static function (): Response {
        usleep(50000);
        return new Response(Message::assistant('late'));
    }));
    $options->deadline = 0.01;
    $options->outcomeLedger = $ledger;
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('p03-expired'), 'go'),
        'AGENT_DEADLINE_EXCEEDED',
    );
    check(
        ExecutionFailure::project($error) === ['code' => 'AGENT_DEADLINE_EXCEEDED', 'category' => 'lifecycle', 'operation' => 'run.execute'],
        'P0-3 deadline classification',
    );
    check(!ExecutionDeadline::expired(), 'P0-3 expired deadline cleared');
    check(ExecutionDeadline::current() === null, 'P0-3 expired deadline context cleared');
    $records = $ledger->allRecords();
    check(count($records) === 1, 'P0-3 deadline ledger count');
    check(
        $records[0]->state === 'failed'
        && $records[0]->reason === 'AGENT_DEADLINE_EXCEEDED'
        && $records[0]->effectCertainty === EffectCertainty::UNKNOWN
        && $records[0]->retryAuthorized === false,
        'P0-3 deadline ledger fields',
    );

    $calls = 0;
    $immediate = new AgentOptions(new Model(static function () use (&$calls): Response {
        $calls++;
        return new Response(Message::assistant('unexpected'));
    }));
    $immediate->deadline = 0.0;
    failure(
        static fn () => (new Agent($immediate, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('p03-nonpositive'), 'go'),
        'AGENT_DEADLINE_EXCEEDED',
    );
    check($calls === 0, 'P0-3 non-positive deadline rejects before model');
}

function p03_cancellation_ledger(): void
{
    $ledger = new MemoryOutcomeLedger();
    $options = new AgentOptions(new StaticModel('done'));
    $options->cancellation = static fn (): bool => true;
    $options->outcomeLedger = $ledger;
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('p03-cancel'), 'go'),
        'AGENT_CANCELLED',
    );
    check($error->praxoCode === 'AGENT_CANCELLED', 'P0-3 cancellation preserved');
    $records = $ledger->allRecords();
    check(count($records) === 1, 'P0-3 cancellation ledger count');
    check(
        $records[0]->state === 'cancelled' && $records[0]->reason === 'AGENT_CANCELLED',
        'P0-3 cancellation ledger fields',
    );
}

function p03_secondary_retention(): void
{
    $primary = new \RuntimeException('primary model failure');
    $ledgerError = new \RuntimeException('ledger failed');
    $failingLedger = new class($ledgerError) implements OutcomeLedger {
        public function __construct(private \Throwable $error)
        {
        }

        public function recordOutcome(OutcomeRecord $record): void
        {
            throw $this->error;
        }
    };
    $options = new AgentOptions(new Model(static fn (): Response => throw $primary));
    $options->outcomeLedger = $failingLedger;
    $error = failure(
        static fn () => (new Agent($options, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('p03-ledger'), 'go'),
        'AGENT_MODEL_FAILED',
    );
    check($error->getPrevious() === $primary, 'P0-3 primary preserved across ledger failure');
    $secondary = ExecutionFailure::secondaryErrors($error);
    check(count(array_filter($secondary, static fn (\Throwable $item): bool => $item === $ledgerError)) === 1, 'P0-3 ledger failure retained as secondary');
    ExecutionFailure::attachSecondary($error, $ledgerError);
    check(count(ExecutionFailure::secondaryErrors($error)) === 1, 'P0-3 secondary deduplicates same object');

    $cleanup = new \RuntimeException('after-run failed');
    $report = new \RuntimeException('report failed');
    $primary2 = new \RuntimeException('primary failure again');
    $options2 = new AgentOptions(new Model(static fn (): Response => throw $primary2));
    $options2->middleware = [new class($cleanup) extends BaseMiddleware {
        public function __construct(private \Throwable $error)
        {
        }

        public function afterRun(?RunResult $result, ?PraxoException $error): void
        {
            throw $this->error;
        }
    }];
    $options2->events = new Sink(static function (Event $event) use ($report): void {
        if ($event->type === 'run.failed') {
            throw $report;
        }
    });
    $error2 = failure(
        static fn () => (new Agent($options2, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('p03-secondary'), 'go'),
        'AGENT_MODEL_FAILED',
    );
    check($error2->getPrevious() === $primary2, 'P0-3 primary preserved across cleanup and reporting');
    $secondary2 = ExecutionFailure::secondaryErrors($error2);
    check(count(array_filter($secondary2, static fn (\Throwable $item): bool => $item === $cleanup)) === 1, 'P0-3 after-run failure retained as secondary');
    check(count(array_filter($secondary2, static fn (\Throwable $item): bool => $item === $report)) === 1, 'P0-3 reporting failure retained as secondary');

    $successLedgerError = new \RuntimeException('success ledger failed');
    $successOptions = new AgentOptions(new StaticModel('done'));
    $successOptions->outcomeLedger = new class($successLedgerError) implements OutcomeLedger {
        public function __construct(private \Throwable $error)
        {
        }

        public function recordOutcome(OutcomeRecord $record): void
        {
            throw $this->error;
        }
    };
    $result = (new Agent($successOptions, new ExecutionControls([], allowWithoutPolicy: true)))
        ->run(new Session('p03-success-ledger'), 'go');
    check($result->output === 'done', 'P0-3 ledger failure preserves success result');
    $resultSecondary = ExecutionSecondaryErrors::forResult($result);
    check(count(array_filter($resultSecondary, static fn (\Throwable $item): bool => $item === $successLedgerError)) === 1, 'P0-3 success ledger failure retained locally');
}

function p03_outcome_validation(): void
{
    $ledger = new MemoryOutcomeLedger();
    $record = new OutcomeRecord(
        'run-validation',
        's',
        'failed',
        'TOOL_RESULT',
        EffectCertainty::COMMITTED,
        true,
    );
    $ledger->recordOutcome($record);
    $loaded = $ledger->loadOutcome('run-validation');
    check($loaded === $record, 'P0-3 outcome load');
    check($ledger->allRecords() === [$record], 'P0-3 outcome all records');
    $invalid = [
        ['missing run id', new OutcomeRecord('', 's', 'failed', 'X')],
        ['invalid state', new OutcomeRecord('r', 's', 'bogus', 'X')],
        ['missing reason', new OutcomeRecord('r', 's', 'failed', '')],
        ['invalid certainty', new OutcomeRecord('r', 's', 'failed', 'X', 'maybe')],
        ['unknown retry', new OutcomeRecord('r', 's', 'failed', 'X', EffectCertainty::UNKNOWN, true)],
    ];
    foreach ($invalid as [$label, $candidate]) {
        try {
            $ledger->recordOutcome($candidate);
            check(false, "P0-3 outcome validation accepted {$label}");
        } catch (\InvalidArgumentException) {
            check(true, "P0-3 outcome validation rejects {$label}");
        }
    }
}

function runExecutionRequirementTests(): void
{
    exec01_effective_call_history();
    exec02_stream_model_middleware();
    exec03_batch_outcome_observation();
    exec04_cancellation_commit_ordering();
    exec05_primary_error_precedence();
    exec06_completion_delivery_failure();
    err03_effect_certainty();
    obs01_metric_labels();
    p03_deadline_success_ledger();
    p03_deadline_expired_ledger();
    p03_cancellation_ledger();
    p03_secondary_retention();
    p03_outcome_validation();
    echo "PHP execution contract tests passed\n";
}
