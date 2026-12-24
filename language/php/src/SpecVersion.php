<?php

declare(strict_types=1);

namespace Praxo\Core;

const SPEC_VERSION = '0.4.0';

final class SpecVersion
{
    public const VERSION = '0.4.0';

    public static function current(): string
    {
        return SPEC_VERSION;
    }
}
