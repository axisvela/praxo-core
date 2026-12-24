<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ExtensionPlan
{
    public function __construct(
        public readonly string $id,
        public readonly string $version = '1.0.0',
        public readonly string $digest = '',
    ) {
    }
}
