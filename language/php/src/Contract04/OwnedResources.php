<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class OwnedResources
{
    private array $leases = [];
    private bool $cleanupStarted = false;
    private ?FiberTask $cleanupTask = null;
    private float $cleanupTimeout;

    public function __construct(float $cleanupTimeout = 1.0)
    {
        $this->cleanupTimeout = $cleanupTimeout;
    }

    public function own(array $path, OwnedLease $lease): void
    {
        if ($this->cleanupStarted) {
            throw new \RuntimeException('candidate cleanup has already started');
        }
        $this->leases[] = ['path' => array_values($path), 'lease' => $lease];
    }

    public function isEmpty(): bool
    {
        return $this->leases === [];
    }

    public function release(?float $timeout = null): array
    {
        if ($this->leases === []) {
            return [];
        }
        if (!$this->cleanupStarted) {
            $this->cleanupStarted = true;
            $this->cleanupTask = FiberRuntime::spawn(fn (): array => $this->runCleanup());
        }
        $wait = $timeout ?? max(1.0, count($this->leases) * $this->cleanupTimeout + 0.5);
        $done = FiberRuntime::waitFor(fn (): bool => $this->cleanupTask !== null && $this->cleanupTask->done, $wait);
        if (!$done) {
            return [$this->cleanupDiagnostic('CONFIG_CLEANUP_INCOMPLETE', [])];
        }
        if ($this->cleanupTask->error !== null || !is_array($this->cleanupTask->value)) {
            return [$this->cleanupDiagnostic('CONFIG_CLEANUP_INCOMPLETE', [])];
        }
        return array_values($this->cleanupTask->value);
    }

    private function runCleanup(): array
    {
        $diagnostics = [];
        for ($index = count($this->leases) - 1; $index >= 0; $index--) {
            $entry = $this->leases[$index];
            $lease = $entry['lease'];
            $lease->requestRelease();
            $done = FiberRuntime::await(fn (): bool => $lease->isReleaseComplete(), $this->cleanupTimeout);
            if (!$done) {
                $diagnostics[] = $this->cleanupDiagnostic('CONFIG_CLEANUP_INCOMPLETE', $entry['path']);
                continue;
            }
            $error = $lease->closeError();
            if ($error !== null) {
                $code = $error instanceof CleanupTimeoutException
                    ? 'CONFIG_CLEANUP_INCOMPLETE'
                    : 'CONFIG_CLEANUP_FAILED';
                $diagnostics[] = $this->cleanupDiagnostic($code, $entry['path']);
            }
        }
        return $diagnostics;
    }

    private function cleanupDiagnostic(string $code, array $path): array
    {
        return ConfigValidator::diagnostic(
            'binding',
            $code,
            $path,
            'candidate resource cleanup did not complete successfully',
        );
    }
}
