<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class StrictJson
{
    public const MAX_BYTES = 1048576;
    private const MAX_DEPTH = 256;

    private string $text = '';
    private int $pos = 0;
    private int $len = 0;

    public static function decode(string $json): mixed
    {
        if (strlen($json) > self::MAX_BYTES) {
            throw new StrictJsonException('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit');
        }
        if (preg_match('//u', $json) !== 1) {
            throw new StrictJsonException('CONFIG_JSON_INVALID_UTF8', 'input is not valid UTF-8');
        }
        $parser = new self();
        $parser->text = $json;
        $parser->len = strlen($json);
        $parser->skipWhitespace();
        if ($parser->pos >= $parser->len) {
            $parser->fail('CONFIG_JSON_INVALID', 'configuration is not valid JSON');
        }
        $value = $parser->parseValue(1);
        $parser->skipWhitespace();
        if ($parser->pos < $parser->len) {
            throw new StrictJsonException('CONFIG_JSON_TRAILING', 'trailing data after the JSON value');
        }
        return $value;
    }

    public static function decodeObject(string $json): \stdClass
    {
        $value = self::decode($json);
        if (!$value instanceof \stdClass) {
            throw new StrictJsonException('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object');
        }
        return $value;
    }

    private function skipWhitespace(): void
    {
        while ($this->pos < $this->len) {
            $c = $this->text[$this->pos];
            if ($c !== ' ' && $c !== "\t" && $c !== "\n" && $c !== "\r") {
                break;
            }
            $this->pos++;
        }
    }

    private function parseValue(int $depth): mixed
    {
        if ($depth > self::MAX_DEPTH) {
            $this->fail('CONFIG_JSON_INVALID', 'JSON nesting exceeds the parser limit');
        }
        $this->skipWhitespace();
        if ($this->pos >= $this->len) {
            $this->fail('CONFIG_JSON_INVALID', 'unexpected end of JSON input');
        }
        $c = $this->text[$this->pos];
        if ($c === '{') {
            return $this->parseObject($depth);
        }
        if ($c === '[') {
            return $this->parseArray($depth);
        }
        if ($c === '"') {
            return $this->parseString();
        }
        if ($c === 't') {
            return $this->parseLiteral('true', true);
        }
        if ($c === 'f') {
            return $this->parseLiteral('false', false);
        }
        if ($c === 'n') {
            return $this->parseLiteral('null', null);
        }
        if ($c === '-' || ($c >= '0' && $c <= '9')) {
            return $this->parseNumber();
        }
        $this->fail('CONFIG_JSON_INVALID', 'unexpected token in JSON input');
    }

    private function parseLiteral(string $literal, mixed $value): mixed
    {
        if (substr($this->text, $this->pos, strlen($literal)) !== $literal) {
            $this->fail('CONFIG_JSON_INVALID', 'invalid JSON literal');
        }
        $this->pos += strlen($literal);
        return $value;
    }

    private function parseObject(int $depth): \stdClass
    {
        $this->pos++;
        $object = new \stdClass();
        $seen = [];
        $this->skipWhitespace();
        if ($this->pos < $this->len && $this->text[$this->pos] === '}') {
            $this->pos++;
            return $object;
        }
        while (true) {
            $this->skipWhitespace();
            if ($this->pos >= $this->len || $this->text[$this->pos] !== '"') {
                $this->fail('CONFIG_JSON_INVALID', 'expected JSON object key');
            }
            $key = $this->parseString();
            $this->skipWhitespace();
            if ($this->pos >= $this->len || $this->text[$this->pos] !== ':') {
                $this->fail('CONFIG_JSON_INVALID', 'expected colon after JSON object key');
            }
            $this->pos++;
            $value = $this->parseValue($depth + 1);
            if (isset($seen[$key])) {
                $this->fail('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key');
            }
            $seen[$key] = true;
            $object->{$key} = $value;
            $this->skipWhitespace();
            if ($this->pos >= $this->len) {
                $this->fail('CONFIG_JSON_INVALID', 'unterminated JSON object');
            }
            $next = $this->text[$this->pos];
            $this->pos++;
            if ($next === '}') {
                return $object;
            }
            if ($next !== ',') {
                $this->fail('CONFIG_JSON_INVALID', 'expected comma or object end');
            }
        }
    }

    private function parseArray(int $depth): array
    {
        $this->pos++;
        $items = [];
        $this->skipWhitespace();
        if ($this->pos < $this->len && $this->text[$this->pos] === ']') {
            $this->pos++;
            return $items;
        }
        while (true) {
            $items[] = $this->parseValue($depth + 1);
            $this->skipWhitespace();
            if ($this->pos >= $this->len) {
                $this->fail('CONFIG_JSON_INVALID', 'unterminated JSON array');
            }
            $next = $this->text[$this->pos];
            $this->pos++;
            if ($next === ']') {
                return $items;
            }
            if ($next !== ',') {
                $this->fail('CONFIG_JSON_INVALID', 'expected comma or array end');
            }
        }
    }

    private function parseNumber(): int|float
    {
        if (preg_match('/\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/', $this->text, $matches, 0, $this->pos) !== 1) {
            $this->fail('CONFIG_JSON_INVALID', 'invalid JSON number');
        }
        $raw = $matches[0];
        $this->pos += strlen($raw);
        if (!str_contains($raw, '.') && !str_contains($raw, 'e') && !str_contains($raw, 'E')) {
            $intValue = filter_var($raw, FILTER_VALIDATE_INT);
            if ($intValue !== false) {
                return $intValue;
            }
        }
        $floatValue = (float) $raw;
        if (!is_finite($floatValue)) {
            $this->fail('CONFIG_JSON_INVALID', 'non-finite numbers are not allowed');
        }
        return $floatValue;
    }

    private function parseString(): string
    {
        $this->pos++;
        $out = '';
        $segmentStart = $this->pos;
        while ($this->pos < $this->len) {
            $c = $this->text[$this->pos];
            if ($c === '"') {
                $out .= substr($this->text, $segmentStart, $this->pos - $segmentStart);
                $this->pos++;
                return $out;
            }
            if (ord($c) < 0x20) {
                $this->fail('CONFIG_JSON_INVALID', 'unescaped control character in JSON string');
            }
            if ($c !== '\\') {
                $this->pos++;
                continue;
            }
            $out .= substr($this->text, $segmentStart, $this->pos - $segmentStart);
            $this->pos++;
            if ($this->pos >= $this->len) {
                $this->fail('CONFIG_JSON_INVALID', 'unterminated JSON escape');
            }
            $escape = $this->text[$this->pos];
            $this->pos++;
            switch ($escape) {
                case '"':
                    $out .= '"';
                    break;
                case '\\':
                    $out .= '\\';
                    break;
                case '/':
                    $out .= '/';
                    break;
                case 'b':
                    $out .= "\x08";
                    break;
                case 'f':
                    $out .= "\x0C";
                    break;
                case 'n':
                    $out .= "\n";
                    break;
                case 'r':
                    $out .= "\r";
                    break;
                case 't':
                    $out .= "\t";
                    break;
                case 'u':
                    $out .= $this->parseUnicodeEscape();
                    break;
                default:
                    $this->fail('CONFIG_JSON_INVALID', 'invalid JSON escape');
            }
            $segmentStart = $this->pos;
        }
        $this->fail('CONFIG_JSON_INVALID', 'unterminated JSON string');
    }

    private function parseUnicodeEscape(): string
    {
        if ($this->pos + 4 > $this->len) {
            $this->fail('CONFIG_JSON_INVALID', 'incomplete unicode escape');
        }
        $hex = substr($this->text, $this->pos, 4);
        if (preg_match('/^[0-9a-fA-F]{4}$/D', $hex) !== 1) {
            $this->fail('CONFIG_JSON_INVALID', 'invalid unicode escape');
        }
        $this->pos += 4;
        $code = hexdec($hex);
        if ($code >= 0xD800 && $code <= 0xDBFF) {
            if (substr($this->text, $this->pos, 2) !== '\\u' || $this->pos + 6 > $this->len) {
                $this->fail('CONFIG_JSON_INVALID', 'missing low surrogate');
            }
            $lowHex = substr($this->text, $this->pos + 2, 4);
            if (preg_match('/^[0-9a-fA-F]{4}$/D', $lowHex) !== 1) {
                $this->fail('CONFIG_JSON_INVALID', 'invalid low surrogate');
            }
            $low = hexdec($lowHex);
            if ($low < 0xDC00 || $low > 0xDFFF) {
                $this->fail('CONFIG_JSON_INVALID', 'invalid low surrogate');
            }
            $this->pos += 6;
            $code = 0x10000 + (($code - 0xD800) << 10) + ($low - 0xDC00);
        } elseif ($code >= 0xDC00 && $code <= 0xDFFF) {
            $this->fail('CONFIG_JSON_INVALID', 'unexpected low surrogate');
        }
        return self::utf8FromCodepoint($code);
    }

    private static function utf8FromCodepoint(int $code): string
    {
        if ($code < 0x80) {
            return chr($code);
        }
        if ($code < 0x800) {
            return chr(0xC0 | ($code >> 6)) . chr(0x80 | ($code & 0x3F));
        }
        if ($code < 0x10000) {
            return chr(0xE0 | ($code >> 12)) . chr(0x80 | (($code >> 6) & 0x3F)) . chr(0x80 | ($code & 0x3F));
        }
        return chr(0xF0 | ($code >> 18))
            . chr(0x80 | (($code >> 12) & 0x3F))
            . chr(0x80 | (($code >> 6) & 0x3F))
            . chr(0x80 | ($code & 0x3F));
    }

    private function fail(string $code, string $message): never
    {
        throw new StrictJsonException($code, $message);
    }
}
