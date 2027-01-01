<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

trait CorrelationProfileTrait
{
    private const REF_TYPES = [
        'scope', 'correlation', 'session', 'process', 'checkpoint', 'run', 'event',
        'namespace', 'registryAgent', 'principal', 'instance', 'policyEvaluation',
        'policyDecision', 'approval', 'grant', 'humanDecision', 'effect', 'receipt',
        'operation', 'twin', 'assertion', 'snapshot', 'sandbox', 'external',
    ];

    private const CAUSAL_EDGES = [
        'triggered-by' => ['event', 'operation', 'process'],
        'retry-of' => ['run', 'operation'],
        'resume-of' => ['run', 'checkpoint'],
        'compensates' => ['effect', 'operation'],
        'authorized-by' => ['policyDecision'],
        'approved-by' => ['approval'],
        'human-decided-by' => ['humanDecision'],
        'evaluated-by' => ['policyEvaluation'],
        'observes' => ['effect', 'receipt', 'assertion'],
        'links-run' => ['run'],
    ];

    private const SNAPSHOT_FIELDS = [
        'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId',
        'scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef',
        'domainRefs', 'causalLinks',
    ];

    private const STRING_FIELDS = [
        'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId',
    ];

    private const REF_FIELDS = [
        'scopeRef' => ['scope'],
        'correlationRef' => ['correlation'],
        'sessionRef' => ['session'],
        'processRef' => ['process'],
        'checkpointRef' => ['checkpoint'],
    ];

    private static function profileValidateSessionId(mixed $value): string
    {
        if (!is_string($value) || $value === '' || $value !== trim($value)
            || self::profileCharLength($value) > 128 || self::profileHasControl($value)) {
            self::profileInvalid('sessionId invalid');
        }
        return $value;
    }

    public static function validateId(mixed $value): string
    {
        if (!is_string($value) || $value === '' || $value !== trim($value)) {
            self::profileInvalid('id must be a non-empty trimmed string');
        }
        if (self::profileCharLength($value) > self::MAX_ID_LENGTH || self::profileHasControl($value)
            || preg_match('/^[A-Za-z0-9._:-]{1,128}$/D', $value) !== 1) {
            self::profileInvalid('id format rejected');
        }
        return $value;
    }

    public static function validateRef(mixed $value, ?array $expectedTypes = null, bool $untrusted = false): array
    {
        if (!self::profileIsRecord($value)) {
            self::profileInvalid('ref must be an object');
        }
        $allowed = ['source', 'type', 'id', 'version', 'verified'];
        foreach (array_keys($value) as $key) {
            if (!is_string($key) || !in_array($key, $allowed, true)) {
                self::profileInvalid('ref contains unknown fields');
            }
        }
        $source = $value['source'] ?? null;
        $rtype = $value['type'] ?? null;
        $rid = $value['id'] ?? null;
        if (!is_string($source) || preg_match('/^[a-z0-9][a-z0-9._-]{0,63}$/D', $source) !== 1) {
            self::profileInvalid('ref source invalid');
        }
        if (!is_string($rtype) || !in_array($rtype, self::REF_TYPES, true)
            || preg_match('/^[a-z][a-zA-Z0-9]{0,63}$/D', $rtype) !== 1) {
            self::profileInvalid('ref type not in frozen enum');
        }
        if ($expectedTypes !== null && !in_array($rtype, $expectedTypes, true)) {
            self::profileInvalid('ref type not allowed for this field or edge');
        }
        if (!is_string($rid) || $rid === '' || $rid !== trim($rid)
            || self::profileCharLength($rid) > self::MAX_REF_ID_LENGTH || self::profileHasControl($rid)) {
            self::profileInvalid('ref id invalid');
        }
        $result = ['source' => $source, 'type' => $rtype, 'id' => $rid];
        if (array_key_exists('version', $value)) {
            $version = $value['version'];
            if (!is_string($version) || $version === ''
                || self::profileCharLength($version) > self::MAX_REF_VERSION_LENGTH
                || self::profileHasControl($version)) {
                self::profileInvalid('ref version invalid');
            }
            $result['version'] = $version;
        }
        $verified = array_key_exists('verified', $value) ? $value['verified'] : false;
        if (!is_bool($verified)) {
            self::profileInvalid('ref verified must be a boolean');
        }
        $result['verified'] = $untrusted ? false : $verified;
        return $result;
    }

    public static function validateLink(mixed $value, bool $untrusted = false): array
    {
        if (!self::profileIsRecord($value) || count($value) !== 2
            || !array_key_exists('type', $value) || !array_key_exists('target', $value)) {
            self::profileInvalid('causal link must have exactly type and target');
        }
        $ltype = $value['type'];
        if (!is_string($ltype) || !array_key_exists($ltype, self::CAUSAL_EDGES)) {
            self::profileInvalid('causal edge type not in frozen enum');
        }
        $target = self::validateRef($value['target'], self::CAUSAL_EDGES[$ltype], $untrusted);
        return ['type' => $ltype, 'target' => $target];
    }

    public static function validate(mixed $value, bool $untrusted = false): array
    {
        if (!self::profileIsRecord($value)) {
            self::profileInvalid('snapshot must be an object');
        }
        foreach (array_keys($value) as $key) {
            if (!is_string($key) || !in_array($key, self::SNAPSHOT_FIELDS, true)) {
                self::profileInvalid('snapshot contains unknown fields');
            }
        }
        $result = [];
        foreach (self::STRING_FIELDS as $key) {
            if (!array_key_exists($key, $value)) {
                continue;
            }
            $item = $value[$key];
            $result[$key] = $key === 'sessionId'
                ? self::profileValidateSessionId($item)
                : self::validateId($item);
        }
        if (isset($result['runId'], $result['parentRunId']) && $result['runId'] === $result['parentRunId']) {
            self::profileInvalid('run cannot be its own parent');
        }
        foreach (self::REF_FIELDS as $key => $allowedTypes) {
            if (!array_key_exists($key, $value)) {
                continue;
            }
            if ($value[$key] === null) {
                self::profileInvalid($key . ' must be omitted when absent, not null');
            }
            $result[$key] = self::validateRef($value[$key], $allowedTypes, $untrusted);
        }
        if (array_key_exists('domainRefs', $value)) {
            $raw = $value['domainRefs'];
            if (!is_array($raw) || !array_is_list($raw) || count($raw) > self::MAX_DOMAIN_REFS) {
                self::profileInvalid('domainRefs exceeds limit');
            }
            $merged = [];
            foreach ($raw as $item) {
                $ref = self::validateRef($item, null, $untrusted);
                $key = self::profileRefKey($ref);
                if (!array_key_exists($key, $merged)) {
                    $merged[$key] = $ref;
                }
            }
            if ($merged !== []) {
                $result['domainRefs'] = array_values($merged);
            }
        }
        if (array_key_exists('causalLinks', $value)) {
            $raw = $value['causalLinks'];
            if (!is_array($raw) || !array_is_list($raw) || count($raw) > self::MAX_CAUSAL_LINKS) {
                self::profileInvalid('causalLinks exceeds limit');
            }
            $merged = [];
            foreach ($raw as $item) {
                $link = self::validateLink($item, $untrusted);
                $key = self::profileLinkKey($link);
                if (!array_key_exists($key, $merged)) {
                    $merged[$key] = $link;
                }
            }
            if ($merged !== []) {
                $result['causalLinks'] = array_values($merged);
            }
        }
        if (self::profileByteLen($result) > self::MAX_SNAPSHOT_BYTES) {
            self::profileInvalid('snapshot exceeds byte budget');
        }
        return $result;
    }

    public static function projectRef(array $ref): array
    {
        $result = ['source' => $ref['source'], 'type' => $ref['type'], 'id' => $ref['id']];
        if (array_key_exists('version', $ref)) {
            $result['version'] = $ref['version'];
        }
        return $result;
    }

    public static function project(
        mixed $snapshot,
        bool $includeScopeRef = false,
        bool $includeDomainRefs = false,
    ): array {
        $snap = self::validate($snapshot);
        $result = ['specVersion' => self::SPEC_VERSION];
        foreach (self::STRING_FIELDS as $key) {
            if (array_key_exists($key, $snap)) {
                $result[$key] = $snap[$key];
            }
        }
        foreach (['correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (array_key_exists($key, $snap)) {
                $result[$key] = self::projectRef($snap[$key]);
            }
        }
        if ($includeScopeRef && array_key_exists('scopeRef', $snap)) {
            $result['scopeRef'] = self::projectRef($snap['scopeRef']);
        }
        if ($includeDomainRefs && array_key_exists('domainRefs', $snap)) {
            $result['domainRefs'] = array_map(
                static fn (array $ref): array => self::projectRef($ref),
                $snap['domainRefs'],
            );
        }
        if (array_key_exists('causalLinks', $snap)) {
            $result['causalLinks'] = array_map(
                static fn (array $link): array => [
                    'type' => $link['type'],
                    'target' => self::projectRef($link['target']),
                ],
                $snap['causalLinks'],
            );
        }
        return $result;
    }
}
