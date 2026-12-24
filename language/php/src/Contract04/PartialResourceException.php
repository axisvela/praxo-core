<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class PartialResourceException extends \RuntimeException
{
    public function __construct(public readonly mixed $resource, ?\Throwable $previous = null)
    {
        parent::__construct('candidate resource preparation failed', 0, $previous);
    }
}
