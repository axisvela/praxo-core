<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigCandidateBindings
{
    public function __construct(
        public readonly ConfigBindings $base,
        public readonly mixed $mcpPlanner = null,
        public readonly mixed $extensionInstaller = null,
    ) {
        if ($mcpPlanner !== null && !is_callable($mcpPlanner)) {
            throw new \InvalidArgumentException('mcpPlanner must be callable or null');
        }
    }
}
