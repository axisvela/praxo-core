<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

trait CorrelationPropagationTrait
{
    private const TRACEPARENT_RE = '/^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$/D';
    private const TRACESTATE_KEY_RE = '/^(?:[a-z][a-z0-9_*\/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$/D';
    private const TRACESTATE_VALUE_RE = '/^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$/D';

    private static function propagationZeroHex(string $value): bool
    {
        return $value === str_repeat('0', strlen($value));
    }

    public static function validateTraceparent(mixed $value): array
    {
        if (!is_string($value) || strlen($value) > 55) {
            self::profileInvalid('traceparent must be a string of at most 55 characters');
        }
        if (preg_match(self::TRACEPARENT_RE, $value, $match) !== 1) {
            self::profileInvalid('traceparent must be strict lowercase version 00');
        }
        $traceId = $match[1];
        $spanId = $match[2];
        $flags = $match[3];
        if (self::propagationZeroHex($traceId)) {
            self::profileInvalid('traceparent trace-id must not be all zero');
        }
        if (self::propagationZeroHex($spanId)) {
            self::profileInvalid('traceparent parent-id must not be all zero');
        }
        return [
            'version' => '00',
            'traceId' => $traceId,
            'spanId' => $spanId,
            'flags' => $flags,
            'sampled' => (hexdec($flags) & 1) === 1,
        ];
    }

    public static function formatTraceparent(mixed $traceId, mixed $spanId, mixed $flags = '01'): string
    {
        if (!is_string($traceId) || preg_match('/^[0-9a-f]{32}$/D', $traceId) !== 1) {
            self::profileInvalid('trace-id must be 32 lowercase hex characters');
        }
        if (self::propagationZeroHex($traceId)) {
            self::profileInvalid('trace-id must not be all zero');
        }
        if (!is_string($spanId) || preg_match('/^[0-9a-f]{16}$/D', $spanId) !== 1) {
            self::profileInvalid('span-id must be 16 lowercase hex characters');
        }
        if (self::propagationZeroHex($spanId)) {
            self::profileInvalid('span-id must not be all zero');
        }
        if (!is_string($flags) || preg_match('/^[0-9a-f]{2}$/D', $flags) !== 1) {
            self::profileInvalid('trace flags must be 2 lowercase hex characters');
        }
        $value = '00-' . $traceId . '-' . $spanId . '-' . $flags;
        self::validateTraceparent($value);
        return $value;
    }

    public static function validateTracestate(mixed $value): array
    {
        if ($value === null) {
            return [];
        }
        if (!is_string($value)) {
            self::profileInvalid('tracestate must be a string');
        }
        if (self::profileHasControl($value)) {
            self::profileInvalid('tracestate contains control characters');
        }
        if (strlen($value) > self::MAX_TRACE_STATE_BYTES) {
            self::profileInvalid('tracestate exceeds byte limit');
        }
        if (trim($value) === '') {
            self::profileInvalid('tracestate must not be empty when present');
        }
        $members = explode(',', $value);
        if (count($members) > self::MAX_TRACE_STATE_MEMBERS) {
            self::profileInvalid('tracestate exceeds member limit');
        }
        $seen = [];
        $parsed = [];
        foreach ($members as $member) {
            $text = trim($member);
            if (!str_contains($text, '=')) {
                self::profileInvalid("tracestate member missing '='");
            }
            [$key, $val] = explode('=', $text, 2);
            if (preg_match(self::TRACESTATE_KEY_RE, $key) !== 1) {
                self::profileInvalid('tracestate key invalid');
            }
            if (array_key_exists($key, $seen)) {
                self::profileInvalid('duplicate tracestate key');
            }
            if ($val === '' || preg_match(self::TRACESTATE_VALUE_RE, $val) !== 1
                || str_starts_with($val, ' ') || str_ends_with($val, ' ')) {
                self::profileInvalid('tracestate value invalid');
            }
            $seen[$key] = true;
            $parsed[] = ['key' => $key, 'value' => $val];
        }
        return $parsed;
    }

    public static function formatTracestate(array $members): string
    {
        if ($members === []) {
            return '';
        }
        $parts = [];
        foreach ($members as $member) {
            $parts[] = $member['key'] . '=' . $member['value'];
        }
        $value = implode(',', $parts);
        self::validateTracestate($value);
        return $value;
    }

    public static function encodeObservation(
        mixed $traceId = null,
        mixed $spanId = null,
        mixed $flags = '01',
        mixed $tracestate = null,
        mixed $traceparent = null,
    ): array {
        if ($traceparent !== null) {
            $parsed = self::validateTraceparent($traceparent);
            if ($traceId !== null || $spanId !== null) {
                self::profileInvalid('provide traceparent or trace_id/span_id, not both');
            }
            $traceId = $parsed['traceId'];
            $spanId = $parsed['spanId'];
            $flags = $parsed['flags'];
        }
        $formatted = self::formatTraceparent($traceId, $spanId, $flags);
        $headers = ['traceparent' => $formatted];
        if ($tracestate !== null) {
            $parsedState = self::validateTracestate($tracestate);
            if ($parsedState !== []) {
                $headers['tracestate'] = self::formatTracestate($parsedState);
            }
        }
        return $headers;
    }

    public static function encodeObservationFromTraceparent(
        mixed $traceparent,
        mixed $tracestate = null,
    ): array {
        return self::encodeObservation(
            traceId: null,
            spanId: null,
            flags: '01',
            tracestate: $tracestate,
            traceparent: $traceparent,
        );
    }

    public static function decodeObservation(mixed $headers): array
    {
        if (!self::profileIsRecord($headers)) {
            self::profileInvalid('headers must be an object');
        }
        $lowered = [];
        foreach ($headers as $key => $value) {
            if (!is_string($key) || !is_string($value)) {
                self::profileInvalid('header names and values must be strings');
            }
            if (self::profileHasControl($value)) {
                self::profileInvalid('header value contains control characters');
            }
            $lowered[strtolower($key)] = $value;
        }
        if (!array_key_exists('traceparent', $lowered)) {
            self::profileInvalid('traceparent header is required');
        }
        $parsed = self::validateTraceparent($lowered['traceparent']);
        $normalizedState = null;
        if (array_key_exists('tracestate', $lowered)) {
            $parsedState = self::validateTracestate($lowered['tracestate']);
            $normalizedState = $parsedState === [] ? null : self::formatTracestate($parsedState);
        }
        return [
            'traceId' => $parsed['traceId'],
            'spanId' => $parsed['spanId'],
            'flags' => $parsed['flags'],
            'sampled' => $parsed['sampled'],
            'tracestate' => $normalizedState,
        ];
    }

    public static function encodeEnvelope(mixed $snapshot): array
    {
        $validated = self::validate($snapshot);
        if (!array_key_exists('runId', $validated) || !array_key_exists('rootRunId', $validated)) {
            self::profileInvalid('propagated snapshot requires runId and rootRunId');
        }
        $envelope = [
            'kind' => self::PROPAGATION_KIND,
            'version' => self::PROPAGATION_VERSION,
            'runId' => $validated['runId'],
            'rootRunId' => $validated['rootRunId'],
        ];
        if (array_key_exists('sessionId', $validated)) {
            $envelope['sessionId'] = $validated['sessionId'];
        }
        foreach (['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (array_key_exists($key, $validated)) {
                $envelope[$key] = self::projectRef($validated[$key]);
            }
        }
        if (array_key_exists('domainRefs', $validated)) {
            if (count($validated['domainRefs']) > self::MAX_WORKER_ENVELOPE_DOMAIN_REFS) {
                self::profileInvalid('domainRefs exceeds propagation limit');
            }
            $envelope['domainRefs'] = array_map(
                static fn (array $ref): array => self::projectRef($ref),
                $validated['domainRefs'],
            );
        }
        if (array_key_exists('causalLinks', $validated)) {
            if (count($validated['causalLinks']) > self::MAX_PROPAGATION_CAUSAL_LINKS) {
                self::profileInvalid('causalLinks exceeds propagation limit');
            }
            $envelope['causalLinks'] = array_map(
                static fn (array $link): array => [
                    'type' => $link['type'],
                    'target' => self::projectRef($link['target']),
                ],
                $validated['causalLinks'],
            );
        }
        if (self::profileByteLen($envelope) > self::MAX_ENVELOPE_BYTES) {
            self::profileInvalid('envelope exceeds byte budget');
        }
        return $envelope;
    }

    public static function decodeEnvelope(mixed $value): array
    {
        if (!self::profileIsRecord($value)) {
            self::profileInvalid('envelope must be an object');
        }
        $allowed = [
            'kind', 'version', 'runId', 'rootRunId', 'sessionId',
            'correlationRef', 'sessionRef', 'processRef', 'checkpointRef',
            'domainRefs', 'causalLinks',
        ];
        foreach (array_keys($value) as $key) {
            if (!is_string($key) || !in_array($key, $allowed, true)) {
                self::profileInvalid('envelope contains unknown fields');
            }
        }
        if (($value['kind'] ?? null) !== self::PROPAGATION_KIND
            || ($value['version'] ?? null) !== self::PROPAGATION_VERSION) {
            self::profileInvalid('envelope kind or version mismatch');
        }
        if (self::profileByteLen($value) > self::MAX_ENVELOPE_BYTES) {
            self::profileInvalid('envelope exceeds byte budget');
        }
        $snapshot = [];
        foreach (['runId', 'rootRunId', 'sessionId'] as $key) {
            if (array_key_exists($key, $value)) {
                $snapshot[$key] = $value[$key];
            }
        }
        if (!array_key_exists('runId', $snapshot) || !array_key_exists('rootRunId', $snapshot)) {
            self::profileInvalid('envelope requires runId and rootRunId');
        }
        foreach (['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (!array_key_exists($key, $value)) {
                continue;
            }
            if (!self::profileIsRecord($value[$key])) {
                self::profileInvalid('ref must be an object');
            }
            $snapshot[$key] = $value[$key];
        }
        foreach ([
            'domainRefs' => self::MAX_WORKER_ENVELOPE_DOMAIN_REFS,
            'causalLinks' => self::MAX_PROPAGATION_CAUSAL_LINKS,
        ] as $key => $limit) {
            if (!array_key_exists($key, $value)) {
                continue;
            }
            if (!is_array($value[$key]) || !array_is_list($value[$key]) || count($value[$key]) > $limit) {
                self::profileInvalid("envelope {$key} exceeds propagation limit");
            }
            $snapshot[$key] = $value[$key];
        }
        return self::validate($snapshot, true);
    }

    public static function encodeWorker(mixed $snapshot): string
    {
        $envelope = self::encodeEnvelope($snapshot);
        $encoded = self::profileCanonical($envelope, true);
        if (strlen($encoded) > self::MAX_ENVELOPE_BYTES) {
            self::profileInvalid('worker envelope exceeds byte budget');
        }
        return $encoded;
    }

    public static function decodeWorker(mixed $payload): array
    {
        if (!is_string($payload)) {
            self::profileInvalid('worker payload must be a JSON string');
        }
        if (strlen($payload) > self::MAX_ENVELOPE_BYTES) {
            self::profileInvalid('worker envelope exceeds byte budget');
        }
        try {
            $data = json_decode($payload, true, 512, JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            self::profileInvalid('worker payload is not valid JSON');
        }
        return self::decodeEnvelope($data);
    }

    public static function encodeMcpMeta(mixed $snapshot): array
    {
        return [self::MCP_META_KEY => self::encodeEnvelope($snapshot)];
    }

    public static function decodeMcpMeta(mixed $meta): array
    {
        if (!self::profileIsRecord($meta)) {
            self::profileInvalid('MCP _meta must be an object');
        }
        if (!array_key_exists(self::MCP_META_KEY, $meta)) {
            self::profileInvalid('MCP _meta missing correlation entry');
        }
        return self::decodeEnvelope($meta[self::MCP_META_KEY]);
    }

    public static function adoptContext(
        mixed $incoming,
        mixed $localRunId,
        mixed $sessionId = null,
        mixed $hostScopeRef = null,
    ): array {
        $validatedIncoming = self::validate($incoming, true);
        if (!array_key_exists('runId', $validatedIncoming)) {
            self::profileInvalid('propagated context has no runId');
        }
        $runId = self::validateId($localRunId);
        if ($runId === $validatedIncoming['runId']) {
            self::profileInvalid('adopted runId must differ from propagated runId');
        }
        $result = ['runId' => $runId, 'rootRunId' => $runId];
        if ($sessionId !== null) {
            $result['sessionId'] = $sessionId;
        } elseif (array_key_exists('sessionId', $validatedIncoming)) {
            $result['sessionId'] = $validatedIncoming['sessionId'];
        }
        foreach (['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (array_key_exists($key, $validatedIncoming)) {
                $ref = self::projectRef($validatedIncoming[$key]);
                $ref['verified'] = false;
                $result[$key] = $ref;
            }
        }
        if ($hostScopeRef !== null) {
            $result['scopeRef'] = self::validateRef($hostScopeRef, ['scope']);
        }
        if (array_key_exists('domainRefs', $validatedIncoming)) {
            $refs = [];
            foreach (array_slice($validatedIncoming['domainRefs'], 0, self::MAX_WORKER_ENVELOPE_DOMAIN_REFS) as $ref) {
                $projected = self::projectRef($ref);
                $projected['verified'] = false;
                $refs[] = $projected;
            }
            $result['domainRefs'] = $refs;
        }
        $links = [];
        foreach ($validatedIncoming['causalLinks'] ?? [] as $link) {
            $target = self::projectRef($link['target']);
            $target['verified'] = false;
            $links[] = ['type' => $link['type'], 'target' => $target];
        }
        $newLink = [
            'type' => 'links-run',
            'target' => [
                'source' => 'praxo-core',
                'type' => 'run',
                'id' => $validatedIncoming['runId'],
                'verified' => false,
            ],
        ];
        $duplicate = false;
        foreach ($links as $existing) {
            if (self::profileLinkKey($existing) === self::profileLinkKey($newLink)) {
                $duplicate = true;
                break;
            }
        }
        if (!$duplicate) {
            $links[] = $newLink;
        }
        if ($links !== []) {
            if (count($links) > self::MAX_CAUSAL_LINKS) {
                self::profileInvalid('adopted causalLinks exceed snapshot limit');
            }
            $result['causalLinks'] = $links;
        }
        return self::validate($result);
    }

    public static function adoptWorkerContext(
        mixed $payload,
        mixed $localRunId,
        mixed $sessionId = null,
        mixed $hostScopeRef = null,
    ): array {
        return self::adoptContext(self::decodeWorker($payload), $localRunId, $sessionId, $hostScopeRef);
    }

    public static function adoptMcpContext(
        mixed $meta,
        mixed $localRunId,
        mixed $sessionId = null,
        mixed $hostScopeRef = null,
    ): array {
        return self::adoptContext(self::decodeMcpMeta($meta), $localRunId, $sessionId, $hostScopeRef);
    }
}
