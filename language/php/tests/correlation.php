<?php

declare(strict_types=1);

namespace Praxo\CandidateTests;

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionControls;
use Praxo\Core\ExecutionCorrelation;
use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\RunState;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;

final class CorrelationModel implements Model
{
    private \Closure $generate;

    public function __construct(callable $generate)
    {
        $this->generate = \Closure::fromCallable($generate);
    }

    public function generate(Request $request): Response
    {
        return ($this->generate)($request);
    }
}

final class CorrelationPolicy implements PolicyHook
{
    /** @var list<?ExecutionCorrelation> */
    public array $seen = [];

    public function authorize(Action $action): Decision
    {
        $this->seen[] = ExecutionCorrelation::current();
        return Decision::allow('ok');
    }
}

final class CorrelationMiddleware extends BaseMiddleware
{
    /** @var list<?ExecutionCorrelation> */
    public array $seen = [];

    public function beforeRun(RunState $state): void
    {
        $this->seen[] = ExecutionCorrelation::current();
    }
}

function runCorrelationTests(): void
{
    check(ExecutionCorrelation::current() === null, 'PHP correlation starts null');

    $modelSeen = [];
    $toolSeen = [];
    $step = 0;
    $model = new CorrelationModel(static function (Request $request) use (&$modelSeen, &$step): Response {
        $modelSeen[] = ExecutionCorrelation::current();
        $step++;
        if ($step === 1) {
            return new Response(Message::assistant('', [
                new ToolCall('c1', 'echo', ['text' => 'hi']),
            ]));
        }
        return new Response(Message::assistant('done'));
    });
    $registry = new ToolRegistry();
    $registry->register(new FuncTool('echo', 'Echo', static function (array $arguments) use (&$toolSeen): array {
        $toolSeen[] = ExecutionCorrelation::current();
        return $arguments;
    }));
    $policy = new CorrelationPolicy();
    $middleware = new CorrelationMiddleware();
    $options = new AgentOptions($model);
    $options->tools = $registry;
    $options->allowedTools = ['echo'];
    $options->policy = $policy;
    $options->middleware = [$middleware];
    $result = (new Agent($options))->run(new Session('parent-session'), 'go');
    check(ExecutionCorrelation::current() === null, 'PHP correlation cleared after run');
    $parent = $modelSeen[0];
    check($parent !== null && $parent->runId === $result->runId, 'PHP correlation run id');
    check($parent->rootRunId === $result->runId, 'PHP correlation root run id');
    check($parent->parentRunId === '', 'PHP correlation root parent');
    check($parent->sessionId === 'parent-session', 'PHP correlation session id');
    check(count($modelSeen) === 2 && $modelSeen[0] === $parent && $modelSeen[1] === $parent, 'PHP model correlation');
    check(count($policy->seen) > 0 && array_reduce(
        $policy->seen,
        static fn (bool $same, ?ExecutionCorrelation $item): bool => $same && $item === $parent,
        true,
    ), 'PHP policy correlation');
    check($middleware->seen === [$parent], 'PHP middleware correlation');
    check($toolSeen === [$parent], 'PHP tool correlation');

    $childSeen = [];
    $childModel = new CorrelationModel(static function (Request $request) use (&$childSeen): Response {
        $childSeen[] = ExecutionCorrelation::current();
        return new Response(Message::assistant('child-done'));
    });
    $childOptions = new AgentOptions($childModel);
    $childOptions->policy = new CorrelationPolicy();
    $beforeChild = null;
    $afterChild = null;
    $childResult = null;
    $nestedModel = new CorrelationModel(static function (Request $request) use (
        &$beforeChild,
        &$afterChild,
        &$childResult,
        $childOptions,
    ): Response {
        $beforeChild = ExecutionCorrelation::current();
        $childResult = (new Agent($childOptions))->run(new Session('child-session'), 'child');
        $afterChild = ExecutionCorrelation::current();
        return new Response(Message::assistant('nested-done'));
    });
    $nestedOptions = new AgentOptions($nestedModel);
    $nestedOptions->policy = new CorrelationPolicy();
    $nestedResult = (new Agent($nestedOptions))->run(new Session('outer-session'), 'go');
    check(ExecutionCorrelation::current() === null, 'PHP correlation cleared after nested run');
    check($beforeChild !== null && $beforeChild->runId === $nestedResult->runId, 'PHP nested parent run id');
    check($afterChild === $beforeChild, 'PHP nested restores parent correlation');
    $child = $childSeen[0];
    check($child !== null && $child->runId === $childResult->runId, 'PHP child run id');
    check($child->runId !== $beforeChild->runId, 'PHP child distinct run id');
    check($child->rootRunId === $beforeChild->runId, 'PHP child root run id');
    check($child->parentRunId === $beforeChild->runId, 'PHP child parent run id');
    check($child->sessionId === 'child-session', 'PHP child session id');

    $failing = new CorrelationModel(static function (Request $request): Response {
        throw new \RuntimeException('boom');
    });
    $failingOptions = new AgentOptions($failing);
    try {
        (new Agent($failingOptions))->run(new Session('error-session'), 'go');
        check(false, 'PHP failing model must throw');
    } catch (\Throwable $error) {
        check($error->getMessage() !== '', 'PHP failing model error');
    }
    check(ExecutionCorrelation::current() === null, 'PHP correlation cleared after error');

    $candidateModelSeen = [];
    $candidateToolSeen = [];
    $candidateStep = 0;
    $candidateModel = new CorrelationModel(static function (Request $request) use (&$candidateModelSeen, &$candidateStep): Response {
        $candidateModelSeen[] = ExecutionCorrelation::current();
        $candidateStep++;
        if ($candidateStep === 1) {
            return new Response(Message::assistant('', [
                new ToolCall('candidate-c1', 'echo', ['text' => 'candidate']),
            ]));
        }
        return new Response(Message::assistant('candidate-done'));
    });
    $candidateRegistry = new ToolRegistry();
    $candidateRegistry->register(new FuncTool('echo', 'Echo', static function (array $arguments) use (&$candidateToolSeen): array {
        $candidateToolSeen[] = ExecutionCorrelation::current();
        return $arguments;
    }));
    $candidatePolicy = new CorrelationPolicy();
    $candidateMiddleware = new CorrelationMiddleware();
    $candidateOptions = new AgentOptions($candidateModel);
    $candidateOptions->tools = $candidateRegistry;
    $candidateOptions->allowedTools = ['echo'];
    $candidateOptions->policy = $candidatePolicy;
    $candidateOptions->middleware = [$candidateMiddleware];
    $candidateResult = (new Agent($candidateOptions, new ExecutionControls(['echo'])))
        ->run(new Session('candidate-session'), 'go');
    check(ExecutionCorrelation::current() === null, 'PHP candidate correlation restored');
    $candidateParent = $candidateModelSeen[0] ?? null;
    check($candidateParent !== null && $candidateParent->runId === $candidateResult->runId, 'PHP candidate model run id');
    check($candidateParent->rootRunId === $candidateResult->runId, 'PHP candidate root run id');
    check($candidateParent->parentRunId === '', 'PHP candidate root parent');
    check($candidateParent->sessionId === 'candidate-session', 'PHP candidate session id');
    check(count($candidateModelSeen) === 2 && $candidateModelSeen[0] === $candidateParent
        && $candidateModelSeen[1] === $candidateParent, 'PHP candidate model correlation');
    check(count($candidatePolicy->seen) > 0 && array_reduce(
        $candidatePolicy->seen,
        static fn (bool $same, ?ExecutionCorrelation $item): bool => $same && $item === $candidateParent,
        true,
    ), 'PHP candidate policy correlation');
    check($candidateMiddleware->seen === [$candidateParent], 'PHP candidate middleware correlation');
    check($candidateToolSeen === [$candidateParent], 'PHP candidate tool correlation');

    $candidateChildSeen = [];
    $candidateChildModel = new CorrelationModel(static function (Request $request) use (&$candidateChildSeen): Response {
        $candidateChildSeen[] = ExecutionCorrelation::current();
        return new Response(Message::assistant('candidate-child'));
    });
    $candidateChildOptions = new AgentOptions($candidateChildModel);
    $candidateChildOptions->policy = new CorrelationPolicy();
    $candidateChildOptions->allowedTools = [];
    $candidateBeforeChild = null;
    $candidateAfterChild = null;
    $candidateChildResult = null;
    $candidateNestedModel = new CorrelationModel(static function (Request $request) use (
        &$candidateBeforeChild,
        &$candidateAfterChild,
        &$candidateChildResult,
        $candidateChildOptions,
    ): Response {
        $candidateBeforeChild = ExecutionCorrelation::current();
        $candidateChildResult = (new Agent($candidateChildOptions, new ExecutionControls([])))
            ->run(new Session('candidate-child-session'), 'child');
        $candidateAfterChild = ExecutionCorrelation::current();
        return new Response(Message::assistant('candidate-parent'));
    });
    $candidateNestedOptions = new AgentOptions($candidateNestedModel);
    $candidateNestedOptions->policy = new CorrelationPolicy();
    $candidateNestedOptions->allowedTools = [];
    $candidateNestedResult = (new Agent($candidateNestedOptions, new ExecutionControls([])))
        ->run(new Session('candidate-parent-session'), 'go');
    check(ExecutionCorrelation::current() === null, 'PHP candidate nested correlation cleared');
    check($candidateBeforeChild !== null && $candidateBeforeChild->runId === $candidateNestedResult->runId,
        'PHP candidate nested parent run id');
    check($candidateAfterChild === $candidateBeforeChild, 'PHP candidate nested restores parent correlation');
    $candidateChild = $candidateChildSeen[0] ?? null;
    check($candidateChild !== null && $candidateChild->runId === $candidateChildResult->runId,
        'PHP candidate child run id');
    check($candidateChild->runId !== $candidateBeforeChild->runId, 'PHP candidate child distinct run id');
    check($candidateChild->rootRunId === $candidateBeforeChild->runId, 'PHP candidate child root run id');
    check($candidateChild->parentRunId === $candidateBeforeChild->runId, 'PHP candidate child parent run id');
    check($candidateChild->sessionId === 'candidate-child-session', 'PHP candidate child session id');

    $candidateErrorSeen = null;
    $candidateFailing = new CorrelationModel(static function (Request $request) use (&$candidateErrorSeen): Response {
        $candidateErrorSeen = ExecutionCorrelation::current();
        throw new \RuntimeException('candidate boom');
    });
    $candidateFailingOptions = new AgentOptions($candidateFailing);
    $candidateFailingOptions->allowedTools = [];
    $candidateFailed = false;
    try {
        (new Agent($candidateFailingOptions, new ExecutionControls([], allowWithoutPolicy: true)))
            ->run(new Session('candidate-error-session'), 'go');
    } catch (\Throwable $error) {
        $candidateFailed = true;
        check(isset($error->praxoCode) && $error->praxoCode === 'AGENT_MODEL_FAILED',
            'PHP candidate error classification');
    }
    check($candidateFailed && $candidateErrorSeen !== null, 'PHP candidate error callback saw correlation');
    check(ExecutionCorrelation::current() === null, 'PHP candidate correlation cleared after error');

    $fiberASeen = null;
    $fiberAAfter = null;
    $fiberBSeen = null;
    $fiberAResult = null;
    $fiberBResult = null;
    $fiberAModel = new CorrelationModel(static function (Request $request) use (
        &$fiberASeen,
        &$fiberAAfter,
    ): Response {
        $fiberASeen = ExecutionCorrelation::current();
        \Fiber::suspend();
        $fiberAAfter = ExecutionCorrelation::current();
        return new Response(Message::assistant('a'));
    });
    $fiberBModel = new CorrelationModel(static function (Request $request) use (&$fiberBSeen): Response {
        $fiberBSeen = ExecutionCorrelation::current();
        return new Response(Message::assistant('b'));
    });
    $fiberA = new \Fiber(static function () use ($fiberAModel, &$fiberAResult): void {
        $options = new AgentOptions($fiberAModel);
        $options->policy = new CorrelationPolicy();
        $fiberAResult = (new Agent($options))->run(new Session('fiber-a'), 'go');
    });
    $fiberB = new \Fiber(static function () use ($fiberBModel, &$fiberBResult): void {
        $options = new AgentOptions($fiberBModel);
        $options->policy = new CorrelationPolicy();
        $fiberBResult = (new Agent($options))->run(new Session('fiber-b'), 'go');
    });
    $fiberA->start();
    $fiberB->start();
    check($fiberB->isTerminated(), 'PHP fiber B completed');
    check(ExecutionCorrelation::current() === null, 'PHP main correlation unchanged during fibers');
    $fiberA->resume();
    check($fiberA->isTerminated(), 'PHP fiber A completed');
    check($fiberASeen !== null && $fiberASeen->sessionId === 'fiber-a', 'PHP fiber A correlation');
    check($fiberAAfter === $fiberASeen, 'PHP fiber A correlation restored after suspend');
    check($fiberBSeen !== null && $fiberBSeen->sessionId === 'fiber-b', 'PHP fiber B correlation');
    check($fiberASeen->runId === $fiberAResult->runId, 'PHP fiber A run id');
    check($fiberBSeen->runId === $fiberBResult->runId, 'PHP fiber B run id');
    check($fiberASeen->runId !== $fiberBSeen->runId, 'PHP fiber run ids distinct');
    check(ExecutionCorrelation::current() === null, 'PHP correlation cleared after fibers');
}
