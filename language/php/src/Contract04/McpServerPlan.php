<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class McpServerPlan
{
    public function __construct(
        public readonly McpServerBinding $binding,
        public readonly mixed $open = null,
    ) {
    }
}
