<?php

declare(strict_types=1);

namespace Praxo\Conformance;

const CONTRACT_VERSION = '0.3.0';

function contractVectors(string $root): string
{
    $spec = $root . '/spec';
    $text = @file_get_contents($spec . '/contract-versions.json');
    if ($text === false) {
        throw new \RuntimeException('missing contract catalog');
    }
    $catalog = json_decode($text, true, 512, JSON_THROW_ON_ERROR);
    if (($catalog['schema'] ?? null) !== 1 || !is_array($catalog['versions'] ?? null)) {
        throw new \RuntimeException('invalid contract catalog');
    }
    $active = @file_get_contents($spec . '/SPEC_VERSION');
    $selected = array_keys(array_filter($catalog['versions'],
        static fn ($entry): bool => is_array($entry) && ($entry['status'] ?? null) === 'active'));
    if ($active === false || $selected !== [trim($active)]) {
        throw new \RuntimeException('contract catalog does not match SPEC_VERSION');
    }
    $entry = $catalog['versions'][CONTRACT_VERSION] ?? [];
    if (!in_array($entry['status'] ?? null, ['active', 'supported'], true)) {
        throw new \RuntimeException('SDK contract is not active or supported');
    }
    $directory = $entry['vectors'] ?? null;
    if (!is_string($directory) || $directory === '') {
        throw new \RuntimeException('missing contract vector directory');
    }
    $vectors = realpath($spec . '/' . $directory);
    $base = realpath($spec);
    if ($vectors === false || $base === false || !is_dir($vectors)
        || ($vectors !== $base && !str_starts_with($vectors, $base . DIRECTORY_SEPARATOR))) {
        throw new \RuntimeException('invalid contract vector directory');
    }
    return $vectors;
}
