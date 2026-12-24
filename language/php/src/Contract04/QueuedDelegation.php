<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\SubagentTask;

final class QueuedDelegation
{
    public bool $done = false;
    public bool $runnerEntered = false;
    public ?FiberTask $runTask = null;

    public function __construct(
        public readonly DelegationHandle $handle,
        public readonly string $prompt,
        public readonly SubagentTask $task,
    ) {
    }
}
