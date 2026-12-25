<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/contract04_support.php';

use Praxo\Core\Contract04\Governance;
use Praxo\Core\Json;

$fixture = readJsonFile(fixturePath('spec/contract-0.4.0/governance.json'));
check($fixture['status'] === 'active' && $fixture['targetSpecVersion'] === '0.4.0',
    'governance proposal metadata');
$common = Governance::commonVectors($fixture);
check(count($common) === 11, 'expected 11 common governance vectors');
foreach ($common as $vector) {
    check(!isset($vector['requiresSeam']), 'common vector must not require seam');
}
$report = Governance::runCommonVectors($fixture);
check(count($report['passed']) === 11 && $report['failures'] === [], 'all 11 common vectors pass');
$evaluated = Governance::evaluateFixture($fixture);
check(count($evaluated['passed']) === 11, 'evaluate fixture passed count');
$expectedSkipped = [];
foreach ($fixture['vectors'] as $vector) {
    if (($vector['scope'] ?? '') !== 'common') {
        $expectedSkipped[] = $vector['id'];
    }
}
sort($expectedSkipped);
sort($evaluated['skipped']);
check($expectedSkipped === $evaluated['skipped'], 'non-common seams skipped explicitly');
check(array_intersect($evaluated['passed'], $evaluated['skipped']) === [], 'skipped counted as pass');
check(Governance::SUPPORTED_SEAMS === [], 'php does not declare Go on-tool-call seam');
check(isset(Governance::SEAM_REASON['on-tool-call']), 'unsupported seam reason documented');

foreach ($common as $vector) {
    $result = Governance::runVectorPublic($vector);
    $problems = Governance::vectorProblems($vector, $result);
    check($problems === [], 'vector ' . $vector['id'] . ' failed: ' . implode('; ', $problems));
    $tampered = $vector;
    $tampered['expect'] = ['error' => false, 'toolInvocations' => 99];
    if ($result->error !== null || count($result->invocations) !== 99) {
        check(Governance::vectorProblems($tampered, $result) !== [],
            'negative control did not detect wrong expectation');
    }
}

$finalDenied = null;
$unmodified = null;
foreach ($common as $vector) {
    if ($vector['id'] === 'governance.final-reauthorization-denied') {
        $finalDenied = $vector;
    }
    if ($vector['id'] === 'governance.unmodified-approval-executes-once') {
        $unmodified = $vector;
    }
}
$deniedResult = Governance::runVectorPublic($finalDenied);
check($deniedResult->invocations === [], 'final argument patch executed tool');
check($deniedResult->error !== null && $deniedResult->error->praxoCode === 'AGENT_POLICY_DENIED',
    'final argument patch missed policy denial');
$approved = Governance::runVectorPublic($unmodified);
check(count($approved->invocations) === 1 && $approved->error === null,
    'unmodified approval did not execute once');
check($approved->events === ['run.started', 'tool.interrupt', 'tool.call', 'run.completed'],
    'approval event sequence');

$mutation = null;
foreach ($common as $vector) {
    if ($vector['id'] === 'governance.approval-callback-mutation-integrity') {
        $mutation = $vector;
    }
}
$mutationResult = Governance::runVectorPublic($mutation);
check($mutationResult->error !== null && $mutationResult->error->praxoCode === 'AGENT_APPROVAL_DENIED',
    'approval callback mutation must fail closed with AGENT_APPROVAL_DENIED');
check(str_contains($mutationResult->error->getMessage(), 'arguments changed after approval')
    && $mutationResult->invocations === [], 'approval mutation message or effects mismatch');

echo "php contract04 governance tests passed\n";
