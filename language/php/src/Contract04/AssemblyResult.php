<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Agent;

final class AssemblyResult
{
    public function __construct(
        public readonly ?Agent $agent,
        public readonly AssemblyReport $report,
        public readonly array $diagnostics,
    ) {
    }

    public function isSuccess(): bool
    {
        return $this->agent !== null && $this->diagnostics === [];
    }

    public function agent(): Agent
    {
        return $this->agent ?? throw new ConfigException($this->diagnostics, $this->report);
    }

    public function release(?float $timeout = null): array
    {
        return $this->report->release($timeout);
    }
}
