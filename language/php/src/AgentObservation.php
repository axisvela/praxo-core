<?php

declare(strict_types=1);

namespace Praxo\Core;

trait AgentObservation
{
    private ?array $lifecycleRun = null;
    private array $lifecycleToolActions = [];

    private function initializeLifecycleRun(string $runId, string $sessionId): void
    {
        $this->lifecycleToolActions = [];
        $correlation = ExecutionCorrelation::current();
        $this->lifecycleRun = [
            'runId' => $runId,
            'rootRunId' => $correlation !== null && $correlation->rootRunId !== ''
                ? $correlation->rootRunId
                : $runId,
            'parentRunId' => $correlation !== null ? $correlation->parentRunId : '',
            'sessionId' => $sessionId,
            'sequence' => 0,
        ];
    }

    private function nextLifecycleAttemptId(string $actionId, string $kind): string
    {
        if ($this->lifecycleRun === null) {
            return $actionId . ':' . $kind . ':1';
        }
        $this->lifecycleRun['sequence']++;
        return $actionId . ':' . $kind . ':' . $this->lifecycleRun['sequence'];
    }

    private function prepareTool(
        ToolCall $call,
        string $runId,
        string $sessionId,
        int $step,
        int $index = 0,
    ): array {
        $actionId = $runId . ':tool:' . $step . ':' . $index;
        $this->observeLifecycle(LifecycleKinds::TOOL_ACTION, LifecyclePhases::START, $actionId);
        try {
            $entry = $this->prepareToolBody($call, $runId, $sessionId, $step, $index);
        } catch (\Throwable $error) {
            $this->observeLifecycle(LifecycleKinds::TOOL_ACTION, LifecyclePhases::END, $actionId, '', $error);
            throw $error;
        }
        if ($entry['skip']) {
            $this->observeLifecycle(
                LifecycleKinds::TOOL_ACTION, LifecyclePhases::END, $actionId, '', $entry['error'],
            );
        }
        return $entry;
    }

    private function observeLifecycle(
        string $kind,
        string $phase,
        string $actionId = '',
        string $attemptId = '',
        ?\Throwable $error = null,
    ): void {
        $observer = $this->options->lifecycle;
        if ($observer === null || $this->lifecycleRun === null) {
            return;
        }
        if ($kind === LifecycleKinds::TOOL_ACTION) {
            if ($phase === LifecyclePhases::START) {
                $this->lifecycleToolActions[$actionId] = true;
            } else {
                unset($this->lifecycleToolActions[$actionId]);
            }
        } elseif ($kind === LifecycleKinds::RUN && $phase === LifecyclePhases::END) {
            foreach (array_keys($this->lifecycleToolActions) as $pendingActionId) {
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ACTION, LifecyclePhases::END, $pendingActionId, '', $error,
                );
            }
        }
        $run = $this->lifecycleRun;
        $classified = $error !== null ? LifecycleClassifier::classify($error, $kind) : null;
        $outcome = $error !== null
            ? LifecycleClassifier::outcome($error)
            : ($phase === LifecyclePhases::END ? LifecycleOutcomes::COMPLETED : '');
        $event = new LifecycleEvent(
            kind: $kind,
            phase: $phase,
            runId: $run['runId'],
            rootRunId: $run['rootRunId'],
            parentRunId: $run['parentRunId'],
            actionId: $actionId,
            attemptId: $attemptId,
            sessionId: $run['sessionId'],
            at: microtime(true),
            outcome: $outcome,
            error: $classified === null ? null : new LifecycleError(
                $classified['code'],
                $classified['category'],
                $classified['operation'],
            ),
        );
        try {
            if ($observer instanceof LifecycleObserver) {
                $observer->observeLifecycle($event);
            } elseif (is_callable($observer)) {
                $observer($event);
            } elseif (is_object($observer) && method_exists($observer, 'observeLifecycle')) {
                $observer->observeLifecycle($event);
            }
        } catch (\Throwable) {
        }
    }
}
