<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationException extends \RuntimeException
{
    public function __construct(
        public readonly string $reason,
        string $message = '',
        ?\Throwable $previous = null,
    ) {
        parent::__construct($message !== '' ? $message : $reason, 0, $previous);
    }
}
