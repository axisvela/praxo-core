<?php

declare(strict_types=1);

namespace Praxo\Spec05Tests;

require_once __DIR__ . '/../src/autoload.php';
require_once __DIR__ . '/spec05_cor.php';

use Praxo\Core\Correlation\Correlation;
use Praxo\Core\Correlation\CorrelationException;
use Praxo\Core\Json;

function spec05Check(bool $condition, string $message): void
{
    if (!$condition) {
        throw new \RuntimeException($message);
    }
}

function spec05Root(): string
{
    foreach ([dirname(__DIR__), dirname(__DIR__, 3)] as $root) {
        if (is_file($root . '/spec/contract-0.5.0/profile.json')) {
            return $root;
        }
    }
    throw new \RuntimeException('unable to locate spec/contract-0.5.0');
}

function spec05Execute(string $op, mixed $input): mixed
{
    $object = static function (mixed $data) use (&$object): mixed {
        if (!is_array($data)) {
            throw CorrelationException::invalid('vector input must be an object');
        }
        return $data;
    };
    switch ($op) {
        case 'validate':
            $data = $object($input);
            return Correlation::validate(
                array_key_exists('snapshot', $data) ? $data['snapshot'] : null,
                (bool) ($data['untrusted'] ?? false),
            );
        case 'start_run':
            $data = $object($input);
            return Correlation::startRun(
                array_key_exists('parent', $data) ? $data['parent'] : null,
                $data['run_id'] ?? null,
                array_key_exists('session_id', $data) ? $data['session_id'] : null,
                array_key_exists('host', $data) ? $data['host'] : null,
            );
        case 'start_action':
            $data = $object($input);
            return Correlation::startAction($data['snapshot'] ?? null, $data['action_id'] ?? null);
        case 'start_attempt':
            $data = $object($input);
            return Correlation::startAttempt($data['snapshot'] ?? null, $data['attempt_id'] ?? null);
        case 'authorize_retry':
            $data = $object($input);
            return Correlation::authorizeRetry($data);
        case 'resume_run':
            $data = $object($input);
            return Correlation::resumeRun(
                $data['previous'] ?? null,
                $data['new_run_id'] ?? null,
                array_key_exists('checkpoint_ref', $data) ? $data['checkpoint_ref'] : null,
                array_key_exists('relation', $data) ? $data['relation'] : 'resume-of',
                array_key_exists('host_scope_ref', $data) ? $data['host_scope_ref'] : null,
            );
        case 'add_causal_link':
            $data = $object($input);
            return Correlation::addCausalLink(
                $data['snapshot'] ?? null,
                $data['link'] ?? null,
                (bool) ($data['untrusted'] ?? false),
            );
        case 'add_domain_ref':
            $data = $object($input);
            return Correlation::addDomainRef(
                $data['snapshot'] ?? null,
                $data['ref'] ?? null,
                (bool) ($data['untrusted'] ?? false),
            );
        case 'resolve_context':
            $data = $object($input);
            return Correlation::resolveContext(
                array_key_exists('explicit', $data) ? $data['explicit'] : null,
                array_key_exists('ambient', $data) ? $data['ambient'] : null,
                (bool) ($data['untrusted_explicit'] ?? false),
            );
        case 'project':
            $data = $object($input);
            return Correlation::project(
                $data['snapshot'] ?? null,
                (bool) ($data['include_scope_ref'] ?? false),
                (bool) ($data['include_domain_refs'] ?? false),
            );
        case 'validate_traceparent':
            return Correlation::validateTraceparent($input);
        case 'format_traceparent':
            $data = $object($input);
            return Correlation::formatTraceparent(
                $data['trace_id'] ?? null,
                $data['span_id'] ?? null,
                array_key_exists('flags', $data) ? $data['flags'] : '01',
            );
        case 'validate_tracestate':
            return Correlation::validateTracestate($input);
        case 'encode_observation':
            $data = $object($input);
            return Correlation::encodeObservation(
                $data['trace_id'] ?? null,
                $data['span_id'] ?? null,
                array_key_exists('flags', $data) ? $data['flags'] : '01',
                array_key_exists('tracestate', $data) ? $data['tracestate'] : null,
                array_key_exists('traceparent', $data) ? $data['traceparent'] : null,
            );
        case 'decode_observation':
            return Correlation::decodeObservation($input);
        case 'encode_envelope':
            $data = $object($input);
            return Correlation::encodeEnvelope($data['snapshot'] ?? null);
        case 'decode_envelope':
            return Correlation::decodeEnvelope($input);
        case 'encode_worker':
            $data = $object($input);
            return Correlation::encodeWorker($data['snapshot'] ?? null);
        case 'decode_worker':
            $data = $object($input);
            return Correlation::decodeWorker($data['payload'] ?? null);
        case 'encode_mcp_meta':
            $data = $object($input);
            return Correlation::encodeMcpMeta($data['snapshot'] ?? null);
        case 'decode_mcp_meta':
            return Correlation::decodeMcpMeta($input);
        case 'adopt_worker_context':
            $data = $object($input);
            return Correlation::adoptWorkerContext(
                $data['payload'] ?? null,
                $data['local_run_id'] ?? null,
                array_key_exists('session_id', $data) ? $data['session_id'] : null,
                array_key_exists('host_scope_ref', $data) ? $data['host_scope_ref'] : null,
            );
        case 'adopt_mcp_context':
            $data = $object($input);
            return Correlation::adoptMcpContext(
                array_key_exists('meta', $data) ? $data['meta'] : null,
                $data['local_run_id'] ?? null,
                array_key_exists('session_id', $data) ? $data['session_id'] : null,
                array_key_exists('host_scope_ref', $data) ? $data['host_scope_ref'] : null,
            );
        case 'map_ref':
            $data = $object($input);
            return Correlation::mapRef(
                $data['product'] ?? null,
                $data['kind'] ?? null,
                array_key_exists('record', $data) ? $data['record'] : null,
                (bool) ($data['trusted'] ?? false),
            );
        case 'map_nomivela_evidence':
            $data = $object($input);
            return Correlation::mapNomivelaEvidence(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_eidovela_context':
            $data = $object($input);
            return Correlation::mapEidovelaContext(
                array_key_exists('record', $data) ? $data['record'] : null,
                $data['profile'] ?? null,
            );
        case 'map_symbivela_record':
            $data = $object($input);
            return Correlation::mapSymbivelaRecord(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_rheovela_record':
            $data = $object($input);
            return Correlation::mapRheovelaRecord(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_aegivela_record':
            $data = $object($input);
            return Correlation::mapAegivelaRecord(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_harmovela_envelope':
            $data = $object($input);
            return Correlation::mapHarmovelaEnvelope(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_ontovela_assertion':
            $data = $object($input);
            return Correlation::mapOntovelaAssertion(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_ontovela_effect':
            $data = $object($input);
            return Correlation::mapOntovelaEffect(array_key_exists('record', $data) ? $data['record'] : null);
        case 'map_kelivela_record':
            $data = $object($input);
            return Correlation::mapKelivelaRecord(array_key_exists('record', $data) ? $data['record'] : null);
    }
    throw new \RuntimeException('unknown vector op: ' . $op);
}

function spec05CorrelationRun(): int
{
    $root = spec05Root();
    $total = 0;
    foreach (['correlation.json', 'propagation.json', 'mapping.json'] as $name) {
        $fixture = json_decode(
            (string) file_get_contents($root . '/spec/contract-0.5.0/' . $name),
            true,
            512,
            JSON_THROW_ON_ERROR,
        );
        spec05Check(($fixture['specVersion'] ?? null) === '0.5.0', $name . ': specVersion');
        foreach ($fixture['cases'] as $case) {
            $id = $case['id'];
            $expected = $case['expect'];
            try {
                $actual = spec05Execute($case['op'], $case['input']);
                spec05Check($expected['ok'] === true, $name . '/' . $id . ': expected failure, got success');
                spec05Check(
                    Json::equals($actual, $expected['result']),
                    $name . '/' . $id . ': result mismatch: ' . Json::encode($actual),
                );
            } catch (CorrelationException $error) {
                spec05Check($expected['ok'] === false,
                    $name . '/' . $id . ': expected success, got ' . $error->praxoCode);
                spec05Check($error->praxoCode === $expected['code'],
                    $name . '/' . $id . ': code ' . $error->praxoCode . ' != ' . $expected['code']);
            }
            $total++;
        }
    }
    spec05Check($total === 56, 'expected 56 correlation vectors, got ' . $total);

    $root = Correlation::startRun(null, 'run-1', 'session-1', [
        'scopeRef' => ['source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true],
    ]);
    $action = Correlation::startAction($root, 'action-1');
    $attempt = Correlation::startAttempt($action, 'attempt-1');
    spec05Check($attempt['attemptId'] === 'attempt-1' && $attempt['actionId'] === 'action-1', 'typed attempt');
    $freshCode = 'ok';
    try {
        Correlation::startAttempt($attempt, 'attempt-1');
    } catch (CorrelationException $error) {
        $freshCode = $error->praxoCode;
    }
    spec05Check($freshCode === Correlation::ERROR_CODE_INVALID, 'fresh attempt failure code');
    $conflictCode = 'ok';
    try {
        Correlation::resolveContext(
            ['runId' => 'run-1', 'rootRunId' => 'run-1'],
            ['runId' => 'run-2', 'rootRunId' => 'run-2'],
        );
    } catch (CorrelationException $error) {
        $conflictCode = $error->praxoCode;
    }
    spec05Check($conflictCode === Correlation::ERROR_CODE_CONFLICT, 'conflict failure code');
    $untrusted = Correlation::validateRef(
        ['source' => 'host', 'type' => 'scope', 'id' => 'scope-1', 'verified' => true],
        null,
        true,
    );
    spec05Check($untrusted['verified'] === false, 'untrusted ref forced false');
    $linked = Correlation::addCausalLink($attempt, [
        'type' => 'authorized-by',
        'target' => ['source' => 'aegivela', 'type' => 'policyDecision', 'id' => 'dec-1'],
    ]);
    spec05Check(count($linked['causalLinks']) === 1, 'causal link add');
    $envelope = Correlation::encodeEnvelope($root);
    $decoded = Correlation::decodeEnvelope($envelope);
    spec05Check($decoded['runId'] === 'run-1' && !isset($decoded['scopeRef']), 'envelope decode');
    $adopted = Correlation::adoptWorkerContext(Correlation::encodeWorker($root), 'run-local');
    spec05Check($adopted['runId'] === 'run-local' && count($adopted['causalLinks']) === 1, 'worker adopt');
    $trace = Correlation::validateTraceparent('00-0123456789abcdef0123456789abcdef-0123456789abcdef-01');
    spec05Check($trace['sampled'] === true, 'traceparent');
    $projection = Correlation::project($root);
    spec05Check($projection['specVersion'] === '0.5.0' && !isset($projection['scopeRef']), 'projection');

    $total += spec05CorRun();
    echo "php spec05 correlation tests passed ({$total})\n";
    return $total;
}
