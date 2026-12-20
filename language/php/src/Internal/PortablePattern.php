<?php

declare(strict_types=1);

namespace Praxo\Internal;

final class PortablePattern
{
    public const PROFILE = 'praxo-re2-portable-v1';

    public static function matches(string $pattern, string $data): bool
    {
        $translated = (new PortablePatternParser($pattern))->parse();
        $source = '~' . str_replace('~', '\\~', $translated === '' ? '(?:)' : $translated) . '~u';
        $matched = @preg_match($source, $data);
        if ($matched === false) {
            throw new \InvalidArgumentException('invalid pattern');
        }
        return $matched === 1;
    }
}
