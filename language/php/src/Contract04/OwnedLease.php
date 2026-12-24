<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class OwnedLease
{
    public FiberTask $openTask;
    public ?FiberTask $closeTask = null;

    private bool $releaseRequested = false;
    private mixed $closeOperation;
    private float $cleanupTimeout;
    private string $observerKey;

    public function __construct(callable $open, ?callable $close = null, float $cleanupTimeout = 1.0)
    {
        $this->closeOperation = $close;
        $this->cleanupTimeout = $cleanupTimeout;
        $this->observerKey = 'lease-' . spl_object_id($this) . '-' . bin2hex(random_bytes(4));
        $this->openTask = FiberRuntime::spawn(fn (): mixed => $open($this));
        FiberRuntime::observe($this->observerKey, function (): void {
            $this->pump();
        });
    }

    public function budget(): float
    {
        return $this->cleanupTimeout;
    }

    public function pump(): void
    {
        if (!$this->releaseRequested) {
            return;
        }
        if ($this->closeTask === null && $this->openTask->done) {
            $budget = $this->cleanupTimeout;
            $this->closeTask = FiberRuntime::spawn(function () use ($budget): void {
                $start = microtime(true);
                $this->performClose();
                if (microtime(true) - $start > $budget) {
                    throw new CleanupTimeoutException('cleanup exceeded its bounded budget');
                }
            });
        }
        if ($this->closeTask !== null && $this->closeTask->done) {
            FiberRuntime::observe($this->observerKey, null);
        }
    }

    public function requestRelease(): void
    {
        $this->releaseRequested = true;
        $this->pump();
    }

    public function isReleaseComplete(): bool
    {
        $this->pump();
        return $this->openTask->done && $this->closeTask !== null && $this->closeTask->done;
    }

    public function closeError(): ?\Throwable
    {
        return $this->closeTask?->error;
    }

    private function performClose(): void
    {
        $resource = $this->openTask->value;
        if ($resource === null) {
            return;
        }
        if ($this->closeOperation !== null) {
            ($this->closeOperation)($resource, $this);
            return;
        }
        if (is_object($resource) && is_callable([$resource, 'close'])) {
            $resource->close();
            return;
        }
        throw new \RuntimeException('owned resource has no close operation');
    }
}
