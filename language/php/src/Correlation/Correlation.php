<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

require_once __DIR__ . '/CorrelationException.php';
require_once __DIR__ . '/CorrelationSupportTrait.php';
require_once __DIR__ . '/CorrelationProfileTrait.php';
require_once __DIR__ . '/CorrelationTransitionTrait.php';
require_once __DIR__ . '/CorrelationPropagationTrait.php';
require_once __DIR__ . '/CorrelationMappingTrait.php';

final class Correlation
{
    use CorrelationSupportTrait;
    use CorrelationProfileTrait;
    use CorrelationTransitionTrait;
    use CorrelationPropagationTrait;
    use CorrelationMappingTrait;

    public const SPEC_VERSION = '0.5.0';
    public const PROFILE_NAME = 'execution-correlation';
    public const PROPAGATION_VERSION = '0.5.0';
    public const PROPAGATION_KIND = 'praxo/correlation';
    public const MCP_META_KEY = 'praxo.correlation/0.5.0';
    public const ERROR_CODE_INVALID = 'AGENT_CORRELATION_INVALID';
    public const ERROR_CODE_CONFLICT = 'AGENT_CORRELATION_CONFLICT';
    public const MAX_SNAPSHOT_BYTES = 4096;
    public const MAX_ENVELOPE_BYTES = 4096;
    public const MAX_DOMAIN_REFS = 32;
    public const MAX_CAUSAL_LINKS = 16;
    public const MAX_REF_ID_LENGTH = 256;
    public const MAX_REF_VERSION_LENGTH = 64;
    public const MAX_TRACE_STATE_BYTES = 512;
    public const MAX_TRACE_STATE_MEMBERS = 32;
    public const MAX_PROPAGATION_CAUSAL_LINKS = 8;
    public const MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8;
    public const MAX_ID_LENGTH = 128;
}
