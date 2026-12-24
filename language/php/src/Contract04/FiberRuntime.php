<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class FiberRuntime
{
    private static array $tasks = [];
    private static array $observers = [];
    private static int $sequence = 0;

    public static function spawn(callable $operation): FiberTask
    {
        $task = new FiberTask();
        $task->fiber = new \Fiber(static function () use ($operation, $task): void {
            try {
                $task->value = $operation();
            } catch (\Throwable $error) {
                $task->value = $error instanceof PartialResourceException ? $error->resource : null;
                $task->error = $error;
            }
            $task->completedAt = microtime(true);
            $task->done = true;
        });
        self::$tasks[++self::$sequence] = $task;
        return $task;
    }

    public static function observe(string $key, ?callable $observer): void
    {
        if ($observer === null) {
            unset(self::$observers[$key]);
            return;
        }
        self::$observers[$key] = $observer;
    }

    public static function tick(): void
    {
        for ($pass = 0; $pass < 4; $pass++) {
            foreach (self::$observers as $observer) {
                try {
                    $observer();
                } catch (\Throwable) {
                }
            }
            foreach (array_keys(self::$tasks) as $key) {
                $task = self::$tasks[$key] ?? null;
                if ($task === null) {
                    continue;
                }
                if ($task->done || $task->fiber->isTerminated()) {
                    $task->done = true;
                    unset(self::$tasks[$key]);
                    continue;
                }
                if (!$task->started) {
                    $task->started = true;
                    $task->fiber->start();
                } elseif ($task->fiber->isSuspended()) {
                    $task->fiber->resume();
                }
            }
        }
    }

    public static function waitFor(callable $condition, ?float $timeout = null): bool
    {
        if (\Fiber::getCurrent() !== null) {
            return self::await($condition, $timeout);
        }
        $deadline = $timeout === null ? null : microtime(true) + max(0.0, $timeout);
        while (true) {
            if ($condition()) {
                return true;
            }
            self::tick();
            if ($condition()) {
                return true;
            }
            if ($deadline !== null && microtime(true) >= $deadline) {
                return false;
            }
            usleep(500);
        }
    }

    public static function await(callable $condition, ?float $timeout = null): bool
    {
        $deadline = $timeout === null ? null : microtime(true) + max(0.0, $timeout);
        while (!$condition()) {
            if ($deadline !== null && microtime(true) >= $deadline) {
                return false;
            }
            \Fiber::suspend();
        }
        return true;
    }

    public static function sleep(float $seconds): void
    {
        $until = microtime(true) + max(0.0, $seconds);
        self::await(static fn (): bool => microtime(true) >= $until);
    }

    public static function yieldOnce(): void
    {
        \Fiber::suspend();
    }
}
