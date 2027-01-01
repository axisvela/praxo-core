<?php

declare(strict_types=1);

namespace Praxo\Core;

final class LifecycleKinds
{
    public const RUN = 'run';
    public const POLICY = 'policy';
    public const MODEL_ACTION = 'modelAction';
    public const MODEL_ATTEMPT = 'modelAttempt';
    public const TOOL_ACTION = 'toolAction';
    public const TOOL_ATTEMPT = 'toolAttempt';
}

final class LifecyclePhases
{
    public const START = 'start';
    public const END = 'end';
}

final class LifecycleOutcomes
{
    public const COMPLETED = 'completed';
    public const POLICY_DENIED = 'policy-denied';
    public const FAILED = 'failed';
    public const CANCELLED = 'cancelled';
    public const TIMEOUT = 'timeout';
    public const UNKNOWN = 'unknown';
}

final class LifecycleModes
{
    public const LEGACY_EVENT_PROJECTION = 'legacy-event-projection';
    public const LIFECYCLE_V1 = 'lifecycle-v1';
}

final class LifecycleError
{
    public function __construct(
        public readonly string $code,
        public readonly string $category,
        public readonly string $operation,
    ) {
    }
}

final class LifecycleEvent
{
    public function __construct(
        public readonly string $kind,
        public readonly string $phase,
        public readonly string $runId = '',
        public readonly string $rootRunId = '',
        public readonly string $parentRunId = '',
        public readonly string $actionId = '',
        public readonly string $attemptId = '',
        public readonly string $sessionId = '',
        public ?float $at = null,
        public readonly string $outcome = '',
        public readonly ?LifecycleError $error = null,
    ) {
        $this->at ??= microtime(true);
    }
}

interface LifecycleObserver
{
    public function observeLifecycle(LifecycleEvent $event): void;
}

final class LifecycleClassifier
{
    private const KNOWN = [
        'AGENT_POLICY_DENIED' => ['governance', 'policy.authorize'],
        'AGENT_APPROVAL_DENIED' => ['governance', 'approval.decide'],
        'AGENT_ABORTED' => ['lifecycle', 'run.execute'],
        'AGENT_MAX_STEPS' => ['resource', 'run.execute'],
        'AGENT_MAX_TOKENS' => ['resource', 'run.execute'],
        'AGENT_CONTEXT_BUDGET' => ['resource', 'context.prepare'],
        'AGENT_MODEL_CALL_LIMIT' => ['resource', 'model.generate'],
        'AGENT_TOOL_CALL_LIMIT' => ['resource', 'tool.invoke'],
        'AGENT_TOOL_NOT_SELECTED' => ['governance', 'tool.authorize'],
        'AGENT_TOOL_NOT_ALLOWED' => ['governance', 'tool.authorize'],
        'AGENT_INTERRUPT_UNHANDLED' => ['configuration', 'approval.decide'],
        'AGENT_INTERRUPT_DECISION_INVALID' => ['governance', 'approval.decide'],
        'AGENT_STRUCTURED_OUTPUT' => ['model', 'model.generate'],
        'POLICY_ERROR' => ['governance', 'policy.authorize'],
        'AGENT_POLICY_FAILED' => ['governance', 'policy.authorize'],
        'AGENT_MODEL_FAILED' => ['model', 'model.generate'],
        'TOOL_NOT_FOUND' => ['tool', 'tool.resolve'],
        'TOOL_INVOCATION_FAILED' => ['tool', 'tool.invoke'],
        'TOOL_RESULT' => ['tool', 'tool.result'],
        'CHECKPOINT_TYPE_NOT_ALLOWED' => ['governance', 'checkpoint.decode'],
        'CHECKPOINT_ERROR' => ['lifecycle', 'checkpoint.store'],
    ];

    public static function operationForKind(string $kind): string
    {
        return match ($kind) {
            LifecycleKinds::POLICY => 'policy.authorize',
            LifecycleKinds::MODEL_ACTION, LifecycleKinds::MODEL_ATTEMPT => 'model.generate',
            LifecycleKinds::TOOL_ACTION, LifecycleKinds::TOOL_ATTEMPT => 'tool.invoke',
            default => 'run.execute',
        };
    }

    public static function codeOf(\Throwable $error): string
    {
        if ($error instanceof ExecutionFailure) {
            return $error->praxoCode;
        }
        if ($error instanceof PraxoException) {
            return $error->praxoCode;
        }
        return '';
    }

    /** @return array{code: string, category: string, operation: string} */
    public static function classify(\Throwable $error, string $kind): array
    {
        $code = self::codeOf($error);
        $operation = self::operationForKind($kind);
        if ($code !== '' && isset(self::KNOWN[$code])) {
            [$category, $knownOperation] = self::KNOWN[$code];
            return ['code' => $code, 'category' => $category, 'operation' => $knownOperation];
        }
        if ($code === 'AGENT_CANCELLED' || $code === 'AGENT_DEADLINE_EXCEEDED') {
            return ['code' => $code, 'category' => 'lifecycle', 'operation' => $operation];
        }
        if ($code !== '') {
            $projection = ExecutionFailure::project($error);
            if (($projection['code'] ?? 'EXECUTION_INTERNAL') !== 'EXECUTION_INTERNAL') {
                return $projection;
            }
        }
        return match ($operation) {
            'policy.authorize' => ['code' => 'AGENT_POLICY_FAILED', 'category' => 'governance', 'operation' => $operation],
            'model.generate' => ['code' => 'AGENT_MODEL_FAILED', 'category' => 'model', 'operation' => $operation],
            'tool.invoke' => ['code' => 'TOOL_INVOCATION_FAILED', 'category' => 'tool', 'operation' => $operation],
            default => ['code' => 'EXECUTION_INTERNAL', 'category' => 'internal', 'operation' => $operation],
        };
    }

    public static function outcome(\Throwable $error): string
    {
        $code = self::codeOf($error);
        if ($code === 'AGENT_POLICY_DENIED' || $code === 'AGENT_APPROVAL_DENIED') {
            return LifecycleOutcomes::POLICY_DENIED;
        }
        if ($code === 'AGENT_CANCELLED') {
            return LifecycleOutcomes::CANCELLED;
        }
        if ($code === 'AGENT_DEADLINE_EXCEEDED') {
            return LifecycleOutcomes::TIMEOUT;
        }
        return LifecycleOutcomes::FAILED;
    }
}
