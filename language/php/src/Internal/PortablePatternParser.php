<?php

declare(strict_types=1);

namespace Praxo\Internal;

final class PortablePatternParser
{
    private const MAX_REPEAT = 1000;
    private const MAX_DEPTH = 32;
    private const WORD_BOUNDARY = '(?:(?<![0-9A-Za-z_])(?=[0-9A-Za-z_])|(?<=[0-9A-Za-z_])(?![0-9A-Za-z_]))';
    private const NON_WORD_BOUNDARY = '(?:(?<![0-9A-Za-z_])(?![0-9A-Za-z_])|(?<=[0-9A-Za-z_])(?=[0-9A-Za-z_]))';

    /** @var list<int> */
    private array $chars;
    private string $output = '';
    /** @var list<PortablePatternGroup> */
    private array $stack;
    private ?PortablePatternAtom $lastAtom = null;
    private int $index = 0;

    public function __construct(string $pattern)
    {
        $this->chars = PortablePatternCodec::decode($pattern);
        $this->stack = [new PortablePatternGroup()];
    }

    public function parse(): string
    {
        $length = count($this->chars);
        while ($this->index < $length) {
            $ch = $this->chars[$this->index];
            if ($ch === 92) {
                $this->flushAtom();
                $escaped = $this->translateEscape($this->index, false);
                $this->output .= $escaped['text'];
                $this->index = $escaped['next'];
                $this->lastAtom = new PortablePatternAtom(
                    $escaped['charset'],
                    nullable: $escaped['boundary'],
                );
            } elseif ($ch === 91) {
                $this->flushAtom();
                $translated = $this->translateClass($this->index);
                $this->output .= $translated['text'];
                $this->index = $translated['next'];
                $this->lastAtom = new PortablePatternAtom($translated['charset']);
            } elseif ($ch === 40) {
                $this->flushAtom();
                if (count($this->stack) >= self::MAX_DEPTH) {
                    throw new \InvalidArgumentException('group nesting exceeds ' . self::MAX_DEPTH);
                }
                if ($this->index + 2 < $length
                    && $this->chars[$this->index + 1] === 63
                    && $this->chars[$this->index + 2] === 58) {
                    $this->output .= '(?:';
                    $this->index += 3;
                } elseif ($this->index + 1 < $length && $this->chars[$this->index + 1] === 63) {
                    throw new \InvalidArgumentException("unsupported regex syntax: '(?' construct");
                } else {
                    $this->output .= '(';
                    $this->index++;
                }
                $this->stack[] = new PortablePatternGroup();
            } elseif ($ch === 41) {
                if (count($this->stack) === 1) {
                    throw new \InvalidArgumentException("unbalanced ')'");
                }
                $this->flushAtom();
                $group = array_pop($this->stack);
                $finished = $group->finish();
                $this->output .= ')';
                $this->index++;
                $this->lastAtom = $finished;
            } elseif ($ch === 124) {
                $this->flushAtom();
                $group = $this->stack[count($this->stack) - 1];
                $group->endBranch();
                $group->hasAlternation = true;
                if ($group->nullable) {
                    $group->ambiguous = true;
                }
                $group->branchFirst = PortablePatternCharSet::empty();
                $group->nullable = true;
                $group->active = PortablePatternCharSet::empty();
                $group->overlapCount = 0;
                $this->output .= '|';
                $this->index++;
            } elseif ($ch === 42 || $ch === 43 || $ch === 63) {
                if ($this->lastAtom === null) {
                    throw new \InvalidArgumentException('quantifier has no target');
                }
                $this->output .= chr($ch);
                $this->index++;
                $this->index = $this->consumeLazy($this->index);
                $group = $this->stack[count($this->stack) - 1];
                if ($ch === 63) {
                    $this->lastAtom->nullable = true;
                    $group->addUnquantified($this->lastAtom);
                } else {
                    $group->addVariable($this->lastAtom);
                }
                $this->lastAtom = null;
            } elseif ($ch === 123) {
                if ($this->lastAtom === null) {
                    throw new \InvalidArgumentException('quantifier has no target');
                }
                $quantifier = $this->translateQuantifier($this->index);
                $this->output .= $quantifier['text'];
                $this->index = $quantifier['next'];
                $this->index = $this->consumeLazy($this->index);
                $group = $this->stack[count($this->stack) - 1];
                if ($quantifier['maximum'] !== null && $quantifier['maximum'] <= 1) {
                    if ($quantifier['minimum'] === 0) {
                        $this->lastAtom->nullable = true;
                    }
                    $group->addUnquantified($this->lastAtom);
                } else {
                    $group->addVariable($this->lastAtom);
                }
                $this->lastAtom = null;
            } elseif ($ch === 94) {
                $this->flushAtom();
                $this->output .= '\\A';
                $this->index++;
            } elseif ($ch === 36) {
                $this->flushAtom();
                $this->output .= '\\z';
                $this->index++;
            } elseif ($ch === 46) {
                $this->flushAtom();
                $this->output .= '[^\\n]';
                $this->index++;
                $this->lastAtom = new PortablePatternAtom(PortablePatternCharSet::dot());
            } elseif ($ch === 93) {
                throw new \InvalidArgumentException("unmatched ']'");
            } else {
                $this->flushAtom();
                $this->output .= PortablePatternCodec::utf8($ch);
                $this->index++;
                $this->lastAtom = new PortablePatternAtom(PortablePatternCharSet::single($ch));
            }
        }
        $this->flushAtom();
        if (count($this->stack) !== 1) {
            throw new \InvalidArgumentException("unbalanced '('");
        }
        return $this->output;
    }

    private function flushAtom(): void
    {
        if ($this->lastAtom !== null) {
            $this->stack[count($this->stack) - 1]->addUnquantified($this->lastAtom);
            $this->lastAtom = null;
        }
    }

    private function consumeLazy(int $index): int
    {
        $length = count($this->chars);
        if ($index < $length && $this->chars[$index] === 63) {
            $this->output .= '?';
            return $index + 1;
        }
        if ($index < $length && $this->chars[$index] === 43) {
            throw new \InvalidArgumentException('possessive quantifiers are unsupported');
        }
        return $index;
    }

    private function translateQuantifier(int $start): array
    {
        $length = count($this->chars);
        $cursor = $start + 1;
        $startMin = $cursor;
        while ($cursor < $length && PortablePatternCodec::isAsciiDigit($this->chars[$cursor])) {
            $cursor++;
        }
        if ($cursor === $startMin) {
            throw new \InvalidArgumentException("invalid '{' quantifier");
        }
        $minimum = $this->parseRepeat($startMin, $cursor);
        $maximum = $minimum;
        if ($cursor < $length && $this->chars[$cursor] === 44) {
            $cursor++;
            $startMax = $cursor;
            while ($cursor < $length && PortablePatternCodec::isAsciiDigit($this->chars[$cursor])) {
                $cursor++;
            }
            $maximum = $cursor > $startMax ? $this->parseRepeat($startMax, $cursor) : null;
        }
        if ($cursor >= $length || $this->chars[$cursor] !== 125) {
            throw new \InvalidArgumentException("unterminated '{' quantifier");
        }
        if ($minimum > self::MAX_REPEAT || ($maximum !== null && $maximum > self::MAX_REPEAT)) {
            throw new \InvalidArgumentException('repeat count exceeds ' . self::MAX_REPEAT);
        }
        if ($maximum !== null && $maximum < $minimum) {
            throw new \InvalidArgumentException('invalid repeat range');
        }
        $text = '';
        for ($position = $start; $position <= $cursor; $position++) {
            $text .= PortablePatternCodec::utf8($this->chars[$position]);
        }
        return [
            'text' => $text,
            'next' => $cursor + 1,
            'minimum' => $minimum,
            'maximum' => $maximum,
        ];
    }

    private function parseRepeat(int $start, int $finish): int
    {
        $value = 0;
        for ($position = $start; $position < $finish; $position++) {
            $value = $value * 10 + ($this->chars[$position] - 48);
            if ($value > self::MAX_REPEAT) {
                $value = self::MAX_REPEAT + 1;
            }
        }
        return $value;
    }

    private function translateEscape(int $index, bool $inClass): array
    {
        $length = count($this->chars);
        if ($index + 1 >= $length) {
            throw new \InvalidArgumentException('trailing backslash');
        }
        $code = $this->chars[$index + 1];
        $char = $code < 128 ? chr($code) : '';
        switch ($char) {
            case 'd':
                return $this->translation(
                    $inClass ? '0-9' : '[0-9]',
                    PortablePatternCharSet::predicate('0123456789'),
                    $index + 2,
                );
            case 'D':
                if ($inClass) {
                    throw new \InvalidArgumentException("unsupported negated shorthand '\\{$char}' inside character class");
                }
                return $this->translation(
                    '[^0-9]',
                    PortablePatternCharSet::predicate('0123456789', true),
                    $index + 2,
                );
            case 'w':
                return $this->translation(
                    $inClass ? '0-9A-Za-z_' : '[0-9A-Za-z_]',
                    PortablePatternCharSet::predicate('0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_'),
                    $index + 2,
                );
            case 'W':
                if ($inClass) {
                    throw new \InvalidArgumentException("unsupported negated shorthand '\\{$char}' inside character class");
                }
                return $this->translation(
                    '[^0-9A-Za-z_]',
                    PortablePatternCharSet::predicate(
                        '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_',
                        true,
                    ),
                    $index + 2,
                );
            case 's':
                return $this->translation(
                    $inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
                    PortablePatternCharSet::predicate(" \t\n\f\r"),
                    $index + 2,
                );
            case 'S':
                if ($inClass) {
                    throw new \InvalidArgumentException("unsupported negated shorthand '\\{$char}' inside character class");
                }
                return $this->translation(
                    "[^\\t\\n\\f\\r ]",
                    PortablePatternCharSet::predicate(" \t\n\f\r", true),
                    $index + 2,
                );
            case 'b':
            case 'B':
                if ($inClass) {
                    throw new \InvalidArgumentException('word boundary inside character class unsupported');
                }
                return $this->translation(
                    $char === 'b' ? self::WORD_BOUNDARY : self::NON_WORD_BOUNDARY,
                    PortablePatternCharSet::empty(),
                    $index + 2,
                );
            case 'n':
                return $this->singleTranslation(10, "\\n", $index + 2);
            case 'r':
                return $this->singleTranslation(13, "\\r", $index + 2);
            case 't':
                return $this->singleTranslation(9, "\\t", $index + 2);
            case 'f':
                return $this->singleTranslation(12, "\\f", $index + 2);
            case 'x':
                if ($index + 3 >= $length) {
                    throw new \InvalidArgumentException('invalid hex escape');
                }
                $high = PortablePatternCodec::hexValue($this->chars[$index + 2]);
                $low = PortablePatternCodec::hexValue($this->chars[$index + 3]);
                if ($high < 0 || $low < 0) {
                    throw new \InvalidArgumentException('invalid hex escape');
                }
                $hex = '\\x' . chr($this->chars[$index + 2]) . chr($this->chars[$index + 3]);
                return $this->singleTranslation(($high << 4) | $low, $hex, $index + 4);
            default:
                $charText = $code < 128 ? chr($code) : PortablePatternCodec::utf8($code);
                if (preg_match('/^[\p{L}\p{N}_]$/u', $charText) === 1) {
                    throw new \InvalidArgumentException("unsupported regex escape '\\{$charText}'");
                }
                if ($inClass) {
                    $text = str_contains('[]\\^-', $charText) ? '\\' . $charText : $charText;
                } else {
                    $text = str_contains('.[]{}()*+?^$|\\', $charText) ? '\\' . $charText : $charText;
                }
                return [
                    'text' => $text,
                    'charset' => PortablePatternCharSet::single($code),
                    'next' => $index + 2,
                    'single' => $code,
                    'boundary' => false,
                ];
        }
    }

    private function translateClass(int $start): array
    {
        $length = count($this->chars);
        $text = '[';
        $cursor = $start + 1;
        $negated = $cursor < $length && $this->chars[$cursor] === 94;
        if ($negated) {
            $text .= '^';
            $cursor++;
        }
        $content = false;
        $accumulated = PortablePatternCharSet::empty();
        $previous = null;
        while ($cursor < $length) {
            $ch = $this->chars[$cursor];
            if ($ch === 93) {
                if (!$content) {
                    throw new \InvalidArgumentException("empty character class or unescaped ']'");
                }
                $text .= ']';
                if ($negated) {
                    $accumulated->negate();
                }
                return ['text' => $text, 'next' => $cursor + 1, 'charset' => $accumulated];
            }
            if ($ch === 45 && $previous !== null && $cursor + 1 < $length && $this->chars[$cursor + 1] !== 93) {
                $nextCh = $this->chars[$cursor + 1];
                if ($nextCh === 92) {
                    $escaped = $this->translateEscape($cursor + 1, true);
                    if ($escaped['single'] === null) {
                        throw new \InvalidArgumentException('unsupported character class range');
                    }
                    $high = $escaped['single'];
                    $highText = $escaped['text'];
                    $cursor = $escaped['next'];
                } else {
                    $high = $nextCh;
                    $highText = PortablePatternCodec::utf8($nextCh);
                    $cursor += 2;
                }
                if ($previous['single'] === null) {
                    throw new \InvalidArgumentException('unsupported character class range');
                }
                $low = $previous['single'];
                if ($high < $low) {
                    throw new \InvalidArgumentException('invalid character class range');
                }
                $text .= '-' . $highText;
                $accumulated->addRange($low, $high);
                $previous = null;
                $content = true;
                continue;
            }
            if ($ch === 92) {
                $atom = $this->translateEscape($cursor, true);
                $cursor = $atom['next'];
            } elseif ($ch === 91) {
                $atom = [
                    'text' => '\\[',
                    'charset' => PortablePatternCharSet::single($ch),
                    'single' => $ch,
                ];
                $cursor++;
            } else {
                $literal = PortablePatternCodec::utf8($ch);
                $atom = [
                    'text' => $literal,
                    'charset' => PortablePatternCharSet::single($ch),
                    'single' => $ch,
                ];
                $cursor++;
            }
            $text .= $atom['text'];
            $accumulated->union($atom['charset']);
            $previous = $atom;
            $content = true;
        }
        throw new \InvalidArgumentException('unterminated character class');
    }

    private function translation(string $text, PortablePatternCharSet $charset, int $next): array
    {
        return [
            'text' => $text,
            'charset' => $charset,
            'next' => $next,
            'single' => null,
            'boundary' => false,
        ];
    }

    private function singleTranslation(int $code, string $text, int $next): array
    {
        return [
            'text' => $text,
            'charset' => PortablePatternCharSet::single($code),
            'next' => $next,
            'single' => $code,
            'boundary' => false,
        ];
    }
}
