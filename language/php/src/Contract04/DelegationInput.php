<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationInput
{
    private const RESET_FIELDS = [
        'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'parent', 'policy', 'registry',
    ];

    public static function parseLimits(string|array|\stdClass $data): DelegationLimits
    {
        if (is_string($data)) {
            $fields = get_object_vars(self::strictObject($data));
        } elseif ($data instanceof \stdClass) {
            $fields = self::withoutNullFields(get_object_vars($data));
        } else {
            $fields = self::withoutNullFields($data);
        }
        $keys = array_map('strval', array_keys($fields));
        sort($keys, SORT_STRING);
        if ($keys !== ['childRuns', 'maxDepth', 'modelCalls', 'toolCalls']) {
            throw new DelegationException('input-denied', 'limits require exactly four fields');
        }
        return new DelegationLimits(
            $fields['childRuns'],
            $fields['modelCalls'],
            $fields['toolCalls'],
            $fields['maxDepth'],
        );
    }

    public static function limitsFromRoot(string|array|\stdClass $root): DelegationLimits
    {
        if (is_string($root)) {
            $fields = get_object_vars(self::strictObject($root));
        } elseif ($root instanceof \stdClass) {
            $fields = self::withoutNullFields(get_object_vars($root));
        } else {
            $fields = self::withoutNullFields($root);
        }
        if (!array_key_exists('limits', $fields) || !array_key_exists('maxDepth', $fields)) {
            throw new DelegationException('input-denied', 'root requires limits and maxDepth');
        }
        $limits = $fields['limits'];
        if (is_string($limits)) {
            $limits = get_object_vars(self::strictObject($limits));
        } elseif ($limits instanceof \stdClass) {
            $limits = self::withoutNullFields(get_object_vars($limits));
        } elseif (is_array($limits)) {
            $limits = self::withoutNullFields($limits);
        } else {
            throw new DelegationException('input-denied', 'root limits must be an object');
        }
        $keys = array_map('strval', array_keys($limits));
        sort($keys, SORT_STRING);
        if ($keys !== ['childRuns', 'modelCalls', 'toolCalls']) {
            throw new DelegationException('input-denied', 'limits require exactly three fields');
        }
        return new DelegationLimits(
            $limits['childRuns'],
            $limits['modelCalls'],
            $limits['toolCalls'],
            $fields['maxDepth'],
        );
    }

    public static function parseLaunch(string $data): array
    {
        $object = self::strictObject($data);
        foreach (self::RESET_FIELDS as $field) {
            if (property_exists($object, $field)) {
                throw new DelegationException('reset-denied', 'attempted delegation control reset');
            }
        }
        if (count(get_object_vars($object)) !== 2
            || !property_exists($object, 'prompt')
            || !property_exists($object, 'tools')) {
            throw new DelegationException('input-denied', 'launch requires prompt and tools');
        }
        $prompt = $object->prompt;
        $tools = $object->tools;
        if (!is_string($prompt) || !is_array($tools) || !array_is_list($tools)) {
            throw new DelegationException('input-denied', 'launch prompt must be string and tools string array');
        }
        foreach ($tools as $tool) {
            if (!is_string($tool)) {
                throw new DelegationException('input-denied', 'launch tools must be strings');
            }
        }
        return ['prompt' => $prompt, 'tools' => array_values($tools)];
    }

    private static function strictObject(string $data): \stdClass
    {
        try {
            $value = StrictJson::decode($data);
        } catch (StrictJsonException $error) {
            throw new DelegationException('input-denied', $error->getMessage(), $error);
        }
        if (!$value instanceof \stdClass) {
            throw new DelegationException('input-denied', 'expected JSON object');
        }
        self::withoutNullFields(get_object_vars($value));
        return $value;
    }

    private static function withoutNullFields(array $fields): array
    {
        foreach ($fields as $value) {
            if ($value === null) {
                throw new DelegationException('input-denied', 'expected JSON object without null values');
            }
        }
        return $fields;
    }
}
