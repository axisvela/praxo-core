<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class StrictJsonException extends \RuntimeException
{
    public function __construct(public readonly string $errorCode, string $message)
    {
        parent::__construct($message);
    }
}
