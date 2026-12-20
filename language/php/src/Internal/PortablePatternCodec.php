<?php

declare(strict_types=1);

namespace Praxo\Internal;

final class PortablePatternCodec
{
    public static function decode(string $pattern): array
    {
        if ($pattern === '') {
            return [];
        }
        if (preg_match('//u', $pattern) !== 1) {
            throw new \InvalidArgumentException('invalid UTF-8 pattern');
        }
        $characters = preg_split('//u', $pattern, -1, PREG_SPLIT_NO_EMPTY);
        if ($characters === false) {
            throw new \InvalidArgumentException('invalid UTF-8 pattern');
        }
        $codes = [];
        foreach ($characters as $character) {
            $bytes = strlen($character);
            $first = ord($character[0]);
            if ($bytes === 1) {
                $codes[] = $first;
            } elseif ($bytes === 2) {
                $codes[] = (($first & 0x1F) << 6) | (ord($character[1]) & 0x3F);
            } elseif ($bytes === 3) {
                $codes[] = (($first & 0x0F) << 12)
                    | ((ord($character[1]) & 0x3F) << 6)
                    | (ord($character[2]) & 0x3F);
            } else {
                $codes[] = (($first & 0x07) << 18)
                    | ((ord($character[1]) & 0x3F) << 12)
                    | ((ord($character[2]) & 0x3F) << 6)
                    | (ord($character[3]) & 0x3F);
            }
        }
        return $codes;
    }

    public static function utf8(int $code): string
    {
        if ($code < 0x80) {
            return chr($code);
        }
        if ($code < 0x800) {
            return chr(0xC0 | ($code >> 6))
                . chr(0x80 | ($code & 0x3F));
        }
        if ($code < 0x10000) {
            return chr(0xE0 | ($code >> 12))
                . chr(0x80 | (($code >> 6) & 0x3F))
                . chr(0x80 | ($code & 0x3F));
        }
        return chr(0xF0 | ($code >> 18))
            . chr(0x80 | (($code >> 12) & 0x3F))
            . chr(0x80 | (($code >> 6) & 0x3F))
            . chr(0x80 | ($code & 0x3F));
    }

    public static function isAsciiDigit(int $code): bool
    {
        return $code >= 48 && $code <= 57;
    }

    public static function hexValue(int $code): int
    {
        if ($code >= 48 && $code <= 57) {
            return $code - 48;
        }
        if ($code >= 97 && $code <= 102) {
            return $code - 97 + 10;
        }
        if ($code >= 65 && $code <= 70) {
            return $code - 65 + 10;
        }
        return -1;
    }
}
