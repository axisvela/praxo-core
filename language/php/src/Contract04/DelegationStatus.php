<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationStatus
{
    public const QUEUED = 'queued';
    public const RUNNING = 'running';
    public const COMPLETED = 'completed';
    public const FAILED = 'failed';
    public const CANCELLED = 'cancelled';
}
