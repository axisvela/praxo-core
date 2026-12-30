<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/contract04_support.php';

use Praxo\Core\Action;
use Praxo\Core\Contract04\DelegationException;
use Praxo\Core\Contract04\DelegationLimits;
use Praxo\Core\Contract04\DelegationManager;
use Praxo\Core\Contract04\DelegationNode;
use Praxo\Core\Contract04\DelegationStatus;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionFailure;
use Praxo\Core\Message;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Roles;
use Praxo\Core\Session;
use Praxo\Core\SubagentRequest;
use Praxo\Core\SubagentResult;
use Praxo\Core\SubagentRunner;
use Praxo\Core\ToolCall;

function textModel(string $content = 'done'): HostModel
{
    return new HostModel(static fn (): Response => new Response(Message::assistant($content)));
}

function toolModel(): HostModel
{
    return new HostModel(static function (Request $request): Response {
        foreach ($request->messages as $message) {
            if ($message->role === Roles::TOOL) {
                return new Response(Message::assistant('done'));
            }
        }
        return new Response(Message::assistant('', [new ToolCall('c1', 'read', [])]));
    });
}

function countingTool(\stdClass $counter, bool $fail = false): HostTool
{
    return new HostTool('read', static function (array $arguments) use ($counter, $fail): array {
        $counter->calls++;
        if ($fail) {
            throw new \RuntimeException('effect unknown');
        }
        return $arguments;
    });
}

function nodeRoot(
    \Praxo\Core\Model $model,
    array $tools,
    int $childRuns,
    int $modelCalls,
    int $toolCalls,
    int $depth,
): DelegationNode {
    $names = $tools === [] ? [] : ['read'];
    return DelegationNode::root(
        $model, $tools, $names, $names, new AllowPolicy(),
        new DelegationLimits($childRuns, $modelCalls, $toolCalls, $depth),
    );
}

$source = textModel();
$toolCounter = new \stdClass();
$toolCounter->calls = 0;
$root = nodeRoot($source, [countingTool($toolCounter)], 32, 1, 1, 2);
$manager = new DelegationManager($root, workers: 8, capacity: 32);
$handles = [];
for ($index = 0; $index < 32; $index++) {
    $handles[] = $manager->launch($manager->root(), 'read', ['read']);
}
$completed = 0;
$failed = 0;
foreach ($handles as $handle) {
    $task = $manager->wait($handle, 10.0);
    if ($task->status === DelegationStatus::COMPLETED) {
        $completed++;
    } elseif ($task->status === DelegationStatus::FAILED) {
        $failed++;
    }
}
check($completed === 1 && $failed === 31, "shared model budget {$completed}/{$failed}");
check($source->calls === 1 && $toolCounter->calls === 0, 'shared model effects');
check($root->usage() === ['childRuns' => 32, 'modelCalls' => 1, 'toolCalls' => 0], 'shared model usage');
check($manager->close(3.0), 'model budget close');

$source2 = toolModel();
$toolCounter2 = new \stdClass();
$toolCounter2->calls = 0;
$root2 = nodeRoot($source2, [countingTool($toolCounter2)], 64, 128, 1, 1);
$manager2 = new DelegationManager($root2, workers: 16, capacity: 64);
$handles2 = [];
for ($index = 0; $index < 16; $index++) {
    $handles2[] = $manager2->launch($manager2->root(), 'read', ['read']);
}
$completed2 = 0;
foreach ($handles2 as $handle) {
    if ($manager2->wait($handle, 15.0)->status === DelegationStatus::COMPLETED) {
        $completed2++;
    }
}
check($completed2 === 1 && $toolCounter2->calls === 1, 'concurrent tool budget effects');
check($root2->usage() === ['childRuns' => 16, 'modelCalls' => 17, 'toolCalls' => 1], 'concurrent tool usage');
check($manager2->close(3.0), 'tool budget close');

foreach (['none', 'root', 'child', 'grandchild'] as $deniedAt) {
    $model = toolModel();
    $counter = new \stdClass();
    $counter->calls = 0;
    $denyHook = new class implements PolicyHook {
        public function authorize(Action $action): Decision
        {
            return Decision::deny('fixture deny');
        }
    };
    $allowHook = new AllowPolicy();
    $root = DelegationNode::root(
        $model, [countingTool($counter)], ['read'], ['read'],
        in_array($deniedAt, ['root'], true) ? $denyHook : $allowHook,
        new DelegationLimits(2, 8, 1, 2),
    );
    $child = $root->child(['read'], $deniedAt === 'child' ? $denyHook : null);
    $grandchild = $child->child(['read'], $deniedAt === 'grandchild' ? $denyHook : null);
    $succeeded = true;
    try {
        $grandchild->run(new Session('gc'), 'read');
    } catch (\Throwable) {
        $succeeded = false;
    }
    $expected = $deniedAt === 'none' ? 1 : 0;
    check($counter->calls === $expected && $root->usage()['toolCalls'] === $expected
        && $succeeded === ($deniedAt === 'none'), 'policy inheritance ' . $deniedAt);
    $root->cancel();
}

$exact = 9007199254740993;
$parentHook = new class implements PolicyHook {
    public function authorize(Action $action): Decision
    {
        $action->arguments['nested']['value'] = 'mutated';
        $action->arguments['number'] = 0;
        return Decision::allow('mutated');
    }
};
$inspecting = new class ($exact) implements PolicyHook {
    public function __construct(private readonly int $exact)
    {
    }

    public function authorize(Action $action): Decision
    {
        return new Decision(
            ($action->arguments['nested']['value'] ?? null) === 'original'
            && ($action->arguments['number'] ?? null) === $this->exact,
        );
    }
};
$scopeRoot = DelegationNode::root(
    textModel(), [countingTool(new \stdClass())], ['read'], ['read'], $parentHook,
    new DelegationLimits(64, 128, 64, 2),
);
$scopedChild = $scopeRoot->child(['read'], $inspecting);
$custom = new Action('tool.invoke', 's', 'read', [
    'nested' => ['value' => 'original'], 'number' => $exact,
]);
$scopedChild->authorize($custom);
check($custom->arguments['nested']['value'] === 'original', 'caller action arguments mutated');

$counter = new \stdClass();
$counter->calls = 0;
$frozenRoot = nodeRoot(toolModel(), [countingTool($counter)], 4, 8, 4, 2);
$frozenManager = new DelegationManager($frozenRoot, workers: 2, capacity: 8);
expectDelegationReason('scope-denied', static fn () => $frozenManager->launch(
    $frozenManager->root(), 'write', ['write']
));
$names = ['read'];
$handle = $frozenManager->launch($frozenManager->root(), 'read', $names);
$names[0] = 'write';
check($handle->scopeNames() === ['read'], 'scope names not frozen');
$task = $frozenManager->wait($handle, 5.0);
check($task->status === DelegationStatus::COMPLETED && $counter->calls === 1, 'frozen scope run failed');
check($frozenManager->close(2.0), 'frozen scope close');

$emptyRoot = nodeRoot(textModel(), [countingTool($counter)], 2, 2, 2, 2);
$emptyChild = $emptyRoot->child([]);
check($emptyChild->run(new Session('empty'), 'read')->output === 'done', 'empty scope model run');
check($emptyRoot->usage()['toolCalls'] === 0, 'empty scope tool budget used');
$beforeCalls = $counter->calls;
$lockedRoot = nodeRoot(toolModel(), [countingTool($counter)], 2, 2, 2, 2);
$emptyLocked = $lockedRoot->child([]);
$emptyFailed = false;
try {
    $emptyLocked->run(new Session('empty2'), 'read');
} catch (PraxoException|ExecutionFailure) {
    $emptyFailed = true;
}
check($emptyFailed && $counter->calls === $beforeCalls, 'empty scope executed tool call');

$entered = [];
$customRunner = new class ($entered) implements SubagentRunner {
    /** @var array<int, string> */
    public array $entered;

    public function __construct(array &$entered)
    {
        $this->entered = &$entered;
    }

    public function run(SubagentRequest $request): SubagentResult
    {
        $this->entered[] = $request->parentSessionId;
        return new SubagentResult('ok', 't', 'a');
    }
};
$queuedRoot = nodeRoot(textModel(), [countingTool(new \stdClass())], 1, 1, 1, 1);
$queuedManager = new DelegationManager(
    $queuedRoot, workers: 1, capacity: 4, runner: $customRunner
);
$queuedHandle = $queuedManager->launch($queuedManager->root(), 'run', []);
$queuedManager->cancel($queuedHandle);
check($queuedManager->wait($queuedHandle, 2.0)->status === DelegationStatus::CANCELLED,
    'queued task status not canceled');
expectDelegationReason('budget-denied', static fn () => $queuedManager->launch(
    $queuedManager->root(), 'again', []
));
check($queuedManager->close(2.0), 'queued cancel close');
check($entered === [], 'queued cancel entered runner');
check($queuedRoot->usage() === ['childRuns' => 1, 'modelCalls' => 0, 'toolCalls' => 0],
    'queued cancel usage changed');

$inflight = null;
$inflightManager = null;
$inflightSource = new HostModel(static function () use (&$inflight, &$inflightManager): Response {
    $inflightManager?->cancel($inflight);
    return new Response(Message::assistant('done'));
});
$inflightRoot = nodeRoot($inflightSource, [], 3, 3, 1, 2);
$inflightManager = new DelegationManager($inflightRoot, workers: 2, capacity: 8);
$inflight = $inflightManager->launch($inflightManager->root(), 'hold', []);
$inflightTask = $inflightManager->wait($inflight, 5.0);
check($inflightTask->status === DelegationStatus::CANCELLED, 'inflight cancellation not observed');
check($inflightRoot->usage() === ['childRuns' => 1, 'modelCalls' => 1, 'toolCalls' => 0], 'inflight usage');
check($inflightManager->close(3.0), 'inflight close');

$parentHandle = null;
$descendantManager = null;
$descendantCalls = 0;
$descendantSource = new HostModel(static function () use (&$descendantCalls, &$parentHandle, &$descendantManager): Response {
    $descendantCalls++;
    if ($descendantCalls === 2) {
        $descendantManager?->cancel($parentHandle);
    }
    return new Response(Message::assistant('done'));
});
$descendantRoot = nodeRoot($descendantSource, [], 3, 3, 1, 2);
$descendantManager = new DelegationManager($descendantRoot, workers: 2, capacity: 8);
$parentHandle = $descendantManager->launch($descendantManager->root(), 'parent', []);
check($descendantManager->wait($parentHandle, 5.0)->status === DelegationStatus::COMPLETED,
    'parent task completed');
$childHandle = $descendantManager->launch($parentHandle, 'child', []);
check($descendantManager->wait($childHandle, 5.0)->status === DelegationStatus::CANCELLED,
    'descendant cancellation did not propagate');
check($descendantRoot->usage() === ['childRuns' => 2, 'modelCalls' => 2, 'toolCalls' => 0],
    'descendant cancel usage');
check($descendantManager->close(3.0), 'descendant close');

$badModel = new HostModel(static fn (): Response => throw new \RuntimeException('model unavailable'));
$badRoot = nodeRoot($badModel, [], 4, 1, 1, 1);
$badManager = new DelegationManager($badRoot, workers: 1, capacity: 4);
$badTask = $badManager->wait($badManager->launch($badManager->root(), 'fail', []), 5.0);
check($badTask->status === DelegationStatus::FAILED, 'bad model task not failed');
check($badRoot->usage() === ['childRuns' => 1, 'modelCalls' => 1, 'toolCalls' => 0],
    'failed model refunded');
check($badManager->close(2.0), 'bad model close');

$badToolCounter = new \stdClass();
$badToolCounter->calls = 0;
$badToolRoot = nodeRoot(toolModel(), [countingTool($badToolCounter, true)], 4, 4, 1, 1);
$badToolManager = new DelegationManager($badToolRoot, workers: 1, capacity: 4);
$badToolTask = $badToolManager->wait(
    $badToolManager->launch($badToolManager->root(), 'fail', ['read']), 5.0
);
check($badToolTask->status === DelegationStatus::FAILED, 'bad tool task not failed');
check($badToolCounter->calls === 1 && $badToolRoot->usage()['toolCalls'] === 1,
    'failed tool refunded or missing effect');
check($badToolManager->close(2.0), 'bad tool close');

$capacityRoot = nodeRoot(textModel(), [], 3, 3, 3, 1);
$capacityManager = new DelegationManager($capacityRoot, workers: 1, capacity: 1);
$capacityManager->launch($capacityManager->root(), 'first', []);
expectDelegationReason('queue-full', static fn () => $capacityManager->launch(
    $capacityManager->root(), 'second', []
));
check($capacityRoot->usage() === ['childRuns' => 1, 'modelCalls' => 0, 'toolCalls' => 0],
    'queue rejection charged admission');
check($capacityManager->close(3.0), 'queue capacity close');

$cancelStarted = false;
$cancelRelease = false;
$cancelCalls = 0;
$cancelCapacityModel = new HostModel(static function () use (
    &$cancelStarted, &$cancelRelease, &$cancelCalls
): Response {
    $cancelCalls++;
    if ($cancelCalls === 1) {
        $cancelStarted = true;
        \Praxo\Core\Contract04\FiberRuntime::await(
            static function () use (&$cancelRelease): bool {
                return $cancelRelease;
            }
        );
    }
    return new Response(Message::assistant('done'));
});
$cancelCapacityRoot = nodeRoot($cancelCapacityModel, [], 4, 4, 0, 1);
$cancelCapacityManager = new DelegationManager(
    $cancelCapacityRoot, workers: 1, capacity: 1
);
$cancelFirst = $cancelCapacityManager->launch(
    $cancelCapacityManager->root(), 'first', []
);
check(
    \Praxo\Core\Contract04\FiberRuntime::waitFor(
        static function () use (&$cancelStarted): bool {
            return $cancelStarted;
        },
        2.0
    ),
    'cancel capacity first task did not start'
);
$cancelSecond = $cancelCapacityManager->launch(
    $cancelCapacityManager->root(), 'second', []
);
$cancelCapacityManager->cancel($cancelSecond);
check(
    $cancelCapacityManager->wait($cancelSecond, 2.0)->status
        === DelegationStatus::CANCELLED,
    'cancel capacity queued status'
);
$cancelThird = $cancelCapacityManager->launch(
    $cancelCapacityManager->root(), 'third', []
);
$cancelRelease = true;
check(
    $cancelCapacityManager->wait($cancelFirst, 3.0)->status
        === DelegationStatus::COMPLETED,
    'cancel capacity first completion'
);
check(
    $cancelCapacityManager->wait($cancelThird, 3.0)->status
        === DelegationStatus::COMPLETED,
    'cancel capacity third completion'
);
check(
    $cancelCapacityRoot->usage()
        === ['childRuns' => 3, 'modelCalls' => 2, 'toolCalls' => 0],
    'cancel capacity usage changed'
);
check($cancelCapacityManager->close(3.0), 'cancel capacity close');

echo "php contract04 delegation agent tests passed\n";
