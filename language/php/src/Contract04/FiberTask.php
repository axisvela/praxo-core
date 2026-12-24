<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class FiberTask
{
    public \Fiber $fiber;
    public bool $started = false;
    public bool $done = false;
    public mixed $value = null;
    public ?\Throwable $error = null;
    public float $completedAt = 0.0;
}
