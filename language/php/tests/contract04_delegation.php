<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/contract04_support.php';

use Praxo\Core\Contract04\DelegationException;
use Praxo\Core\Contract04\DelegationHandle;
use Praxo\Core\Contract04\DelegationInput;
use Praxo\Core\Contract04\DelegationLimits;
use Praxo\Core\Contract04\DelegationManager;
use Praxo\Core\Contract04\DelegationNode;
use Praxo\Core\Contract04\DelegationReservation;
use Praxo\Core\Action;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionFailure;
use Praxo\Core\Json;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Tool;

final class TraceTool implements Tool
{
    public function __construct(private readonly string $toolName, private readonly object $counter)
    {
    }

    public function name(): string
    {
        return $this->toolName;
    }

    public function description(): string
    {
        return $this->toolName;
    }

    public function invoke(array $arguments): mixed
    {
        $this->counter->effects++;
        return 'done';
    }
}

final class TracePolicy implements PolicyHook
{
    public function __construct(
        private readonly array $denied = [],
        private readonly bool $policyError = false,
    ) {
    }

    public function authorize(Action $action): Decision
    {
        if ($this->policyError) {
            throw new DelegationException('policy-error', 'fixture policy error');
        }
        return new Decision(!in_array($action->toolName, $this->denied, true));
    }
}

final class QuietModel implements Model
{
    public function generate(Request $request): Response
    {
        return new Response(Message::assistant('done'));
    }
}

final class CountingPolicy implements PolicyHook
{
    public function __construct(private readonly \Closure $handler)
    {
    }

    public function authorize(Action $action): Decision
    {
        return ($this->handler)($action);
    }
}

function reasonOf(\Throwable $error): string
{
    if ($error instanceof DelegationException) {
        return $error->reason;
    }
    if ($error instanceof PraxoException && in_array($error->praxoCode, ['POLICY_ERROR', 'AGENT_POLICY_FAILED'], true)) {
        return 'policy-error';
    }
    if ($error instanceof ExecutionFailure && in_array($error->praxoCode, ['POLICY_ERROR', 'AGENT_POLICY_FAILED'], true)) {
        return 'policy-error';
    }
    return $error->getMessage();
}

function replayTrace(array $rootSpec, array $caseSpec): array
{
    $merged = array_replace($rootSpec, $caseSpec['root'] ?? []);
    $limits = DelegationInput::limitsFromRoot($merged);
    $counter = new \stdClass();
    $counter->effects = 0;
    $tools = [];
    foreach (($merged['tools'] ?? []) as $name) {
        $tools[] = new TraceTool($name, $counter);
    }
    $policy = new TracePolicy($merged['deniedTools'] ?? [], (bool) ($merged['policyError'] ?? false));
    $root = DelegationNode::root(
        new QuietModel(), $tools, $merged['delegable'] ?? [], $merged['ceiling'] ?? [], $policy, $limits
    );
    $manager = new DelegationManager($root, workers: 1, capacity: 32);
    $handles = ['root' => $manager->root()];
    $reservations = [];
    $outcomes = [];
    foreach ($caseSpec['steps'] as $step) {
        $op = $step['op'];
        try {
            if ($op === 'launch') {
                $payload = ['prompt' => 'fixture', 'tools' => $step['tools'] ?? []];
                foreach (['depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy', 'registry'] as $field) {
                    if (array_key_exists($field, $step)) {
                        $payload[$field] = $step[$field];
                    }
                }
                $parent = $handles[$step['parent']] ?? null;
                $json = json_encode($payload, JSON_THROW_ON_ERROR);
                if (array_key_exists('deniedTools', $step)) {
                    $parsed = DelegationInput::parseLaunch($json);
                    $handle = $manager->launch(
                        $parent,
                        $parsed['prompt'],
                        $parsed['tools'],
                        new TracePolicy($step['deniedTools']),
                    );
                } else {
                    $handle = $manager->launchJson($parent, $json);
                }
                $handles[$step['id']] = $handle;
                $outcomes[] = 'admitted';
            } elseif ($op === 'cancel') {
                $manager->cancel($handles[$step['id']] ?? null);
                $outcomes[] = 'cancelled';
            } elseif ($op === 'reserve' || $op === 'call') {
                $handle = $handles[$step['id']] ?? null;
                if (!$handle instanceof DelegationHandle) {
                    throw new DelegationException('parent-denied', 'unknown node');
                }
                $node = $handle->node();
                if ($step['unit'] === 'modelCalls') {
                    $call = $node->prepareModel(new Request());
                } elseif ($step['unit'] === 'toolCalls') {
                    $call = $node->prepareTool((string) $step['tool']);
                } else {
                    throw new DelegationException('input-denied', 'unknown unit');
                }
                if ($op === 'reserve') {
                    $reservations[$step['reservation']] = $call;
                    $outcomes[] = 'reserved';
                } else {
                    $call->dispatch();
                    $outcomes[] = 'dispatched';
                }
            } elseif ($op === 'dispatch') {
                $call = $reservations[$step['reservation']] ?? null;
                if ($call === null) {
                    throw new DelegationException('reservation-denied', 'unknown reservation');
                }
                $call->dispatch();
                $outcomes[] = 'dispatched';
            } elseif ($op === 'release') {
                $call = $reservations[$step['reservation']] ?? null;
                if ($call === null) {
                    throw new DelegationException('reservation-denied', 'unknown reservation');
                }
                $call->reservation->release();
                $outcomes[] = 'released';
            } else {
                throw new \RuntimeException('unknown operation ' . $op);
            }
        } catch (\Throwable $error) {
            $outcomes[] = reasonOf($error);
        }
    }
    $consumed = $root->usage();
    $manager->close();
    return [
        'id' => $caseSpec['id'],
        'outcomes' => $outcomes,
        'consumed' => $consumed,
        'effects' => $counter->effects,
    ];
}

$fixture = readJsonFile(fixturePath('spec/proposals/0.4.0/delegation.json'));
check(count($fixture['cases']) === 17, '17 delegation cases expected');
foreach ($fixture['cases'] as $case) {
    $result = replayTrace($fixture['root'], $case);
    $expectedOutcomes = array_map(static fn (array $step): string => $step['expect'], $case['steps']);
    check($result['outcomes'] === $expectedOutcomes, $case['id'] . ' outcomes mismatch: '
        . Json::encode($result['outcomes']));
    check($result['consumed'] === $case['expect']['consumed'], $case['id'] . ' consumed mismatch');
    check($result['effects'] === $case['expect']['effects'], $case['id'] . ' effects mismatch');
}

$valid = ['childRuns' => 0, 'modelCalls' => 1, 'toolCalls' => 2, 'maxDepth' => 3];
check(DelegationInput::parseLimits(json_encode($valid))->maxDepth === 3, 'parseLimits json parity');
check(DelegationInput::parseLimits($valid)->childRuns === 0, 'parseLimits valid');
foreach (['childRuns', 'modelCalls', 'toolCalls', 'maxDepth'] as $key) {
    foreach ([true, false, -1, 1.5, 2.0, 2147483648, '1', [], ['x']] as $bad) {
        $doc = $valid;
        $doc[$key] = $bad;
        expectDelegationReason('input-denied', static fn () => DelegationInput::parseLimits($doc));
    }
    $missing = $valid;
    unset($missing[$key]);
    expectDelegationReason('input-denied', static fn () => DelegationInput::parseLimits($missing));
}
foreach ([
    '{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}',
    '{"childRuns":0,"modelCalls":1e0,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}',
] as $raw) {
    expectDelegationReason('input-denied', static fn () => DelegationInput::parseLimits($raw));
}
$rootOk = ['limits' => ['childRuns' => 2, 'modelCalls' => 3, 'toolCalls' => 4], 'maxDepth' => 1];
check(DelegationInput::limitsFromRoot($rootOk)->maxDepth === 1, 'limitsFromRoot valid');
foreach ([true, 1.0, -1, 2147483648, '2'] as $bad) {
    $rootBad = ['limits' => ['childRuns' => 2, 'modelCalls' => 3, 'toolCalls' => $bad], 'maxDepth' => 1];
    expectDelegationReason('input-denied', static fn () => DelegationInput::limitsFromRoot($rootBad));
}
expectDelegationReason('input-denied', static fn () => DelegationInput::limitsFromRoot([
    'limits' => ['childRuns' => 2, 'modelCalls' => 3], 'maxDepth' => 1,
]));
foreach (['depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'parent', 'policy', 'registry'] as $field) {
    $payload = json_encode(['prompt' => 'x', 'tools' => [], $field => 0], JSON_THROW_ON_ERROR);
    expectDelegationReason('reset-denied', static fn () => DelegationInput::parseLaunch($payload));
}
check(DelegationInput::parseLaunch('{"prompt":"read","tools":[]}') === ['prompt' => 'read', 'tools' => []],
    'parseLaunch valid');
foreach (['{"prompt":"x","tools":null}', '{"prompt":"x","tools":[],"extra":1}', '[1,2]'] as $raw) {
    expectDelegationReason('input-denied', static fn () => DelegationInput::parseLaunch($raw));
}

$effectCounter = new \stdClass();
$effectCounter->effects = 0;
$root = DelegationNode::root(
    new QuietModel(),
    [new TraceTool('read', $effectCounter)],
    ['read'],
    ['read'],
    new TracePolicy(),
    new DelegationLimits(2, 2, 2, 2),
);
$ledger = $root->ledger();
$ledger->reserveNamed($root, 'modelCalls', 'r1');
expectDelegationReason('reservation-denied', static fn () => $ledger->reserveNamed($root, 'modelCalls', 'r1'));
$ledger->releaseNamed('r1');
expectDelegationReason('reservation-denied', static fn () => $ledger->reserveNamed($root, 'modelCalls', 'r1'));
expectDelegationReason('reservation-denied', static fn () => $ledger->releaseNamed('missing'));
expectDelegationReason('reservation-denied', static fn () => $ledger->dispatchNamed('missing'));
$ledger->reserveNamed($root, 'modelCalls', 'r2');
$ledger->dispatchNamed('r2');
expectDelegationReason('reservation-denied', static fn () => $ledger->releaseNamed('r2'));
expectDelegationReason('reservation-denied', static fn () => $ledger->dispatchNamed('r2'));
check($root->usage() === ['childRuns' => 0, 'modelCalls' => 1, 'toolCalls' => 0], 'named reservation usage');

$child = $root->child(['read']);
$prepared = $child->prepareTool('read', []);
$child->cancel();
$error = expectDelegationReason('cancelled', static fn () => $prepared->dispatch());
check($error->reason === 'cancelled' || $error->reason === 'reservation-denied', 'cancelled dispatch');
check($effectCounter->effects === 0 && $root->usage()['toolCalls'] === 0, 'cancelled reservation produced effect');
$toolCall = $root->prepareTool('read', []);
$toolCall->dispatch();
check($effectCounter->effects === 1 && $root->usage()['toolCalls'] === 1, 'native tool dispatch effect');
expectDelegationReason('reservation-denied', static fn () => $toolCall->reservation->release());
$root->cancel();

$admissionRoot = DelegationNode::root(
    new QuietModel(), [], [], [], new TracePolicy(), new DelegationLimits(32, 0, 0, 1)
);
$manager = new DelegationManager($admissionRoot, workers: 8, capacity: 64);
$admitted = [];
$denied = 0;
for ($index = 0; $index < 64; $index++) {
    try {
        $admitted[] = $manager->launch($manager->root(), 'run', []);
    } catch (DelegationException $error) {
        check($error->reason === 'budget-denied', 'unexpected admission error ' . $error->reason);
        $denied++;
    }
}
check(count($admitted) === 32 && $denied === 32, 'concurrent admissions split ' . count($admitted) . '/' . $denied);
foreach ($admitted as $handle) {
    expectDelegationReason('depth-denied', static fn () => $manager->launch($handle, 'nested', []));
}
check($admissionRoot->usage() === ['childRuns' => 32, 'modelCalls' => 0, 'toolCalls' => 0], 'admission usage');
$manager->cancel($admitted[0]);
expectDelegationReason('budget-denied', static fn () => $manager->launch($manager->root(), 'after', []));
check($admissionRoot->usage()['childRuns'] === 32, 'admission not refunded on cancel');
$forged = [null, 'root', new \stdClass(), new DelegationHandle($manager, $admissionRoot, 'root', new \stdClass())];
foreach ($forged as $handle) {
    expectDelegationReason('parent-denied', static fn () => $manager->launch($handle, 'x', []));
    expectDelegationReason('parent-denied', static fn () => $manager->cancel($handle));
}
check($manager->close(3.0), 'manager close after concurrency');
foreach ([
    [0, 1], [1, 0], [-1, 1], [1025, 1], [1, 65537],
] as [$workers, $capacity]) {
    $fresh = DelegationNode::root(
        new QuietModel(), [], [], [], new TracePolicy(), new DelegationLimits(1, 1, 1, 1)
    );
    expectDelegationReason('input-denied', static fn () => new DelegationManager(
        $fresh, workers: (int) $workers, capacity: (int) $capacity
    ));
}
$freshRoot = DelegationNode::root(
    new QuietModel(), [], [], [], new TracePolicy(), new DelegationLimits(2, 2, 2, 1)
);
$nonRoot = $freshRoot->child([]);
expectDelegationReason('input-denied', static fn () => new DelegationManager($nonRoot));
$freshRoot->cancel();

echo "php contract04 delegation tests passed\n";
