<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

use Praxo\Core\PraxoException;

final class CorrelationException extends PraxoException
{
    public static function invalid(string $detail = ''): self
    {
        return new self('AGENT_CORRELATION_INVALID', $detail !== '' ? $detail : 'AGENT_CORRELATION_INVALID');
    }

    public static function conflict(string $detail = ''): self
    {
        return new self('AGENT_CORRELATION_CONFLICT', $detail !== '' ? $detail : 'AGENT_CORRELATION_CONFLICT');
    }
}
