<?php

declare(strict_types=1);

namespace Praxo\Core;

final class SubagentRequest
{
    public function __construct(
        public string $parentSessionId,
        public string $agentId,
        public string $prompt,
        public array $context = [],
        public string $mode = 'isolated',
        public array $history = [],
    ) {
    }
}

final class SubagentResult
{
    public function __construct(
        public string $output = '',
        public string $taskId = '',
        public string $agentId = '',
        public mixed $usage = null,
    ) {
    }
}

final class SubagentTask
{
    public function __construct(
        public string $id,
        public string $parentSessionId,
        public string $agentId,
        public string $mode,
        public string $status,
        public string $output,
        public string $error,
        public string $createdAt,
        public string $updatedAt,
    ) {
    }
}

interface SubagentRunner
{
    public function run(SubagentRequest $request): SubagentResult;
}
