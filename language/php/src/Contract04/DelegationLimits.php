<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationLimits
{
    public const MAX_INTEGER = 2147483647;

    public readonly int $childRuns;
    public readonly int $modelCalls;
    public readonly int $toolCalls;
    public readonly int $maxDepth;

    public function __construct(mixed $childRuns, mixed $modelCalls, mixed $toolCalls, mixed $maxDepth)
    {
        foreach ([$childRuns, $modelCalls, $toolCalls, $maxDepth] as $value) {
            if (!is_int($value) || $value < 0 || $value > self::MAX_INTEGER) {
                throw new DelegationException('input-denied', 'limits require explicit portable integers');
            }
        }
        $this->childRuns = $childRuns;
        $this->modelCalls = $modelCalls;
        $this->toolCalls = $toolCalls;
        $this->maxDepth = $maxDepth;
    }

    public function limitFor(string $unit): int
    {
        return match ($unit) {
            'childRuns' => $this->childRuns,
            'modelCalls' => $this->modelCalls,
            'toolCalls' => $this->toolCalls,
            default => throw new DelegationException('input-denied', 'unknown delegation budget unit'),
        };
    }

    public function toArray(): array
    {
        return [
            'childRuns' => $this->childRuns,
            'modelCalls' => $this->modelCalls,
            'toolCalls' => $this->toolCalls,
            'maxDepth' => $this->maxDepth,
        ];
    }
}
