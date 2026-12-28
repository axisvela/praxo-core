<?php

declare(strict_types=1);

namespace Praxo\Core;

final class ExecutionCorrelation
{
    private static ?self $main = null;
    private static ?\WeakMap $fibers = null;

    private function __construct(
        public readonly string $runId,
        public readonly string $rootRunId,
        public readonly string $parentRunId,
        public readonly string $sessionId,
    ) {
    }

    public static function current(): ?self
    {
        $fiber = \Fiber::getCurrent();
        if ($fiber === null) {
            return self::$main;
        }
        return self::$fibers !== null ? (self::$fibers[$fiber] ?? null) : null;
    }

    private static function enter(string $runId, string $sessionId): callable
    {
        $parent = self::current();
        $rootRunId = $parent !== null && $parent->rootRunId !== ''
            ? $parent->rootRunId
            : ($parent !== null ? $parent->runId : $runId);
        $correlation = new self(
            $runId,
            $rootRunId,
            $parent !== null ? $parent->runId : '',
            $sessionId,
        );
        $fiber = \Fiber::getCurrent();
        if ($fiber === null) {
            $previous = self::$main;
            self::$main = $correlation;
            return static function () use ($previous): void {
                self::$main = $previous;
            };
        }
        self::$fibers ??= new \WeakMap();
        $previous = self::$fibers[$fiber] ?? null;
        self::$fibers[$fiber] = $correlation;
        return static function () use ($fiber, $previous): void {
            if ($previous === null) {
                unset(self::$fibers[$fiber]);
                return;
            }
            self::$fibers[$fiber] = $previous;
        };
    }
}
