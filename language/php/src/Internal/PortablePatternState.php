<?php

declare(strict_types=1);

namespace Praxo\Internal;

final class PortablePatternCharSet
{
    /** @var array<int, bool> */
    public array $bits;
    public bool $nonAscii;

    public function __construct(?array $bits = null, bool $nonAscii = false)
    {
        $this->bits = $bits ?? array_fill(0, 256, false);
        $this->nonAscii = $nonAscii;
    }

    public static function empty(): self
    {
        return new self();
    }

    public static function single(int $code): self
    {
        $set = new self();
        if ($code < 256) {
            $set->bits[$code] = true;
        } else {
            $set->nonAscii = true;
        }
        return $set;
    }

    public static function predicate(string $chars, bool $negated = false): self
    {
        $bits = array_fill(0, 256, false);
        $length = strlen($chars);
        for ($index = 0; $index < $length; $index++) {
            $bits[ord($chars[$index])] = true;
        }
        if ($negated) {
            for ($index = 0; $index < 256; $index++) {
                $bits[$index] = !$bits[$index];
            }
        }
        return new self($bits, $negated);
    }

    public static function dot(): self
    {
        $bits = array_fill(0, 256, true);
        $bits[10] = false;
        return new self($bits, true);
    }

    public function copy(): self
    {
        return new self($this->bits, $this->nonAscii);
    }

    public function union(self $other): void
    {
        for ($index = 0; $index < 256; $index++) {
            if ($other->bits[$index]) {
                $this->bits[$index] = true;
            }
        }
        $this->nonAscii = $this->nonAscii || $other->nonAscii;
    }

    public function overlaps(self $other): bool
    {
        if ($this->nonAscii && $other->nonAscii) {
            return true;
        }
        for ($index = 0; $index < 256; $index++) {
            if ($this->bits[$index] && $other->bits[$index]) {
                return true;
            }
        }
        return false;
    }

    public function isEmpty(): bool
    {
        if ($this->nonAscii) {
            return false;
        }
        for ($index = 0; $index < 256; $index++) {
            if ($this->bits[$index]) {
                return false;
            }
        }
        return true;
    }

    public function addRange(int $low, int $high): void
    {
        if ($high < $low) {
            throw new \InvalidArgumentException('invalid character class range');
        }
        if ($low < 256) {
            $end = min($high, 255);
            for ($code = $low; $code <= $end; $code++) {
                $this->bits[$code] = true;
            }
        }
        if ($high >= 256) {
            $this->nonAscii = true;
        }
    }

    public function negate(): void
    {
        for ($index = 0; $index < 256; $index++) {
            $this->bits[$index] = !$this->bits[$index];
        }
        $this->nonAscii = true;
    }
}

final class PortablePatternAtom
{
    public function __construct(
        public PortablePatternCharSet $charset,
        public ?PortablePatternCharSet $first = null,
        public bool $nullable = false,
        public bool $hasVariable = false,
        public bool $innerOverlap = false,
        public bool $ambiguous = false,
        public ?PortablePatternCharSet $active = null,
        public int $overlapCount = 0,
        public bool $group = false,
    ) {
        $this->first ??= $charset;
    }
}

final class PortablePatternGroup
{
    private const MAX_OVERLAPPING_QUANTIFIERS = 3;

    public PortablePatternCharSet $first;
    public PortablePatternCharSet $branchFirst;
    public PortablePatternCharSet $allChars;
    public bool $nullable = true;
    public bool $anyNullable = false;
    public bool $hasAlternation = false;
    public bool $ambiguous = false;
    public bool $hasVariable = false;
    public bool $innerOverlap = false;
    public PortablePatternCharSet $active;
    public int $overlapCount = 0;

    public function __construct()
    {
        $this->first = PortablePatternCharSet::empty();
        $this->branchFirst = PortablePatternCharSet::empty();
        $this->allChars = PortablePatternCharSet::empty();
        $this->active = PortablePatternCharSet::empty();
    }

    private function noteBranchFirst(PortablePatternCharSet $chars): void
    {
        if (!$this->nullable) {
            return;
        }
        if ($this->hasAlternation && $this->first->overlaps($chars)) {
            $this->ambiguous = true;
        }
        $this->branchFirst->union($chars);
    }

    public function endBranch(): void
    {
        if ($this->nullable) {
            $this->anyNullable = true;
        }
        $this->first->union($this->branchFirst);
    }

    public function addUnquantified(PortablePatternAtom $atom): void
    {
        $this->noteBranchFirst($atom->first);
        $this->allChars->union($atom->charset);
        $this->hasVariable = $this->hasVariable || $atom->hasVariable;
        if ($atom->active !== null) {
            if (!$atom->nullable && !$this->active->overlaps($atom->first)) {
                $this->active = $atom->active->copy();
                $this->overlapCount = $atom->overlapCount;
            } elseif ($this->active->overlaps($atom->active)) {
                $this->active->union($atom->active);
                $this->overlapCount = max($this->overlapCount, $atom->overlapCount);
            } elseif (!$atom->active->isEmpty()) {
                $this->active = $atom->active->copy();
                $this->overlapCount = $atom->overlapCount;
            }
            if ($this->overlapCount > self::MAX_OVERLAPPING_QUANTIFIERS) {
                throw new \InvalidArgumentException('excessive overlapping variable quantifiers');
            }
        } elseif (!$atom->nullable && !$this->active->isEmpty() && !$this->active->overlaps($atom->first)) {
            $this->active = PortablePatternCharSet::empty();
            $this->overlapCount = 0;
        }
        $this->nullable = $this->nullable && $atom->nullable;
    }

    public function addVariable(PortablePatternAtom $atom): void
    {
        if ($atom->group) {
            if ($atom->nullable) {
                throw new \InvalidArgumentException('quantified group can match empty');
            }
            if ($atom->hasVariable && $atom->innerOverlap) {
                throw new \InvalidArgumentException('nested overlapping variable quantifiers are unsupported');
            }
            if ($atom->ambiguous) {
                throw new \InvalidArgumentException('ambiguous quantified alternation is unsupported');
            }
        }
        $chars = $atom->group && $atom->hasVariable ? $atom->first : $atom->charset;
        $this->noteBranchFirst($chars);
        $this->allChars->union($atom->charset);
        $this->hasVariable = true;
        $this->innerOverlap = $this->innerOverlap || $this->branchFirst->overlaps($chars);
        if ($atom->group && $atom->hasVariable && !$this->active->overlaps($chars)) {
            $this->active = PortablePatternCharSet::empty();
            $this->overlapCount = 0;
        }
        if ($this->active->overlaps($chars)) {
            $this->active->union($chars);
            $this->overlapCount++;
        } else {
            $this->active = $chars->copy();
            $this->overlapCount = 1;
        }
        if ($this->overlapCount > self::MAX_OVERLAPPING_QUANTIFIERS) {
            throw new \InvalidArgumentException('excessive overlapping variable quantifiers');
        }
        $this->nullable = false;
    }

    public function finish(): PortablePatternAtom
    {
        $this->endBranch();
        return new PortablePatternAtom(
            $this->allChars,
            $this->first,
            $this->anyNullable,
            $this->hasVariable,
            $this->innerOverlap,
            $this->ambiguous,
            $this->active->copy(),
            $this->overlapCount,
            true,
        );
    }
}
