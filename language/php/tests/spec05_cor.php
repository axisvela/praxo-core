<?php

declare(strict_types=1);

namespace Praxo\Spec05Tests;

use Praxo\Core\Correlation\Correlation;
use Praxo\Core\Correlation\CorrelationException;
use Praxo\Core\Json;

function corCode(callable $action): string
{
    try {
        $action();
    } catch (CorrelationException $error) {
        return $error->praxoCode;
    }
    return 'ok';
}

function corScenario(string $scenario, array $input): array
{
    switch ($scenario) {
        case 'concurrent_runs':
            $runs = [];
            $actions = [];
            $attempts = [];
            $sessions = [];
            foreach ($input['runs'] as $row) {
                $snap = Correlation::startRun(null, $row['id'], $row['session']);
                $action = Correlation::startAction($snap, $row['action']);
                $attempt = Correlation::startAttempt($action, $row['attempt']);
                $runs[] = $attempt['runId'];
                $actions[] = $attempt['actionId'];
                $attempts[] = $attempt['attemptId'];
                $sessions[] = $attempt['sessionId'];
            }
            return [
                'runIds' => $runs,
                'actionIds' => $actions,
                'attemptIds' => $attempts,
                'sessions' => $sessions,
                'distinct' => count(array_unique($runs)) === count($runs)
                    && count(array_unique($attempts)) === count($attempts),
            ];
        case 'same_action':
            $snap = Correlation::startRun(null, 'run-1');
            $action = Correlation::startAction($snap, 'action-1');
            $first = Correlation::startAttempt($action, 'att-1');
            $first = Correlation::addCausalLink($first, [
                'type' => 'evaluated-by',
                'target' => ['source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-1'],
            ]);
            $second = Correlation::startAttempt($first, 'att-2');
            $second = Correlation::addCausalLink($second, [
                'type' => 'evaluated-by',
                'target' => ['source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-2'],
            ]);
            return [
                'actionId' => $second['actionId'],
                'attemptIds' => [$first['attemptId'], $second['attemptId']],
                'evaluationIds' => array_map(
                    static fn (array $link): string => $link['target']['id'],
                    $second['causalLinks'],
                ),
            ];
        case 'delegation_fan_in':
            $root = Correlation::startRun(null, $input['root']);
            $children = [];
            foreach ($input['children'] as $child) {
                $children[] = Correlation::startRun($root, $child);
            }
            $joined = $root;
            foreach ($children as $child) {
                $joined = Correlation::addCausalLink($joined, [
                    'type' => 'links-run',
                    'target' => ['source' => 'praxo-core', 'type' => 'run', 'id' => $child['runId']],
                ]);
            }
            return [
                'parentRunIds' => array_map(static fn (array $c): string => $c['parentRunId'], $children),
                'rootRunIds' => array_map(static fn (array $c): string => $c['rootRunId'], $children),
                'joinTargets' => array_map(static fn (array $l): string => $l['target']['id'], $joined['causalLinks']),
            ];
        case 'worker_retry_resume':
            $parent = Correlation::validate([
                'runId' => 'run-parent',
                'rootRunId' => 'run-parent',
                'sessionId' => 'sess-1',
                'scopeRef' => ['source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true],
                'attemptId' => 'attempt-old',
            ]);
            $adopted = Correlation::adoptWorkerContext(Correlation::encodeWorker($parent), 'run-worker');
            $attempt = Correlation::startAttempt(
                Correlation::startAction($adopted, 'action-worker'),
                'att-worker',
            );
            $resumed = Correlation::resumeRun(
                $attempt,
                'run-worker-resumed',
                ['source' => 'store', 'type' => 'checkpoint', 'id' => 'ckpt-w'],
            );
            return [
                'localRun' => $adopted['runId'],
                'localRoot' => $adopted['rootRunId'],
                'attemptIdPreserved' => array_key_exists('attemptId', $adopted),
                'linkTypes' => array_map(static fn (array $l): string => $l['type'], $adopted['causalLinks']),
                'resumedRun' => $resumed['runId'],
                'resumedTypes' => array_map(static fn (array $l): string => $l['type'], $resumed['causalLinks']),
                'oldAttemptVisible' => array_key_exists('attemptId', $resumed),
            ];
        case 'human_vs_policy':
            $snap = Correlation::startRun(null, 'run-1');
            foreach ([
                ['type' => 'authorized-by', 'target' => ['source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1']],
                ['type' => 'approved-by', 'target' => ['source' => 'symbivela', 'type' => 'approval', 'id' => 'appr-1']],
                ['type' => 'human-decided-by', 'target' => ['source' => 'symbivela', 'type' => 'humanDecision', 'id' => 'hd-1']],
            ] as $link) {
                $snap = Correlation::addCausalLink($snap, $link);
            }
            return [
                'linkTypes' => array_map(static fn (array $l): string => $l['type'], $snap['causalLinks']),
                'targetTypes' => array_map(static fn (array $l): string => $l['target']['type'], $snap['causalLinks']),
            ];
        case 'effect_unknown':
            return [
                'unknown' => Correlation::authorizeRetry(['effectCertainty' => 'unknown']),
                'reconciled' => Correlation::authorizeRetry([
                    'effectCertainty' => 'unknown',
                    'reconciled' => true,
                    'effectConfirmedAbsent' => true,
                ]),
                'committed' => Correlation::authorizeRetry(['effectCertainty' => 'committed']),
            ];
        case 'otel_off':
            $missing = corCode(static fn () => Correlation::decodeObservation(['baggage' => 'tenant=secret']));
            $snap = Correlation::startRun(null, 'run-1');
            $snap = Correlation::addCausalLink($snap, [
                'type' => 'observes',
                'target' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1'],
            ]);
            return [
                'missingTrace' => $missing,
                'linkCount' => count($snap['causalLinks']),
                'observationRequired' => false,
            ];
        case 'forged_identity':
            $unknown = corCode(static fn () => Correlation::validate(['runId' => 'run-1', 'tenantId' => 'forged']));
            $missing = corCode(static fn () => Correlation::decodeObservation([
                'traceparent' => '00-' . str_repeat('0', 32) . '-' . str_repeat('1', 16) . '-01',
            ]));
            $ref = Correlation::validateRef(
                ['source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true],
                null,
                true,
            );
            $decoded = Correlation::decodeObservation([
                'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
                'baggage' => 'tenant=forged',
            ]);
            return [
                'unknownField' => $unknown,
                'forgedTrace' => $missing,
                'verified' => $ref['verified'],
                'baggageDropped' => !array_key_exists('baggage', $decoded),
            ];
        case 'duplicate_events':
            $snap = Correlation::startRun(null, 'run-1');
            $link = ['type' => 'observes', 'target' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1']];
            $ref = ['source' => 'ontovela', 'type' => 'assertion', 'id' => 'a-1'];
            $snap = Correlation::addCausalLink($snap, $link);
            $snap = Correlation::addCausalLink($snap, $link);
            $snap = Correlation::addDomainRef($snap, $ref);
            $snap = Correlation::addDomainRef($snap, $ref);
            $duplicateLinks = count($snap['causalLinks']);
            $duplicateRefs = count($snap['domainRefs']);
            $snap = Correlation::addCausalLink($snap, [
                'type' => 'observes',
                'target' => ['source' => 'ontovela', 'type' => 'assertion', 'id' => 'a-late'],
            ]);
            return [
                'duplicateLinks' => $duplicateLinks,
                'duplicateRefs' => $duplicateRefs,
                'afterLateLink' => count($snap['causalLinks']),
            ];
        case 'kelivela_cancel':
            $mapped = Correlation::mapOntovelaEffect([
                'effectId' => 'effect-1',
                'stateKind' => 'inferred',
                'effectCertainty' => 'unknown',
                'evidenceRef' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'rcpt-1'],
                'cancelRequested' => true,
                'cleanupConfirmed' => false,
            ]);
            return [
                'stateKind' => $mapped['stateKind'],
                'effectType' => $mapped['effectRef']['type'],
                'reportedStopped' => (bool) ($mapped['cleanupConfirmed'] ?? false),
            ];
        case 'cross_language_model':
            $first = ['runId' => 'run-1', 'rootRunId' => 'run-1', 'sessionId' => 's-1'];
            $second = ['sessionId' => 's-1', 'rootRunId' => 'run-1', 'runId' => 'run-1'];
            return [
                'canonicalStable' => Correlation::encodeWorker(Correlation::validate($first))
                    === Correlation::encodeWorker(Correlation::validate($second)),
                'projectionStable' => Json::equals(
                    Correlation::project($first),
                    Correlation::project($second),
                ),
                'nativeParityClaimed' => false,
            ];
        case 'sampling_unknown':
            $unsampled = Correlation::decodeObservation([
                'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00',
            ]);
            $sampled = Correlation::decodeObservation([
                'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
            ]);
            $retry = Correlation::authorizeRetry(['effectCertainty' => 'unknown']);
            return [
                'unsampledTraceValid' => $unsampled['traceId'] === '0123456789abcdef0123456789abcdef',
                'sampled' => [$unsampled['sampled'], $sampled['sampled']],
                'unknownRetryAllow' => $retry['allowRetry'],
            ];
        case 'otlp_payload':
            return [
                'status' => 'not-run-in-core-model',
                'requires' => 'adapter lifecycle OTLP collector harness',
            ];
        case 'missing_context':
            return [
                'observation' => corCode(static fn () => Correlation::decodeObservation([])),
                'worker' => corCode(static fn () => Correlation::decodeWorker(
                    '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}',
                )),
            ];
        case 'identity_separation':
            $first = Correlation::mapEidovelaContext([
                'issuer' => 'https://idp-a.example',
                'namespace' => 'ns-a',
                'subjectRef' => ['id' => 'agent-1'],
            ], 'v3');
            $second = Correlation::mapEidovelaContext([
                'issuer' => 'https://idp-b.example',
                'namespace' => 'ns-b',
                'subjectRef' => ['id' => 'agent-1'],
            ], 'v3');
            return [
                'distinct' => $first['principalRef']['id'] !== $second['principalRef']['id'],
                'issuers' => [$first['issuer'], $second['issuer']],
            ];
        case 'epoch_change':
            $first = Correlation::mapRef('nomivela', 'registryAgent', ['id' => 'agent-1', 'version' => 'epoch-1']);
            $second = Correlation::mapRef('nomivela', 'registryAgent', ['id' => 'agent-1', 'version' => 'epoch-2']);
            $snap = Correlation::startRun(null, 'run-1');
            $action = Correlation::startAction($snap, 'action-1');
            $firstAttempt = Correlation::startAttempt($action, 'att-1');
            $secondAttempt = Correlation::startAttempt($firstAttempt, 'att-2');
            return [
                'distinctEpochRefs' => ($first['id'] !== $second['id']
                    || ($first['version'] ?? null) !== ($second['version'] ?? null)) ? 1 : 0,
                'attempts' => [$firstAttempt['attemptId'], $secondAttempt['attemptId']],
            ];
        case 'nomivela_evidence':
            $snap = Correlation::startRun(null, 'run-1');
            $one = Correlation::mapNomivelaEvidence(['source' => 'registry-a', 'correlationId' => 'c-1']);
            $two = Correlation::mapNomivelaEvidence(['source' => 'registry-b', 'correlationId' => 'c-1']);
            $snap = Correlation::addDomainRef(Correlation::addDomainRef($snap, $one), $two);
            $distinct = count($snap['domainRefs']);
            $snap = Correlation::addDomainRef($snap, $one);
            return [
                'distinctFacts' => $distinct,
                'redeliveryCount' => count($snap['domainRefs']) - 1,
            ];
        case 'eidovela_profiles':
            $v3 = Correlation::mapEidovelaContext([
                'issuer' => 'idp',
                'namespace' => 'ns-1',
                'subjectRef' => ['id' => 'user-1'],
            ], 'v3');
            $v2 = Correlation::mapEidovelaContext([
                'issuer' => 'idp',
                'subjectRef' => ['id' => 'user-1'],
                'tenant_id' => 'legacy',
            ], 'v2');
            $rejected = corCode(static fn () => Correlation::mapEidovelaContext([
                'issuer' => 'idp',
                'namespace' => 'ns-1',
                'tenant_id' => 'legacy',
                'subjectRef' => ['id' => 'user-1'],
            ], 'v3'));
            return [
                'v3Namespace' => $v3['namespace'],
                'v2Namespace' => $v2['namespace'],
                'v2RawTenant' => $v2['rawTenantClaim'],
                'v3LegacyRejected' => $rejected,
            ];
        case 'ontovela_twin_agent':
            $twin = Correlation::mapRef('ontovela', 'twin', ['id' => 'agent-1']);
            $agent = Correlation::mapRef('nomivela', 'registryAgent', ['id' => 'agent-1']);
            $observed = corCode(static fn () => Correlation::mapOntovelaAssertion([
                'id' => 'assert-1',
                'source' => 'unverified',
                'stateKind' => 'observed',
                'sourceVerified' => false,
                'sourceClass' => 'independent-observer',
                'evidenceRef' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1'],
            ]));
            return [
                'refsDistinct' => $twin['type'] !== $agent['type'] || $twin['source'] !== $agent['source'],
                'unauthorizedObserved' => $observed,
            ];
        case 'bitemporal_versions':
            $snap = Correlation::startRun(null, 'run-1');
            $one = ['source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1', 'version' => '1'];
            $two = ['source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1', 'version' => '2'];
            $snap = Correlation::addDomainRef(Correlation::addDomainRef($snap, $one), $two);
            return [
                'distinctVersions' => count($snap['domainRefs']),
                'versions' => array_map(static fn (array $r): string => $r['version'], $snap['domainRefs']),
            ];
        case 'approval_state_change':
            $snap = Correlation::startRun(null, 'run-1');
            $snap = Correlation::addCausalLink($snap, [
                'type' => 'approved-by',
                'target' => ['source' => 'symbivela', 'type' => 'approval', 'id' => 'appr-1'],
            ]);
            $stale = Correlation::mapOntovelaAssertion([
                'id' => 'assert-1',
                'source' => 'sensor',
                'stateKind' => 'observed',
                'basisStatus' => 'stale',
                'sourceVerified' => true,
                'sourceClass' => 'independent-observer',
                'evidenceRef' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1'],
            ]);
            $snap = Correlation::addCausalLink($snap, [
                'type' => 'evaluated-by',
                'target' => ['source' => 'aegivela', 'type' => 'policyEvaluation', 'id' => 'eval-2'],
            ]);
            return [
                'basisStatus' => $stale['basisStatus'],
                'linkTypes' => array_map(static fn (array $l): string => $l['type'], $snap['causalLinks']),
            ];
        case 'state_kind_effect':
            $mapped = Correlation::mapOntovelaEffect([
                'effectId' => 'effect-1',
                'stateKind' => 'simulated',
                'evidenceRef' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1'],
            ]);
            $retry = Correlation::authorizeRetry(['effectCertainty' => 'unknown']);
            return [
                'stateKind' => $mapped['stateKind'],
                'effectType' => $mapped['effectRef']['type'],
                'unknownRetryAllow' => $retry['allowRetry'],
            ];
        case 'world_ingest':
            $mapped = Correlation::mapOntovelaEffect([
                'effectId' => 'effect-1',
                'stateKind' => 'reported',
                'evidenceRef' => ['source' => 'kelivela', 'type' => 'receipt', 'id' => 'r-1'],
            ]);
            $snap = Correlation::startRun(null, 'run-1');
            $snap = Correlation::addDomainRef($snap, $mapped['effectRef']);
            $snap = Correlation::addDomainRef($snap, $mapped['effectRef']);
            $effects = count($snap['domainRefs']);
            $snap = Correlation::addDomainRef($snap, [
                'source' => 'ontovela', 'type' => 'assertion', 'id' => 'effect:effect-1',
            ]);
            $snap = Correlation::addDomainRef($snap, [
                'source' => 'ontovela', 'type' => 'assertion', 'id' => 'effect:effect-1:alt',
            ]);
            return [
                'sameEffectCount' => $effects,
                'assertionCount' => count($snap['domainRefs']) - $effects,
            ];
        case 'trace_vs_world':
            $decoded = Correlation::decodeObservation([
                'traceparent' => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
            ]);
            $envelope = Correlation::mapHarmovelaEnvelope([
                'id' => 'env-1',
                'source' => 'symbivela',
                'causation_id' => 'env-0',
                'correlation_id' => 'corr-1',
            ]);
            return [
                'traceLinks' => count($decoded['causalLinks'] ?? []),
                'causationLinks' => count($envelope['causalLinks']),
                'causationType' => $envelope['causalLinks'][0]['type'],
            ];
    }
    throw new \RuntimeException('unknown cor scenario: ' . $scenario);
}

function spec05CorRun(): int
{
    $root = null;
foreach ([dirname(__DIR__), dirname(__DIR__, 3)] as $candidate) {
    if (is_file($candidate . '/spec/contract-0.5.0/cor.json')) {
        $root = $candidate;
        break;
    }
}
if ($root === null) {
    throw new \RuntimeException('unable to locate spec/contract-0.5.0');
}
    $fixture = json_decode(
        (string) file_get_contents($root . '/spec/contract-0.5.0/cor.json'),
        true,
        512,
        JSON_THROW_ON_ERROR,
    );
    if (($fixture['specVersion'] ?? null) !== '0.5.0') {
        throw new \RuntimeException('cor specVersion');
    }
    $passed = 0;
    foreach ($fixture['cases'] as $case) {
        $actual = corScenario($case['scenario'], $case['input']);
        if (!Json::equals($actual, $case['expect'])) {
            throw new \RuntimeException(
                'cor/' . $case['id'] . ' mismatch: ' . Json::encode($actual),
            );
        }
        $passed++;
    }
    if ($passed !== 24) {
        throw new \RuntimeException('expected 24 cor scenarios, got ' . $passed);
    }
    echo "php spec05 cor scenarios passed (24)\n";
    return $passed;
}
