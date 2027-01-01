<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

trait CorrelationMappingTrait
{
    private const PRODUCT_TYPES = [
        'nomivela' => [
            'registryAgent' => 'registryAgent',
            'namespace' => 'namespace',
            'instance' => 'instance',
            'evidence' => 'external',
        ],
        'eidovela' => [
            'verifiedContext' => 'principal',
        ],
        'symbivela' => [
            'approval' => 'approval',
            'humanDecision' => 'humanDecision',
        ],
        'rheovela' => [
            'process' => 'process',
            'event' => 'event',
        ],
        'aegivela' => [
            'policyEvaluation' => 'policyEvaluation',
            'policyDecision' => 'policyDecision',
            'approval' => 'approval',
            'grant' => 'grant',
            'evidence' => 'external',
        ],
        'harmovela' => [
            'envelope' => 'correlation',
            'event' => 'event',
        ],
        'kelivela' => [
            'sandbox' => 'sandbox',
            'operation' => 'operation',
        ],
        'ontovela' => [
            'twin' => 'twin',
            'assertion' => 'assertion',
            'snapshot' => 'snapshot',
            'effect' => 'effect',
            'receipt' => 'receipt',
        ],
    ];

    private const WORLD_STATE_KINDS = ['observed', 'reported', 'derived', 'inferred', 'predicted', 'simulated'];
    private const WORLD_BASIS_STATUSES = ['ready', 'stale', 'unknown', 'conflicted'];
    private const REAL_BASIS_ALLOWED_KINDS = ['observed', 'reported', 'derived'];

    private static function mappingText(array $record, string $key, ?string $label = null): string
    {
        $value = $record[$key] ?? null;
        if (!is_string($value) || $value === '' || $value !== trim($value)
            || self::profileHasControl($value)) {
            self::profileInvalid(($label ?? $key) . ' must be a non-empty trimmed string');
        }
        return $value;
    }

    private static function mappingRecord(mixed $value, string $label): array
    {
        if (!self::profileIsRecord($value)) {
            self::profileInvalid($label . ' must be an object');
        }
        return $value;
    }

    private static function mappingTruthy(mixed $value): bool
    {
        if ($value === null) {
            return false;
        }
        if (is_bool($value)) {
            return $value;
        }
        if (is_string($value)) {
            return $value !== '';
        }
        if (is_int($value) || is_float($value)) {
            return $value != 0;
        }
        if (is_array($value)) {
            return $value !== [];
        }
        return true;
    }

    private static function mappingOr(array $record, string $primary, string $fallback): mixed
    {
        if (array_key_exists($primary, $record) && self::mappingTruthy($record[$primary])) {
            return $record[$primary];
        }
        return array_key_exists($fallback, $record) ? $record[$fallback] : null;
    }

    public static function mapRef(
        mixed $product,
        mixed $kind,
        mixed $record,
        bool $trusted = false,
    ): array {
        if (!is_string($product) || !array_key_exists($product, self::PRODUCT_TYPES)) {
            self::profileInvalid('unknown product: ' . (is_string($product) ? $product : ''));
        }
        $mapping = self::PRODUCT_TYPES[$product];
        if (!is_string($kind) || !array_key_exists($kind, $mapping)) {
            self::profileInvalid('unknown ' . $product . ' mapping kind: ' . (is_string($kind) ? $kind : ''));
        }
        $record = self::mappingRecord($record, 'product record');
        $coreType = $mapping[$kind];
        $ref = [
            'source' => $product,
            'type' => $coreType,
            'id' => self::mappingText($record, 'id'),
        ];
        if (array_key_exists('version', $record)) {
            $ref['version'] = self::mappingText($record, 'version');
        }
        if (array_key_exists('verified', $record) && !is_bool($record['verified'])) {
            self::profileInvalid('verified must be boolean');
        }
        $ref['verified'] = $trusted ? (bool) ($record['verified'] ?? false) : false;
        return self::validateRef($ref, [$coreType], !$trusted);
    }

    public static function mapNomivelaEvidence(mixed $record): array
    {
        $record = self::mappingRecord($record, 'NOMIVELA evidence');
        $source = self::mappingText($record, 'source', 'evidence source');
        $correlationId = self::mappingText($record, 'correlationId', 'evidence correlationId');
        $idNode = array_key_exists('id', $record) ? $record['id'] : null;
        if (self::mappingTruthy($idNode)) {
            if (!is_string($idNode)) {
                self::profileInvalid('NOMIVELA evidence id must be a string');
            }
            $evidenceId = $idNode;
        } else {
            $evidenceId = $source . ':' . $correlationId;
        }
        $mapped = ['id' => $evidenceId];
        if (array_key_exists('version', $record)) {
            $mapped['version'] = $record['version'];
        }
        return self::mapRef('nomivela', 'evidence', $mapped, false);
    }

    public static function mapEidovelaContext(mixed $record, mixed $profile): array
    {
        $record = self::mappingRecord($record, 'EIDOVELA verified context');
        if (!is_string($profile) || !in_array($profile, ['v2', 'v3'], true)) {
            self::profileInvalid('EIDOVELA profile must be v2 or v3');
        }
        $issuer = self::mappingText($record, 'issuer', 'EIDOVELA issuer');
        if (array_key_exists('subjectRef', $record) && self::profileIsRecord($record['subjectRef'])) {
            $subjectId = self::mappingText($record['subjectRef'], 'id', 'EIDOVELA subjectRef.id');
        } elseif (array_key_exists('subjectRef', $record) && is_string($record['subjectRef'])) {
            $subjectId = self::mappingText($record, 'subjectRef', 'EIDOVELA subjectRef');
        } else {
            self::profileInvalid('EIDOVELA verified context requires subjectRef');
        }
        $namespace = null;
        if ($profile === 'v3') {
            if (array_key_exists('tenant_id', $record)) {
                self::profileInvalid('EIDOVELA v3 uses namespace, not legacy tenant_id');
            }
            $namespace = self::mappingText($record, 'namespace', 'EIDOVELA v3 namespace');
        }
        $compositeId = $issuer . ':' . ($namespace ?? '-') . ':' . $subjectId;
        $principalRecord = [
            'id' => $compositeId,
            'version' => $profile,
            'verified' => array_key_exists('verified', $record) ? $record['verified'] : false,
        ];
        $result = [
            'profile' => $profile,
            'issuer' => $issuer,
            'principalRef' => self::mapRef('eidovela', 'verifiedContext', $principalRecord, false),
            'namespace' => $namespace,
        ];
        if ($profile === 'v2' && array_key_exists('tenant_id', $record)) {
            $raw = $record['tenant_id'];
            if (!is_string($raw) || trim($raw) === '') {
                self::profileInvalid('EIDOVELA raw tenant_id invalid');
            }
            $result['rawTenantClaim'] = $raw;
        }
        return $result;
    }

    public static function mapSymbivelaRecord(mixed $record): array
    {
        $record = self::mappingRecord($record, 'SYMBIVELA record');
        $kind = $record['kind'] ?? null;
        if ($kind === 'approval') {
            $mapped = ['id' => self::mappingOr($record, 'approval_id', 'id')];
            if (array_key_exists('version', $record)) {
                $mapped['version'] = $record['version'];
            }
            return self::mapRef('symbivela', 'approval', $mapped, false);
        }
        if ($kind === 'humanDecision') {
            $mapped = ['id' => self::mappingOr($record, 'decision_id', 'id')];
            if (array_key_exists('version', $record)) {
                $mapped['version'] = $record['version'];
            }
            return self::mapRef('symbivela', 'humanDecision', $mapped, false);
        }
        self::profileInvalid('unknown SYMBIVELA mapping kind');
    }

    public static function mapRheovelaRecord(mixed $record): array
    {
        $record = self::mappingRecord($record, 'RHEOVELA record');
        $kind = $record['kind'] ?? null;
        if ($kind === 'process') {
            $ref = self::mapRef('rheovela', 'process', [
                'id' => self::mappingOr($record, 'stream_id', 'id'),
            ], false);
        } elseif ($kind === 'event') {
            $ref = self::mapRef('rheovela', 'event', [
                'id' => self::mappingText($record, 'id'),
            ], false);
        } else {
            self::profileInvalid('unknown RHEOVELA mapping kind');
        }
        return ['ref' => $ref, 'orderingAuthority' => 'rheovela'];
    }

    public static function mapAegivelaRecord(mixed $record): array
    {
        $record = self::mappingRecord($record, 'AEGIVELA record');
        $kind = self::mappingText($record, 'kind');
        if (!in_array($kind, ['policyEvaluation', 'policyDecision', 'approval', 'grant', 'evidence'], true)) {
            self::profileInvalid('unknown AEGIVELA mapping kind');
        }
        $mapped = ['id' => array_key_exists('id', $record) ? $record['id'] : null];
        if (array_key_exists('version', $record)) {
            $mapped['version'] = $record['version'];
        }
        return ['ref' => self::mapRef('aegivela', $kind, $mapped, false)];
    }

    public static function mapHarmovelaEnvelope(mixed $record): array
    {
        $record = self::mappingRecord($record, 'Harmovela envelope');
        $envelopeId = self::mappingText($record, 'id');
        self::mappingText($record, 'source');
        $result = [
            'eventRef' => self::mapRef('harmovela', 'event', ['id' => $envelopeId], false),
            'causalLinks' => [],
        ];
        if (array_key_exists('correlation_id', $record)) {
            $result['correlationRef'] = [
                'source' => 'harmovela',
                'type' => 'correlation',
                'id' => self::mappingText($record, 'correlation_id'),
                'verified' => false,
            ];
        }
        if (array_key_exists('causation_id', $record)) {
            $result['causalLinks'][] = [
                'type' => 'triggered-by',
                'target' => [
                    'source' => 'harmovela',
                    'type' => 'event',
                    'id' => self::mappingText($record, 'causation_id'),
                    'verified' => false,
                ],
            ];
        }
        return $result;
    }

    private static function mappingValidateObserved(array $record, string $label): void
    {
        if (!array_key_exists('sourceVerified', $record) || $record['sourceVerified'] !== true) {
            self::profileInvalid($label . ': observed state requires sourceVerified');
        }
        if (($record['sourceClass'] ?? null) !== 'independent-observer') {
            self::profileInvalid($label . ': observed state requires independent-observer');
        }
        $evidence = $record['evidenceRef'] ?? null;
        if (!self::profileIsRecord($evidence) || $evidence === []) {
            self::profileInvalid($label . ': observed state requires evidenceRef');
        }
        self::validateRef($evidence);
    }

    public static function mapOntovelaAssertion(mixed $record): array
    {
        $record = self::mappingRecord($record, 'ONTOVELA StateAssertion');
        $assertionId = self::mappingText($record, 'id');
        self::mappingText($record, 'source');
        $stateKind = self::mappingText($record, 'stateKind');
        if (!in_array($stateKind, self::WORLD_STATE_KINDS, true)) {
            self::profileInvalid('ONTOVELA stateKind not in frozen enum');
        }
        $basisStatus = array_key_exists('basisStatus', $record) ? $record['basisStatus'] : 'ready';
        if (!is_string($basisStatus) || !in_array($basisStatus, self::WORLD_BASIS_STATUSES, true)) {
            self::profileInvalid('ONTOVELA basisStatus not in frozen enum');
        }
        if ($basisStatus === 'ready' && !in_array($stateKind, self::REAL_BASIS_ALLOWED_KINDS, true)) {
            self::profileInvalid('ONTOVELA ready basis requires observed, reported or derived state');
        }
        if ($stateKind === 'observed') {
            self::mappingValidateObserved($record, 'ONTOVELA assertion');
        }
        $result = [
            'assertionRef' => self::mapRef('ontovela', 'assertion', ['id' => $assertionId], false),
            'stateKind' => $stateKind,
            'basisStatus' => $basisStatus,
        ];
        if (array_key_exists('evidenceRef', $record)) {
            $result['evidenceRef'] = self::validateRef($record['evidenceRef'], null, true);
        }
        return $result;
    }

    public static function mapOntovelaEffect(mixed $record): array
    {
        $record = self::mappingRecord($record, 'ONTOVELA effect');
        $effectId = self::mappingText($record, 'effectId');
        $stateKind = self::mappingText($record, 'stateKind');
        if (!in_array($stateKind, self::WORLD_STATE_KINDS, true)) {
            self::profileInvalid('ONTOVELA effect stateKind is required and must be in frozen enum');
        }
        if ($stateKind === 'observed') {
            self::mappingValidateObserved($record, 'ONTOVELA effect');
        }
        if (!array_key_exists('evidenceRef', $record) || !is_array($record['evidenceRef'])) {
            self::profileInvalid('ONTOVELA effect requires evidenceRef');
        }
        $effectRef = self::mapRef('ontovela', 'effect', ['id' => $effectId], false);
        $assertionId = array_key_exists('assertionId', $record) && self::mappingTruthy($record['assertionId'])
            ? $record['assertionId']
            : 'effect:' . $effectId;
        if (!is_string($assertionId)) {
            self::profileInvalid('ONTOVELA assertionId must be a string');
        }
        $assertionRef = self::mapRef('ontovela', 'assertion', ['id' => $assertionId], false);
        return [
            'effectRef' => $effectRef,
            'assertionRef' => $assertionRef,
            'stateKind' => $stateKind,
            'evidenceRef' => self::validateRef($record['evidenceRef'], null, true),
        ];
    }

    public static function mapKelivelaRecord(mixed $record): array
    {
        $record = self::mappingRecord($record, 'Kelivela record');
        $kind = $record['kind'] ?? null;
        if ($kind !== 'sandbox' && $kind !== 'operation') {
            self::profileInvalid('unknown Kelivela mapping kind');
        }
        return [
            'ref' => self::mapRef('kelivela', $kind, ['id' => self::mappingText($record, 'id')], false),
        ];
    }
}
