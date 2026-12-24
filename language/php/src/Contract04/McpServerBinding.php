<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class McpServerBinding
{
    public function __construct(
        public readonly string $id,
        public readonly string $binding,
        public readonly array $capabilities = [],
        public readonly mixed $value = null,
    ) {
    }

    public function isAbsent(): bool
    {
        return $this->id === ''
            && $this->binding === ''
            && $this->capabilities === []
            && $this->value === null;
    }
}
