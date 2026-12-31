<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

trait CorrelationTransitionTrait
{
    private static function transitionHostRefs(mixed $host): array
    {
        if ($host === null) {
            return [];
        }
        if (!self::profileIsRecord($host)) {
            self::profileInvalid('host context contains non-host keys');
        }
        $allowed = ['scopeRef', 'correlationRef', 'sessionRef', 'processRef'];
        foreach (array_keys($host) as $key) {
            if (!is_string($key) || !in_array($key, $allowed, true)) {
                self::profileInvalid('host context contains non-host keys');
            }
        }
        $refs = [];
        foreach ($allowed as $key) {
            if (array_key_exists($key, $host)) {
                $refs[$key] = self::validateRef($host[$key], self::REF_FIELDS[$key]);
            }
        }
        return $refs;
    }

    public static function startRun(
        mixed $parent,
        mixed $runId,
        mixed $sessionId = null,
        mixed $host = null,
    ): array {
        $runId = self::validateId($runId);
        $hostRefs = self::transitionHostRefs($host);
        $result = ['runId' => $runId, 'rootRunId' => $runId];
        if ($sessionId !== null) {
            $result['sessionId'] = $sessionId;
        }
        if ($parent !== null) {
            $p = self::validate($parent);
            if (!array_key_exists('runId', $p) || $p['runId'] === '') {
                self::profileInvalid('parent run has no runId');
            }
            if ($p['runId'] === $runId) {
                self::profileInvalid('spawn runId must differ from parent runId');
            }
            $root = array_key_exists('rootRunId', $p) && $p['rootRunId'] !== ''
                ? $p['rootRunId']
                : $p['runId'];
            $result = ['runId' => $runId, 'rootRunId' => $root, 'parentRunId' => $p['runId']];
            foreach (['scopeRef', 'correlationRef', 'processRef', 'sessionRef'] as $key) {
                if (array_key_exists($key, $p)) {
                    $result[$key] = $p[$key];
                }
            }
            if ($sessionId === null && array_key_exists('sessionId', $p)) {
                $result['sessionId'] = $p['sessionId'];
            }
            if ($sessionId !== null) {
                $result['sessionId'] = $sessionId;
            }
        }
        foreach ($hostRefs as $key => $ref) {
            $result[$key] = $ref;
        }
        return self::validate($result);
    }

    public static function startAction(mixed $snapshot, mixed $actionId): array
    {
        $result = self::validate($snapshot);
        $result['actionId'] = self::validateId($actionId);
        unset($result['attemptId']);
        return self::validate($result);
    }

    public static function startAttempt(mixed $snapshot, mixed $attemptId): array
    {
        $result = self::validate($snapshot);
        if (!array_key_exists('actionId', $result) || $result['actionId'] === '') {
            self::profileInvalid('attempt requires actionId');
        }
        $attemptId = self::validateId($attemptId);
        if (array_key_exists('attemptId', $result) && $attemptId === $result['attemptId']) {
            self::profileInvalid('attemptId must be fresh per dispatch');
        }
        $result['attemptId'] = $attemptId;
        return self::validate($result);
    }

    public static function authorizeRetry(mixed $data): array
    {
        if (!self::profileIsRecord($data)) {
            self::profileInvalid('retry input must be an object');
        }
        $certainty = $data['effectCertainty'] ?? null;
        if (!is_string($certainty)
            || !in_array($certainty, ['not-started', 'proven-no-effect', 'committed', 'unknown'], true)) {
            self::profileInvalid('unknown effectCertainty');
        }
        foreach (['idempotent', 'hasIdempotencyKey', 'reconciled', 'effectConfirmedAbsent'] as $key) {
            if (array_key_exists($key, $data) && !is_bool($data[$key])) {
                self::profileInvalid($key . ' must be boolean');
            }
        }
        $idempotent = $data['idempotent'] ?? false;
        $hasKey = $data['hasIdempotencyKey'] ?? false;
        $reconciled = $data['reconciled'] ?? false;
        $absent = $data['effectConfirmedAbsent'] ?? false;
        if ($certainty === 'committed') {
            return ['allowRetry' => false, 'reason' => 'committed-effect'];
        }
        if ($certainty === 'not-started' || $certainty === 'proven-no-effect') {
            return ['allowRetry' => true, 'reason' => 'no-effect-evidence'];
        }
        if ($reconciled && $absent) {
            return ['allowRetry' => true, 'reason' => 'reconciled-absent'];
        }
        if ($idempotent && $hasKey) {
            return ['allowRetry' => true, 'reason' => 'idempotency-key'];
        }
        return ['allowRetry' => false, 'reason' => 'unknown-effect-no-idempotency'];
    }

    public static function resumeRun(
        mixed $previous,
        mixed $newRunId,
        mixed $checkpointRef = null,
        mixed $relation = 'resume-of',
        mixed $hostScopeRef = null,
    ): array {
        $p = self::validate($previous);
        if (!array_key_exists('runId', $p) || $p['runId'] === '') {
            self::profileInvalid('previous run has no runId');
        }
        $newRunId = self::validateId($newRunId);
        if ($newRunId === $p['runId']) {
            self::profileInvalid('resume must mint a new runId');
        }
        if (!is_string($relation) || !in_array($relation, ['resume-of', 'retry-of'], true)) {
            self::profileInvalid('resume relation must be resume-of or retry-of');
        }
        $result = ['runId' => $newRunId, 'rootRunId' => $newRunId];
        $links = [[
            'type' => $relation,
            'target' => ['source' => 'praxo-core', 'type' => 'run', 'id' => $p['runId'], 'verified' => true],
        ]];
        if ($checkpointRef !== null) {
            $cref = self::validateRef($checkpointRef, ['checkpoint']);
            $result['checkpointRef'] = $cref;
            $links[] = ['type' => $relation, 'target' => $cref];
        }
        $result['causalLinks'] = $links;
        foreach (['sessionId', 'correlationRef', 'processRef'] as $key) {
            if (array_key_exists($key, $p)) {
                $result[$key] = $p[$key];
            }
        }
        if ($hostScopeRef !== null) {
            $result['scopeRef'] = self::validateRef($hostScopeRef, ['scope']);
        }
        return self::validate($result);
    }

    public static function addCausalLink(mixed $snapshot, mixed $link, bool $untrusted = false): array
    {
        $result = self::validate($snapshot);
        $item = self::validateLink($link, $untrusted);
        $links = $result['causalLinks'] ?? [];
        $key = self::profileLinkKey($item);
        foreach ($links as $existing) {
            if (self::profileLinkKey($existing) === $key) {
                return self::validate($result);
            }
        }
        if (count($links) >= self::MAX_CAUSAL_LINKS) {
            self::profileInvalid('causalLinks limit reached');
        }
        $links[] = $item;
        $result['causalLinks'] = $links;
        return self::validate($result);
    }

    public static function addDomainRef(mixed $snapshot, mixed $ref, bool $untrusted = false): array
    {
        $result = self::validate($snapshot);
        $item = self::validateRef($ref, null, $untrusted);
        $refs = $result['domainRefs'] ?? [];
        $key = self::profileRefKey($item);
        foreach ($refs as $index => $existing) {
            if (self::profileRefKey($existing) === $key) {
                $refs[$index]['verified'] = $existing['verified'] && $item['verified'];
                $result['domainRefs'] = $refs;
                return self::validate($result);
            }
        }
        if (count($refs) >= self::MAX_DOMAIN_REFS) {
            self::profileInvalid('domainRefs limit reached');
        }
        $refs[] = $item;
        $result['domainRefs'] = $refs;
        return self::validate($result);
    }

    private static function transitionMergeRefPair(array $a, array $b): array
    {
        $merged = $b;
        $merged['verified'] = (bool) (($a['verified'] ?? false) && ($b['verified'] ?? false));
        return $merged;
    }

    public static function resolveContext(
        mixed $explicit,
        mixed $ambient,
        bool $untrustedExplicit = false,
    ): array {
        if ($explicit === null && $ambient === null) {
            self::profileInvalid('no context provided');
        }
        $a = $ambient !== null ? self::validate($ambient) : null;
        $e = $explicit !== null ? self::validate($explicit, $untrustedExplicit) : null;
        if ($e === null) {
            return $a;
        }
        if ($a === null) {
            return $e;
        }
        foreach (['runId', 'rootRunId', 'sessionId', 'parentRunId'] as $key) {
            $hasA = array_key_exists($key, $a) && $a[$key] !== '';
            $hasE = array_key_exists($key, $e) && $e[$key] !== '';
            if ($hasA && $hasE && $a[$key] !== $e[$key]) {
                self::profileConflict('explicit and ambient disagree on ' . $key);
            }
        }
        foreach (['scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (array_key_exists($key, $a) && array_key_exists($key, $e)
                && self::profileRefKey($a[$key]) !== self::profileRefKey($e[$key])) {
                self::profileConflict('explicit and ambient disagree on ' . $key);
            }
        }
        $merged = $a;
        foreach (['runId', 'rootRunId', 'sessionId', 'parentRunId'] as $key) {
            $hasMerged = array_key_exists($key, $merged) && $merged[$key] !== '';
            if (!$hasMerged && array_key_exists($key, $e)) {
                $merged[$key] = $e[$key];
            }
        }
        foreach (['actionId', 'attemptId'] as $key) {
            if (array_key_exists($key, $e)) {
                $merged[$key] = $e[$key];
            }
        }
        foreach (['scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef'] as $key) {
            if (array_key_exists($key, $a) && array_key_exists($key, $e)) {
                $merged[$key] = self::transitionMergeRefPair($a[$key], $e[$key]);
            } elseif (array_key_exists($key, $e)) {
                $merged[$key] = $e[$key];
            }
        }
        $domain = [];
        foreach ($a['domainRefs'] ?? [] as $ref) {
            $domain[self::profileRefKey($ref)] = $ref;
        }
        foreach ($e['domainRefs'] ?? [] as $ref) {
            $key = self::profileRefKey($ref);
            if (array_key_exists($key, $domain)) {
                $domain[$key]['verified'] = $domain[$key]['verified'] || $ref['verified'];
            } else {
                $domain[$key] = $ref;
            }
        }
        if ($domain !== []) {
            $merged['domainRefs'] = array_values($domain);
        }
        $links = [];
        foreach (array_merge($a['causalLinks'] ?? [], $e['causalLinks'] ?? []) as $link) {
            $links[self::profileLinkKey($link)] = $link;
        }
        if ($links !== []) {
            $merged['causalLinks'] = array_values($links);
        }
        return self::validate($merged);
    }
}
