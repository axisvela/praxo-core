<?php

declare(strict_types=1);

namespace Praxo\CandidateTests;

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\Decision;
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
