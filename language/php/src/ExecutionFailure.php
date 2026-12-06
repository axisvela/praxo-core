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
}
