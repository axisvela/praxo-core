<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class McpBindingAbsentException extends \RuntimeException
{
    public function __construct(string $message = 'MCP binding absent', public readonly ?McpServerBinding $instance = null)
    {
        parent::__construct($message);
    }
}
