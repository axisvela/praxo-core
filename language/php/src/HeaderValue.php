<?php

declare(strict_types=1);

namespace Praxo\Internal;

use Praxo\Core\PraxoException;

final class HeaderValue
{
    public static function require(string $name, string $value, string $code = 'MODEL_CONFIG'): void
    {
        if (preg_match("/^[!#$%&'*+\\-.^_`|~0-9A-Za-z]+$/D", $name) !== 1
            || strpbrk($value, "\r\n\0") !== false) {
            throw new PraxoException($code, 'http: invalid request header');
        }
    }
}
