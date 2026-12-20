<?php

declare(strict_types=1);

namespace Praxo\Tests;

use Praxo\Core\Json;
use Praxo\Core\JsonSchema;

function portablePatternErrors(string $pattern, string $value): array
{
    return JsonSchema::validate(['type' => 'string', 'pattern' => $pattern], $value);
}

function assertPortableValid(string $pattern, string $value): void
{
    check(portablePatternErrors($pattern, $value) === [], "expected match: {$pattern}");
}

function assertPortableNotMatched(string $pattern, string $value): void
{
    $errors = portablePatternErrors($pattern, $value);
    check(count($errors) === 1, "expected mismatch: {$pattern}");
    check(str_contains($errors[0]->message, 'not matched'), 'not matched error');
}

function assertPortableInvalid(string $pattern): void
{
    $errors = portablePatternErrors($pattern, 'aaaa');
    check(count($errors) === 1, "expected invalid pattern: {$pattern}");
    check($errors[0]->path === '$', 'invalid pattern path');
    check(str_starts_with($errors[0]->message, 'invalid pattern'), 'invalid pattern message');
}

assertPortableValid('^a+$', 'aaa');
assertPortableNotMatched('^a+$', 'b');
assertPortableNotMatched('^a+$', "aaa\n");
assertPortableValid('^a$', 'a');
assertPortableNotMatched('^a$', "a\n");
assertPortableValid('a$', 'ba');
assertPortableNotMatched('a$', "a\n");
assertPortableValid('^a', 'ab');
assertPortableNotMatched('^a', 'ba');

assertPortableValid('^.$', "\u{1F600}");
assertPortableNotMatched('^.$', "\n");
assertPortableValid('^..$', "é你");

assertPortableValid('^\\d+$', '123');
assertPortableNotMatched('^\\d+$', '٣');
assertPortableValid('^\\w+$', 'abc_1');
assertPortableNotMatched('^\\w+$', 'café');
assertPortableValid('^\\W+$', 'é你');
assertPortableNotMatched('^\\W+$', 'a');
assertPortableValid('^\\s+$', " \t\n\f\r");
assertPortableNotMatched('^\\s+$', "\u{00A0}");
assertPortableValid('^\\bfoo\\b$', 'foo');
assertPortableNotMatched('^\\bfoo\\b$', 'éfoo');
assertPortableValid('\\Bfoo\\B', 'afoob');
assertPortableNotMatched('\\Bfoo\\B', 'foo');

assertPortableValid('^é$', 'é');
assertPortableNotMatched('^é$', 'e');
assertPortableValid('^[é]$', 'é');
assertPortableValid('^[α-ω]$', 'β');
assertPortableValid('^[^a]$', 'é');
assertPortableNotMatched('^[^a]$', 'a');
assertPortableValid('^\\x41$', 'A');
assertPortableValid('^a\\.b$', 'a.b');
assertPortableNotMatched('^a\\.b$', 'axb');
assertPortableValid('^[\\s]+$', " \t");

assertPortableValid('^a+?$', 'aaa');
assertPortableValid('^a{2,3}?$', 'aa');
assertPortableNotMatched('^a{2,3}?$', 'aaaa');
assertPortableValid('^a{2,}$', 'aaaa');
assertPortableValid('^a{1,1000}$', str_repeat('a', 1000));
assertPortableValid('^a+a+a+b$', 'aaab');
assertPortableValid('^(ab?)+$', 'aab');
assertPortableValid('^(?:ab)+$', 'abab');

$accepted = [
    ['^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$', 'com.example.echo.v1'],
    ['^[0-9]+\\.[0-9]+\\.[0-9]+$', '1.2.3'],
    ['^[A-Za-z_][A-Za-z0-9_]*$', 'API_KEY_1'],
    ['^https?://', 'https://example.com'],
    ['^(foo|bar)+$', 'foobar'],
    ['^(ab+c)+$', 'abbcabc'],
    ['^[a-z]+([0-9]+)?$', 'abc123'],
    ['^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$', 'a.b+tag@example.com'],
    ['^\\d{4}-\\d{2}-\\d{2}$', '2026-12-18'],
    ['^(?:https?://)?[a-z0-9.-]+$', 'https://example.com'],
];
foreach ($accepted as [$pattern, $value]) {
    assertPortableValid($pattern, $value);
}

$pathological = [
    '(a+)+$',
    '(a*)*',
    '(a|a)+$',
    '(a|aa)+$',
    '(a?)+',
    '(\\w+|\\d+)+$',
    'a+a+a+a+b',
    '(a{2,3})+',
    str_repeat('(', 40) . 'a' . str_repeat(')', 40),
    '(a+b)+',
];
foreach ($pathological as $pattern) {
    assertPortableInvalid($pattern);
}

$unsupported = [
    'a(?=b)',
    '(?!a)',
    '(?<=a)b',
    '(?<!a)b',
    '(a)\\1',
    '(?i)a',
    '(?P<name>a)',
    '(?<name>a)',
    '[[:alpha:]]',
    'a++',
    'a*+',
    'a?+',
    'a{1}+',
    '\\q',
    '\\p{L}',
    '\\P{L}',
    '\\p{Han}',
    '\\A',
    'a\\z',
    '\\v',
    '\\a',
    '\\0',
    '\\1',
    '\\8',
    '\\x{41}',
    '\\x4',
    '\\xzz',
    'a{1001}',
    'a{1,1001}',
    'a**',
    'a??*',
    '(?:a',
    'a)',
    '[abc',
    '[]',
    '[^]',
    '(a|',
    '\\',
    '[\\D]',
    '[\\W]',
    '[\\S]',
    '[\\b]',
    '[\\B]',
    'a{3,2}',
    'a{,2}',
    'a{',
    'a{1',
    'a{1,x}',
    'a{1,2,3}',
    '*a',
    '?a',
    '+a',
    '{2}a',
    'a|*',
    '^*',
    '$+',
    'a]',
    '[a-\\d]',
    '[\\d-a]',
    '[z-a]',
    '[a-',
    'a{99999999999999999999}',
];
foreach ($unsupported as $pattern) {
    assertPortableInvalid($pattern);
}

check(JsonSchema::validate(['type' => 'number', 'maximum' => 0], 5) === [], 'maximum zero unset');
check(JsonSchema::validate(['enum' => ['a']], 'a') === [], 'bare enum match');
check(count(JsonSchema::validate(['enum' => ['a']], 'b')) === 1, 'bare enum reject');
check(JsonSchema::validate(['enum' => [1]], 1.0) === [], 'numeric enum equality');
check(count(JsonSchema::validate(['enum' => [1]], true)) === 1, 'numeric enum boolean distinct');
$unicodeLength = ['type' => 'string', 'minLength' => 2, 'maxLength' => 2];
check(JsonSchema::validate($unicodeLength, '你好') === [], 'unicode length two');
check(count(JsonSchema::validate($unicodeLength, "\u{1F600}")) === 1, 'unicode length emoji one code point');
check(JsonSchema::validate(Json::decode('{"minimum":1.5}'), 2) === [], 'fractional minimum shape');

$invalidShapes = [
    [],
    ['type' => 42],
    ['required' => true],
    ['required' => ['ok', 1]],
    ['properties' => []],
    ['properties' => ['absent' => ['type' => 42]]],
    ['items' => false],
    ['minimum' => 'x'],
    ['minimum' => true],
    ['maximum' => 'x'],
    ['maxLength' => 'x'],
    ['minLength' => 1.5],
    ['minLength' => true],
    ['enum' => 'a'],
    ['pattern' => 42],
    'schema',
];
foreach ($invalidShapes as $schema) {
    $rejected = false;
    try {
        JsonSchema::validate($schema, null);
    } catch (\InvalidArgumentException) {
        $rejected = true;
    }
    check($rejected, 'malformed schema accepted: ' . json_encode($schema));
}
