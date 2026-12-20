<?php

declare(strict_types=1);

namespace Praxo\Core;

final class ExecutionFailure extends \RuntimeException implements \JsonSerializable
{
    private const BOUNDARIES = [
        'run.validate.policy' => ['AGENT_POLICY_REQUIRED', 'configuration', 'run.validate'],
        'run.validate.scope' => ['AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate'],
        'policy.authorize' => ['AGENT_POLICY_FAILED', 'governance', 'policy.authorize'],
        'model.generate' => ['AGENT_MODEL_FAILED', 'model', 'model.generate'],
        'model.stream' => ['AGENT_MODEL_FAILED', 'model', 'model.stream'],
        'model.unsupported' => ['MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream'],
        'stream.deliver' => ['STREAM_DELIVERY_FAILED', 'transport', 'stream.deliver'],
        'tool.invoke' => ['TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke'],
        'tool.result' => ['TOOL_RESULT', 'tool', 'tool.result'],
        'sink.emit' => ['SINK_DELIVERY_FAILED', 'transport', 'sink.emit'],
    ];

    private const LEGACY = [
        'AGENT_POLICY_DENIED' => ['governance', 'policy.authorize'],
        'AGENT_TOOL_NOT_ALLOWED' => ['governance', 'tool.authorize'],
        'AGENT_TOOL_NOT_SELECTED' => ['governance', 'tool.authorize'],
        'AGENT_APPROVAL_DENIED' => ['governance', 'approval.decide'],
        'AGENT_INTERRUPT_UNHANDLED' => ['configuration', 'approval.decide'],
        'AGENT_INTERRUPT_DECISION_INVALID' => ['governance', 'approval.decide'],
        'AGENT_MAX_STEPS' => ['resource', 'run.execute'],
        'AGENT_MAX_TOKENS' => ['resource', 'run.execute'],
        'AGENT_CONTEXT_BUDGET' => ['resource', 'context.prepare'],
        'AGENT_TOOL_CALL_LIMIT' => ['resource', 'tool.invoke'],
        'AGENT_CANCELLED' => ['lifecycle', 'run.execute'],
        'AGENT_DEADLINE_EXCEEDED' => ['lifecycle', 'run.execute'],
        'AGENT_INVALID_OPTIONS' => ['configuration', 'run.validate'],
        'TOOL_NOT_FOUND' => ['tool', 'tool.resolve'],
    ];

    private function __construct(
        public readonly string $praxoCode,
        public readonly string $category,
        public readonly string $operation,
        ?\Throwable $cause,
    ) {
        parent::__construct($praxoCode, 0, $cause);
    }

    public static function at(string $boundary, ?\Throwable $cause = null): \Throwable
    {
        if (!isset(self::BOUNDARIES[$boundary])) {
            throw new \InvalidArgumentException('candidate: unsupported execution boundary');
        }
        if ($cause instanceof self || $cause instanceof PraxoException) {
            return $cause;
        }
        return new self(...[...self::BOUNDARIES[$boundary], $cause]);
    }

    public function jsonSerialize(): array
    {
        return ['code' => $this->praxoCode, 'category' => $this->category, 'operation' => $this->operation];
    }

    public static function project(\Throwable $error): array
    {
        if ($error instanceof self) {
            return $error->jsonSerialize();
        }
        if ($error instanceof PraxoException && isset(self::LEGACY[$error->praxoCode])) {
            [$category, $operation] = self::LEGACY[$error->praxoCode];
            return ['code' => $error->praxoCode, 'category' => $category, 'operation' => $operation];
        }
        return ['code' => 'EXECUTION_INTERNAL', 'category' => 'internal', 'operation' => 'run.execute'];
    }

    public static function attachSecondary(\Throwable $primary, ?\Throwable $secondary): \Throwable
    {
        return ExecutionSecondaryErrors::attach($primary, $secondary);
    }

    /** @return list<\Throwable> */
    public static function secondaryErrors(\Throwable $error): array
    {
        return ExecutionSecondaryErrors::forError($error);
    }
}

final class EffectCertainty
{
    public const COMMITTED = 'committed';
    public const NO_EFFECT = 'no-effect';
    public const UNKNOWN = 'unknown';
    public const ALL = [self::COMMITTED, self::NO_EFFECT, self::UNKNOWN];
}

final class EffectEvidence
{
    public function __construct(
        public readonly bool $effectVerified = false,
        public readonly bool $preEffectVerified = false,
        public readonly bool $retrySafe = false,
    ) {
        if ($this->effectVerified && $this->preEffectVerified) {
            throw new \InvalidArgumentException('candidate: contradictory effect evidence');
        }
    }

    public function certainty(): string
    {
        if ($this->effectVerified) {
            return EffectCertainty::COMMITTED;
        }
        if ($this->preEffectVerified) {
            return EffectCertainty::NO_EFFECT;
        }
        return EffectCertainty::UNKNOWN;
    }

    public function retryAuthorized(): bool
    {
        return $this->retrySafe && $this->certainty() !== EffectCertainty::UNKNOWN;
    }
}

final class ExecutionOutcome implements \JsonSerializable
{
    public const STATE_COMPLETED = 'completed';
    public const STATE_FAILED = 'failed';
    public const STATE_CANCELLED = 'cancelled';
    public const STATES = [self::STATE_COMPLETED, self::STATE_FAILED, self::STATE_CANCELLED];

    public function __construct(
        public readonly string $executionState,
        public readonly string $reasonCode,
        public readonly string $effectCertainty,
        public readonly bool $retryAuthorized,
    ) {
        if (!in_array($executionState, self::STATES, true)) {
            throw new \InvalidArgumentException('candidate: invalid execution state');
        }
        if (!in_array($effectCertainty, EffectCertainty::ALL, true)) {
            throw new \InvalidArgumentException('candidate: invalid effect certainty');
        }
        if ($retryAuthorized && $effectCertainty === EffectCertainty::UNKNOWN) {
            throw new \InvalidArgumentException('candidate: retry requires verified effect certainty');
        }
    }

    public static function fromFailure(
        \Throwable $error,
        ?EffectEvidence $evidence = null,
        string $executionState = self::STATE_FAILED,
    ): self {
        $evidence ??= new EffectEvidence();
        $projection = ExecutionFailure::project($error);
        return new self(
            $executionState,
            $projection['code'],
            $evidence->certainty(),
            $evidence->retryAuthorized(),
        );
    }

    public static function fromSuccess(
        string $reasonCode = 'COMPLETED',
        ?EffectEvidence $evidence = null,
    ): self {
        $evidence ??= new EffectEvidence();
        return new self(
            self::STATE_COMPLETED,
            $reasonCode,
            $evidence->certainty(),
            $evidence->retryAuthorized(),
        );
    }

    public function jsonSerialize(): array
    {
        return [
            'executionState' => $this->executionState,
            'reasonCode' => $this->reasonCode,
            'effectCertainty' => $this->effectCertainty,
            'retryAuthorized' => $this->retryAuthorized,
        ];
    }
}

final class ExecutionMetricLabels
{
    public const FIELDS = ['code', 'category', 'operation'];

    public static function project(array $labels): array
    {
        $extra = array_diff(array_keys($labels), self::FIELDS);
        if ($extra !== []) {
            throw new \InvalidArgumentException(
                'candidate: unbounded metric label(s): '
                . implode(', ', array_map(static fn ($key): string => (string) $key, $extra)),
            );
        }
        $missing = array_diff(self::FIELDS, array_keys($labels));
        if ($missing !== []) {
            throw new \InvalidArgumentException(
                'candidate: missing metric label(s): ' . implode(', ', $missing),
            );
        }
        foreach (self::FIELDS as $field) {
            if (!is_string($labels[$field]) || $labels[$field] === '') {
                throw new \InvalidArgumentException('candidate: metric labels must be nonempty strings');
            }
        }
        return [
            'code' => $labels['code'],
            'category' => $labels['category'],
            'operation' => $labels['operation'],
        ];
    }

    public static function fromFailure(\Throwable $error): array
    {
        return self::project(ExecutionFailure::project($error));
    }
}
