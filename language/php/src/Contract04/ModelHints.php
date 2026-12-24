<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ModelHints
{
    public function __construct(
        public readonly ?string $baseUrl = null,
        public readonly ?string $credentialEnv = null,
        public readonly ?int $timeoutMs = null,
    ) {
    }
}
