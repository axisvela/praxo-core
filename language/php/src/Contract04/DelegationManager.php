<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\RunResult;
use Praxo\Core\Session;
use Praxo\Core\SubagentRequest;
use Praxo\Core\SubagentResult;
use Praxo\Core\SubagentRunner;
use Praxo\Core\SubagentTask;

final class DelegationManager
{
    private DelegationHandle $rootHandle;
    private \SplQueue $queue;
    private array $tasks = [];
    private array $handles = [];
    private array $workerTasks = [];
    private int $sequence = 0;
    private bool $closed = false;

    public function __construct(
        private readonly DelegationNode $rootNode,
        private readonly int $workers = 4,
        private readonly int $capacity = 64,
        private readonly mixed $runner = null,
        private readonly mixed $beforeClaim = null,
    ) {
        if (!$rootNode->isRoot()) {
            throw new DelegationException('input-denied', 'manager root must be a root node');
        }
        if ($workers < 1 || $workers > 1024 || $capacity < 1 || $capacity > 65536) {
            throw new DelegationException('input-denied', 'invalid worker or queue capacity');
        }
        if ($runner !== null && !$runner instanceof SubagentRunner && !is_callable($runner)) {
            throw new DelegationException('input-denied', 'runner must provide run');
        }
        if ($beforeClaim !== null && !is_callable($beforeClaim)) {
            throw new DelegationException('input-denied', 'beforeClaim must be callable');
        }
        if ($rootNode->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation root is canceled');
        }
        $this->queue = new \SplQueue();
        $this->rootHandle = new DelegationHandle($this, $rootNode, 'root', new \stdClass());
    }

    public static function newRoot(
        Model $model,
        array $tools,
        array $delegable,
        array $ceiling,
        PolicyHook $policy,
        DelegationLimits $limits,
    ): DelegationNode {
        return DelegationNode::root($model, $tools, $delegable, $ceiling, $policy, $limits);
    }

    public function root(): DelegationHandle
    {
        return $this->rootHandle;
    }

    public function isClosed(): bool
    {
        return $this->closed;
    }

    public function owns(mixed $handle): bool
    {
        if (!$handle instanceof DelegationHandle || $handle->manager() !== $this) {
            return false;
        }
        if ($handle === $this->rootHandle) {
            return true;
        }
        return ($this->handles[$handle->id] ?? null) === $handle;
    }

    public function launch(
        mixed $parent,
        string $prompt,
        array $scope,
        ?PolicyHook $additionalPolicy = null,
    ): DelegationHandle {
        if (!$this->owns($parent)) {
            throw new DelegationException('parent-denied', 'unknown or foreign parent handle');
        }
        if ($this->closed) {
            throw new DelegationException('cancelled', 'manager is closed');
        }
        if ($this->queue->count() >= $this->capacity) {
            throw new DelegationException('queue-full', 'delegation queue capacity reached');
        }
        $node = $parent->node()->child($scope, $additionalPolicy);
        $id = 'child-' . (++$this->sequence);
        $handle = new DelegationHandle($this, $node, $id, new \stdClass());
        $now = gmdate('Y-m-d\TH:i:s\Z');
        $task = new SubagentTask(
            id: $id,
            parentSessionId: $parent->id,
            agentId: 'candidate',
            mode: 'isolated',
            status: DelegationStatus::QUEUED,
            output: '',
            error: '',
            createdAt: $now,
            updatedAt: $now,
        );
        $queued = new QueuedDelegation($handle, $prompt, $task);
        $this->handles[$id] = $handle;
        $this->tasks[$id] = $queued;
        $this->ensureStarted();
        $this->queue->enqueue($queued);
        return $handle;
    }

    public function launchJson(mixed $parent, string $data): DelegationHandle
    {
        $parsed = DelegationInput::parseLaunch($data);
        return $this->launch($parent, $parsed['prompt'], $parsed['tools']);
    }

    public function cancel(mixed $handle): void
    {
        if (!$this->owns($handle)) {
            throw new DelegationException('parent-denied', 'unknown parent handle');
        }
        $handle->node()->cancel();
        foreach ($this->tasks as $queued) {
            if ($queued->task->status === DelegationStatus::QUEUED && $queued->handle->node()->isCancelled()) {
                $this->finish($queued, DelegationStatus::CANCELLED);
            }
        }
        $this->compactQueue();
    }

    private function compactQueue(): void
    {
        $kept = new \SplQueue();
        while (!$this->queue->isEmpty()) {
            $queued = $this->queue->dequeue();
            if ($queued->task->status === DelegationStatus::QUEUED) {
                $kept->enqueue($queued);
            }
        }
        $this->queue = $kept;
    }

    public function wait(mixed $handle, ?float $timeout = null): SubagentTask
    {
        if (!$this->owns($handle) || $handle === $this->rootHandle) {
            throw new DelegationException('parent-denied', 'unknown or non-task handle');
        }
        $queued = $this->tasks[$handle->id];
        if (!$queued->done) {
            $done = FiberRuntime::waitFor(fn (): bool => $queued->done, $timeout ?? 10.0);
            if (!$done) {
                throw new DelegationException('input-denied', 'delegation wait timed out');
            }
        }
        return clone $queued->task;
    }

    public function close(?float $timeout = null): bool
    {
        $this->shutdown();
        return FiberRuntime::waitFor(fn (): bool => $this->workersSettled(), $timeout ?? 2.0);
    }

    private function shutdown(): void
    {
        $this->closed = true;
        $this->rootNode->cancel();
        foreach ($this->tasks as $queued) {
            if ($queued->task->status === DelegationStatus::QUEUED) {
                $this->finish($queued, DelegationStatus::CANCELLED);
            }
        }
        $this->compactQueue();
    }

    private function workersSettled(): bool
    {
        foreach ($this->workerTasks as $worker) {
            if (!$worker->done) {
                return false;
            }
        }
        return true;
    }

    private function ensureStarted(): void
    {
        if ($this->workerTasks !== []) {
            return;
        }
        for ($index = 0; $index < $this->workers; $index++) {
            $this->workerTasks[] = FiberRuntime::spawn(function (): void {
                $this->workerLoop();
            });
        }
    }

    private function workerLoop(): void
    {
        while (!$this->closed) {
            if ($this->queue->isEmpty()) {
                FiberRuntime::yieldOnce();
                continue;
            }
            $queued = $this->queue->dequeue();
            if ($this->beforeClaim !== null) {
                ($this->beforeClaim)($queued);
            }
            if ($this->closed || $queued->task->status !== DelegationStatus::QUEUED
                || $queued->handle->node()->isCancelled()) {
                $this->finish($queued, DelegationStatus::CANCELLED);
                continue;
            }
            $queued->task->status = DelegationStatus::RUNNING;
            $queued->task->updatedAt = gmdate('Y-m-d\TH:i:s\Z');
            $queued->runnerEntered = true;
            $node = $queued->handle->node();
            $queued->runTask = FiberRuntime::spawn(function () use ($queued, $node): mixed {
                if ($this->runner === null) {
                    $result = $node->run(new Session($queued->handle->id), $queued->prompt);
                    return new SubagentResult(
                        output: $result->output,
                        taskId: $queued->handle->id,
                        agentId: 'candidate',
                        usage: $result->usage,
                    );
                }
                $request = new SubagentRequest($queued->handle->id, 'candidate', $queued->prompt);
                if ($this->runner instanceof SubagentRunner) {
                    return $this->runner->run($request);
                }
                return ($this->runner)($request);
            });
            FiberRuntime::await(fn (): bool => $queued->runTask !== null && $queued->runTask->done, null);
            if ($node->isCancelled() || $this->closed) {
                $this->finish($queued, DelegationStatus::CANCELLED);
            } elseif ($queued->runTask->error !== null) {
                $this->finish($queued, DelegationStatus::FAILED, '', $queued->runTask->error->getMessage());
            } else {
                $value = $queued->runTask->value;
                $output = $value instanceof SubagentResult || $value instanceof RunResult
                    ? $value->output
                    : (is_string($value) ? $value : '');
                $this->finish($queued, DelegationStatus::COMPLETED, $output);
            }
        }
    }

    private function finish(QueuedDelegation $queued, string $status, string $output = '', string $error = ''): void
    {
        if ($queued->done) {
            return;
        }
        $queued->task->status = $status;
        $queued->task->output = $output;
        $queued->task->error = $error;
        $queued->task->updatedAt = gmdate('Y-m-d\TH:i:s\Z');
        $queued->done = true;
    }
}
