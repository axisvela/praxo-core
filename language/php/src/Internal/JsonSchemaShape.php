<?php

declare(strict_types=1);

namespace Praxo\Internal;

final class JsonSchemaShape
{
    private const MAX_DEPTH = 64;

    public static function validate(mixed $schema): void
    {
        self::check($schema, 0);
    }

    private static function check(mixed $schema, int $depth): void
    {
        if ($schema === null) {
            return;
        }
        if ($depth > self::MAX_DEPTH) {
            throw new \InvalidArgumentException('schema nesting exceeds capacity');
        }
        if (!is_array($schema) || array_is_list($schema)) {
            throw new \InvalidArgumentException('schema must be an object');
        }
        foreach (['type', 'pattern', 'description'] as $keyword) {
            if (!array_key_exists($keyword, $schema)) {
                continue;
            }
            $value = $schema[$keyword];
            if ($value !== null && !is_string($value)) {
                throw new \InvalidArgumentException("invalid schema {$keyword}");
            }
        }
        $properties = array_key_exists('properties', $schema) ? $schema['properties'] : null;
        if ($properties !== null) {
            if (!is_array($properties) || array_is_list($properties)) {
                throw new \InvalidArgumentException('invalid schema properties');
            }
            foreach ($properties as $child) {
                if ($child === null) {
                    continue;
                }
                if (!is_array($child)) {
                    throw new \InvalidArgumentException('invalid schema property');
                }
                self::check($child, $depth + 1);
            }
        }
        $items = array_key_exists('items', $schema) ? $schema['items'] : null;
        if ($items !== null) {
            if (!is_array($items)) {
                throw new \InvalidArgumentException('invalid schema items');
            }
            self::check($items, $depth + 1);
        }
        $required = array_key_exists('required', $schema) ? $schema['required'] : null;
        if ($required !== null) {
            if (!is_array($required) || !array_is_list($required)) {
                throw new \InvalidArgumentException('invalid schema required');
            }
            foreach ($required as $name) {
                if (!is_string($name)) {
                    throw new \InvalidArgumentException('invalid schema required');
                }
            }
        }
        $enum = array_key_exists('enum', $schema) ? $schema['enum'] : null;
        if ($enum !== null && (!is_array($enum) || !array_is_list($enum))) {
            throw new \InvalidArgumentException('invalid schema enum');
        }
        foreach (['minLength', 'maxLength'] as $keyword) {
            if (!array_key_exists($keyword, $schema)) {
                continue;
            }
            $value = $schema[$keyword];
            if ($value === null) {
                continue;
            }
            $valid = is_int($value)
                || (is_float($value) && is_finite($value) && floor($value) === $value);
            if (!$valid) {
                throw new \InvalidArgumentException("invalid schema {$keyword}");
            }
        }
        foreach (['minimum', 'maximum'] as $keyword) {
            if (!array_key_exists($keyword, $schema)) {
                continue;
            }
            $value = $schema[$keyword];
            if ($value === null) {
                continue;
            }
            $valid = is_int($value) || (is_float($value) && is_finite($value));
            if (!$valid) {
                throw new \InvalidArgumentException("invalid schema {$keyword}");
            }
        }
    }
}
