<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigLifecycleOptions
{
    public function __construct(
        public readonly float $openTimeout = 5.0,
        public readonly float $cleanupTimeout = 1.0,
        public readonly mixed $cancelled = null,
    ) {
    }

    public function valid(): bool
    {
        return is_finite($this->openTimeout) && $this->openTimeout > 0.0
            && is_finite($this->cleanupTimeout) && $this->cleanupTimeout > 0.0
            && ($this->cancelled === null || is_callable($this->cancelled));
    }

    public function isCancelled(): bool
    {
        return $this->cancelled !== null && (bool) ($this->cancelled)();
    }
}
