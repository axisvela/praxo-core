<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigException extends \RuntimeException
{
    public readonly array $diagnostics;
    public readonly ?AssemblyReport $report;

    public function __construct(array $diagnostics, ?AssemblyReport $report = null, ?\Throwable $previous = null)
    {
        $this->diagnostics = array_values($diagnostics);
        $this->report = $report;
        $summary = implode(', ', array_map(
            static fn (array $item): string => ($item['stage'] ?? '') . '/' . ($item['code'] ?? ''),
            $this->diagnostics,
        ));
        parent::__construct($summary !== '' ? $summary : 'configuration rejected', 0, $previous);
    }
}
