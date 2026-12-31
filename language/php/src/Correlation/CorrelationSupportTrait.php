<?php

declare(strict_types=1);

namespace Praxo\Core\Correlation;

trait CorrelationSupportTrait
{
    private static function profileInvalid(string $detail = ''): never
    {
        throw CorrelationException::invalid($detail);
    }

    private static function profileConflict(string $detail = ''): never
    {
        throw CorrelationException::conflict($detail);
    }

    private static function profileHasControl(string $text): bool
    {
        return preg_match('/[\x00-\x1f\x7f]/', $text) === 1;
    }

    private static function profileCharLength(string $text): int
    {
        $count = preg_match_all('/./us', $text, $matches);
        return $count === false ? strlen($text) : $count;
    }

    private static function profileIsRecord(mixed $value): bool
    {
        return is_array($value) && ($value === [] || !array_is_list($value));
    }

    private static function profileRefKey(array $ref): string
    {
        return $ref['source'] . "\0" . $ref['type'] . "\0" . $ref['id'] . "\0"
            . (array_key_exists('version', $ref) ? (string) $ref['version'] : '');
    }

    private static function profileLinkKey(array $link): string
    {
        return $link['type'] . "\0" . self::profileRefKey($link['target']);
    }

    private static function profileCanonical(mixed $value, bool $forceObject = false): string
    {
        if (is_array($value)) {
            if ($value === []) {
                return $forceObject ? '{}' : '[]';
            }
            if (array_is_list($value)) {
                $parts = [];
                foreach ($value as $item) {
                    $parts[] = self::profileCanonical($item);
                }
                return '[' . implode(',', $parts) . ']';
            }
            $copy = $value;
            ksort($copy, SORT_STRING);
            $parts = [];
            foreach ($copy as $key => $item) {
                $parts[] = json_encode((string) $key, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR)
                    . ':' . self::profileCanonical($item);
            }
            return '{' . implode(',', $parts) . '}';
        }
        if (is_string($value)) {
            return json_encode($value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
        }
        if (is_bool($value)) {
            return $value ? 'true' : 'false';
        }
        if ($value === null) {
            return 'null';
        }
        if (is_int($value) || is_float($value)) {
            return json_encode($value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
        }
        return json_encode($value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    }

    private static function profileByteLen(mixed $value, bool $forceObject = true): int
    {
        if (is_string($value)) {
            return strlen($value);
        }
        return strlen(self::profileCanonical($value, $forceObject));
    }
}
