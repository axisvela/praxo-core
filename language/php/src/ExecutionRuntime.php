<?php

declare(strict_types=1);

namespace Praxo\Core;

final class ExecutionDeadline
{
    private static ?float $deadline = null;
    private static bool $owned = false;

    public static function validate(?float $timeout): void
    {
        if ($timeout !== null && (!is_finite($timeout) || $timeout <= 0.0)) {
            throw PraxoException::deadlineExceeded();
        }
    }

    public static function run(?float $timeout, callable $callback): mixed
    {
        self::validate($timeout);
        if ($timeout === null) {
            return $callback();
        }
        $previousDeadline = self::$deadline;
        $previousOwned = self::$owned;
        self::$deadline = self::now() + $timeout;
        self::$owned = true;
        try {
            return $callback();
        } finally {
            self::$deadline = $previousDeadline;
            self::$owned = $previousOwned;
        }
    }

    public static function current(): ?float
    {
        return self::$deadline;
    }

    public static function remaining(): ?float
    {
        if (self::$deadline === null) {
            return null;
        }
        return max(0.0, self::$deadline - self::now());
    }

    public static function expired(): bool
    {
        return self::$deadline !== null && self::now() >= self::$deadline;
    }

    public static function owned(): bool
    {
        return self::$deadline !== null && self::$owned;
    }

    public static function check(): void
    {
        if (self::expired()) {
            throw PraxoException::deadlineExceeded();
        }
    }

    private static function now(): float
    {
        return hrtime(true) / 1_000_000_000;
    }
}

final class OutcomeRecord
{
    public function __construct(
        public readonly string $runId,
        public readonly string $sessionId,
        public readonly string $state,
        public readonly string $reason,
        public readonly string $effectCertainty = EffectCertainty::UNKNOWN,
        public readonly bool $retryAuthorized = false,
    ) {
    }
}

interface OutcomeLedger
{
    public function recordOutcome(OutcomeRecord $record): void;
}

final class MemoryOutcomeLedger implements OutcomeLedger
{
    /** @var array<string, OutcomeRecord> */
    private array $records = [];
    /** @var list<string> */
    private array $order = [];

    public function recordOutcome(OutcomeRecord $record): void
    {
        self::validate($record);
        if (!isset($this->records[$record->runId])) {
            $this->order[] = $record->runId;
        }
        $this->records[$record->runId] = $record;
    }

    public function loadOutcome(string $runId): ?OutcomeRecord
    {
        return $this->records[$runId] ?? null;
    }

    /** @return list<OutcomeRecord> */
    public function allRecords(): array
    {
        $records = [];
        foreach ($this->order as $runId) {
            if (isset($this->records[$runId])) {
                $records[] = $this->records[$runId];
            }
        }
        return $records;
    }

    public static function validate(OutcomeRecord $record): void
    {
        if ($record->runId === '') {
            throw new \InvalidArgumentException('execution: outcome run id required');
        }
        if (!in_array($record->state, ['succeeded', 'failed', 'cancelled'], true)) {
            throw new \InvalidArgumentException("execution: invalid state: {$record->state}");
        }
        if ($record->reason === '') {
            throw new \InvalidArgumentException('execution: reason code required');
        }
        if (!in_array($record->effectCertainty, EffectCertainty::ALL, true)) {
            throw new \InvalidArgumentException('execution: invalid effect certainty');
        }
        if ($record->retryAuthorized && $record->effectCertainty === EffectCertainty::UNKNOWN) {
            throw new \InvalidArgumentException('execution: retry requires known effect certainty');
        }
    }
}

final class ExecutionSecondaryErrors
{
    private static ?\WeakMap $errors = null;
    private static ?\WeakMap $results = null;

    public static function attach(\Throwable $primary, ?\Throwable $secondary): \Throwable
    {
        if ($secondary === null || $secondary === $primary) {
            return $primary;
        }
        self::$errors ??= new \WeakMap();
        $list = self::$errors[$primary] ?? [];
        foreach ($list as $item) {
            if ($item === $secondary) {
                return $primary;
            }
        }
        $list[] = $secondary;
        self::$errors[$primary] = $list;
        return $primary;
    }

    /** @return list<\Throwable> */
    public static function forError(\Throwable $error): array
    {
        if (self::$errors === null || !isset(self::$errors[$error])) {
            return [];
        }
        return self::$errors[$error];
    }

    public static function attachResult(object $result, ?\Throwable $secondary): object
    {
        if ($secondary === null) {
            return $result;
        }
        self::$results ??= new \WeakMap();
        $list = self::$results[$result] ?? [];
        foreach ($list as $item) {
            if ($item === $secondary) {
                return $result;
            }
        }
        $list[] = $secondary;
        self::$results[$result] = $list;
        return $result;
    }

    /** @return list<\Throwable> */
    public static function forResult(object $result): array
    {
        if (self::$results === null || !isset(self::$results[$result])) {
            return [];
        }
        return self::$results[$result];
    }
}
