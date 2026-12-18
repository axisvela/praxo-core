from __future__ import annotations

import re

REGEX_PROFILE = "praxo-re2-portable-v1"
MAX_REPEAT = 1000
MAX_DEPTH = 32
MAX_OVERLAPPING_QUANTIFIERS = 3

_SHORTHAND = {
    "d": ("[0-9]", "0-9"),
    "D": ("[^0-9]", None),
    "w": ("[0-9A-Za-z_]", "0-9A-Za-z_"),
    "W": ("[^0-9A-Za-z_]", None),
    "s": ("[\\t\\n\\f\\r ]", "\\t\\n\\f\\r "),
    "S": ("[^\\t\\n\\f\\r ]", None),
}

_SIMPLE_ESCAPES = {"n": "\\n", "r": "\\r", "t": "\\t", "f": "\\f"}
_CLASS_PUNCTUATION = set("[]\\^-")
_OUTSIDE_PUNCTUATION = set(".[]{}()*+?^$|\\")
_ASCII_WORD = frozenset(
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
)
_ASCII_SPACE = frozenset("\t\n\f\r ")


class _CharSet:
    def __init__(self, bits: bytearray | None = None, non_ascii: bool = False) -> None:
        self.bits = bits if bits is not None else bytearray(256)
        self.non_ascii = non_ascii

    def copy(self) -> "_CharSet":
        return _CharSet(bytearray(self.bits), self.non_ascii)


def _empty_set() -> _CharSet:
    return _CharSet()


def _single_set(char: str) -> _CharSet:
    bits = bytearray(256)
    code = ord(char)
    if code < 256:
        bits[code] = 1
        return _CharSet(bits, False)
    return _CharSet(bits, True)


def _predicate_set(chars: frozenset[str], negated: bool = False) -> _CharSet:
    bits = bytearray(256)
    for char in chars:
        bits[ord(char)] = 1
    if negated:
        bits = bytearray(0 if bit else 1 for bit in bits)
    return _CharSet(bits, negated)


def _dot_set() -> _CharSet:
    bits = bytearray([1]) * 256
    bits[10] = 0
    return _CharSet(bits, True)


def _union(target: _CharSet, source: _CharSet) -> None:
    bits = target.bits
    other = source.bits
    for index in range(256):
        if other[index]:
            bits[index] = 1
    target.non_ascii = target.non_ascii or source.non_ascii


def _overlaps(left: _CharSet, right: _CharSet) -> bool:
    if left.non_ascii and right.non_ascii:
        return True
    a, b = left.bits, right.bits
    return any(a[index] and b[index] for index in range(256))


def _is_empty(charset: _CharSet) -> bool:
    return not charset.non_ascii and not any(charset.bits)


class _Atom:
    def __init__(
        self,
        charset: _CharSet,
        *,
        first: _CharSet | None = None,
        nullable: bool = False,
        has_variable: bool = False,
        inner_overlap: bool = False,
        ambiguous: bool = False,
        active: tuple[_CharSet, int] | None = None,
        group: bool = False,
    ) -> None:
        self.charset = charset
        self.first = first if first is not None else charset
        self.nullable = nullable
        self.has_variable = has_variable
        self.inner_overlap = inner_overlap
        self.ambiguous = ambiguous
        self.active = active
        self.group = group


class _Group:
    def __init__(self) -> None:
        self.first = _empty_set()
        self.branch_first = _empty_set()
        self.all_chars = _empty_set()
        self.nullable = True
        self.any_nullable = False
        self.has_alternation = False
        self.ambiguous = False
        self.has_variable = False
        self.inner_overlap = False
        self.active = _empty_set()
        self.overlap_count = 0

    def end_branch(self) -> None:
        if self.nullable:
            self.any_nullable = True
        _union(self.first, self.branch_first)

    def _note_branch_first(self, chars: _CharSet) -> None:
        if self.nullable:
            if self.has_alternation and _overlaps(self.first, chars):
                self.ambiguous = True
            _union(self.branch_first, chars)

    def add_unquantified(self, atom: _Atom) -> None:
        self._note_branch_first(atom.first)
        _union(self.all_chars, atom.charset)
        self.has_variable = self.has_variable or atom.has_variable
        if atom.active is not None:
            atom_active, atom_count = atom.active
            if not atom.nullable and not _overlaps(self.active, atom.first):
                self.active = atom_active.copy()
                self.overlap_count = atom_count
            elif _overlaps(self.active, atom_active):
                _union(self.active, atom_active)
                self.overlap_count = max(self.overlap_count, atom_count)
            elif not _is_empty(atom_active):
                self.active = atom_active.copy()
                self.overlap_count = atom_count
            if self.overlap_count > MAX_OVERLAPPING_QUANTIFIERS:
                raise ValueError("excessive overlapping variable quantifiers")
        self.nullable = atom.nullable

    def add_variable(self, atom: _Atom) -> None:
        if atom.group:
            if atom.nullable:
                raise ValueError("quantified group can match empty")
            if atom.has_variable and atom.inner_overlap:
                raise ValueError(
                    "nested overlapping variable quantifiers are unsupported"
                )
            if atom.ambiguous:
                raise ValueError("ambiguous quantified alternation is unsupported")
        chars = atom.first if atom.group and atom.has_variable else atom.charset
        self._note_branch_first(chars)
        _union(self.all_chars, atom.charset)
        self.has_variable = True
        self.inner_overlap = self.inner_overlap or _overlaps(
            self.branch_first, chars
        )
        if atom.group and atom.has_variable and not _overlaps(self.active, chars):
            self.active, self.overlap_count = _empty_set(), 0
        if _overlaps(self.active, chars):
            _union(self.active, chars)
            self.overlap_count += 1
        else:
            self.active = chars.copy()
            self.overlap_count = 1
        if self.overlap_count > MAX_OVERLAPPING_QUANTIFIERS:
            raise ValueError("excessive overlapping variable quantifiers")
        self.nullable = False

    def finish(self) -> _Atom:
        self.end_branch()
        return _Atom(
            self.all_chars,
            first=self.first,
            nullable=self.any_nullable,
            has_variable=self.has_variable,
            inner_overlap=self.inner_overlap,
            ambiguous=self.ambiguous,
            active=(self.active, self.overlap_count),
            group=True,
        )


def _is_empty(charset: _CharSet) -> bool:
    return not charset.non_ascii and not any(charset.bits)


def compile_pattern(pattern: str) -> re.Pattern[str]:
    try:
        return re.compile(_translate(pattern), re.ASCII)
    except re.error as exc:
        raise ValueError(str(exc)) from exc


def _translate(pattern: str) -> str:
    out: list[str] = []
    index = 0
    stack = [_Group()]
    last_atom: _Atom | None = None
    length = len(pattern)

    def flush_atom() -> None:
        nonlocal last_atom
        if last_atom is not None:
            stack[-1].add_unquantified(last_atom)
            last_atom = None

    while index < length:
        char = pattern[index]
        if char == "\\":
            flush_atom()
            token, chars, index = _escape(pattern, index, in_class=False)
            out.append(token)
            last_atom = _Atom(chars, nullable=token in (r"\b", r"\B"))
        elif char == "[":
            flush_atom()
            token, chars, index = _char_class(pattern, index)
            out.append(token)
            last_atom = _Atom(chars)
        elif char == "(":
            flush_atom()
            if len(stack) >= MAX_DEPTH:
                raise ValueError(f"group nesting exceeds {MAX_DEPTH}")
            if pattern.startswith("(?:", index):
                out.append("(?:")
                index += 3
            elif index + 1 < length and pattern[index + 1] == "?":
                raise ValueError("unsupported regex syntax: '(?' construct")
            else:
                out.append("(")
                index += 1
            stack.append(_Group())
        elif char == ")":
            if len(stack) == 1:
                raise ValueError("unbalanced ')'")
            flush_atom()
            finished = stack.pop().finish()
            out.append(")")
            index += 1
            last_atom = finished
        elif char == "|":
            flush_atom()
            group = stack[-1]
            group.end_branch()
            group.has_alternation = True
            if group.nullable:
                group.ambiguous = True
            group.branch_first = _empty_set()
            group.nullable = True
            group.active, group.overlap_count = _empty_set(), 0
            index += 1
        elif char in "*+?":
            if last_atom is None:
                raise ValueError("quantifier has no target")
            out.append(char)
            index += 1
            if index < length and pattern[index] == "?":
                out.append("?")
                index += 1
            elif index < length and pattern[index] == "+":
                raise ValueError("possessive quantifiers are unsupported")
            if char == "?":
                last_atom.nullable = True
                stack[-1].add_unquantified(last_atom)
            else:
                stack[-1].add_variable(last_atom)
            last_atom = None
        elif char == "{":
            if last_atom is None:
                raise ValueError("quantifier has no target")
            quantifier, index, minimum, maximum = _quantifier(pattern, index)
            out.append(quantifier)
            if index < length and pattern[index] == "?":
                out.append("?")
                index += 1
            elif index < length and pattern[index] == "+":
                raise ValueError("possessive quantifiers are unsupported")
            if maximum is not None and maximum <= 1:
                if minimum == 0:
                    last_atom.nullable = True
                stack[-1].add_unquantified(last_atom)
            else:
                stack[-1].add_variable(last_atom)
            last_atom = None
        elif char == "^":
            flush_atom()
            out.append(r"\A")
            index += 1
        elif char == "$":
            flush_atom()
            out.append(r"\Z")
            index += 1
        elif char == ".":
            flush_atom()
            out.append(".")
            index += 1
            last_atom = _Atom(_dot_set())
        elif char == "]":
            raise ValueError("unmatched ']'")
        else:
            flush_atom()
            out.append(char)
            index += 1
            last_atom = _Atom(_single_set(char))
    flush_atom()
    if len(stack) != 1:
        raise ValueError("unbalanced '('")
    return "".join(out)


def _quantifier(pattern: str, index: int) -> tuple[str, int, int, int | None]:
    end = index + 1
    length = len(pattern)
    start_digits = end
    while end < length and pattern[end] in "0123456789":
        end += 1
    if end == start_digits:
        raise ValueError("invalid '{' quantifier")
    minimum = int(pattern[start_digits:end])
    maximum: int | None = minimum
    if end < length and pattern[end] == ",":
        end += 1
        start_max = end
        while end < length and pattern[end] in "0123456789":
            end += 1
        maximum = int(pattern[start_max:end]) if end > start_max else None
    if end >= length or pattern[end] != "}":
        raise ValueError("unterminated '{' quantifier")
    if minimum > MAX_REPEAT or (maximum is not None and maximum > MAX_REPEAT):
        raise ValueError(f"repeat count exceeds {MAX_REPEAT}")
    if maximum is not None and maximum < minimum:
        raise ValueError("invalid repeat range")
    return pattern[index : end + 1], end + 1, minimum, maximum


def _escape(
    pattern: str, index: int, in_class: bool
) -> tuple[str, _CharSet, int]:
    if index + 1 >= len(pattern):
        raise ValueError("trailing backslash")
    char = pattern[index + 1]
    if char in _SHORTHAND:
        outside, inside = _SHORTHAND[char]
        negated = char.isupper()
        base = _ASCII_SPACE if char.lower() == "s" else (
            _ASCII_WORD if char.lower() == "w" else frozenset("0123456789")
        )
        if in_class:
            if inside is None:
                raise ValueError(
                    f"unsupported negated shorthand '\\{char}' inside character class"
                )
            return inside, _predicate_set(base), index + 2
        return outside, _predicate_set(base, negated), index + 2
    if char in "bB":
        if in_class:
            raise ValueError("unsupported word boundary inside character class")
        return "\\" + char, _empty_set(), index + 2
    if char in _SIMPLE_ESCAPES:
        escaped = {"n": "\n", "r": "\r", "t": "\t", "f": "\f"}[char]
        return _SIMPLE_ESCAPES[char], _single_set(escaped), index + 2
    if char == "x":
        digits = pattern[index + 2 : index + 4]
        if len(digits) != 2 or any(c not in "0123456789abcdefABCDEF" for c in digits):
            raise ValueError("invalid hex escape")
        return "\\x" + digits, _single_set(chr(int(digits, 16))), index + 4
    if char.isalnum() or char == "_":
        raise ValueError(f"unsupported regex escape '\\{char}'")
    if in_class:
        if char in _CLASS_PUNCTUATION:
            return "\\" + char, _single_set(char), index + 2
        return char, _single_set(char), index + 2
    if char in _OUTSIDE_PUNCTUATION:
        return "\\" + char, _single_set(char), index + 2
    return char, _single_set(char), index + 2


def _class_escape_set(
    pattern: str, index: int
) -> tuple[_CharSet, int]:
    token, charset, next_index = _escape(pattern, index, in_class=True)
    if token in ("\\b", "\\B"):
        raise ValueError("unsupported word boundary inside character class")
    return charset, next_index


def _char_class(pattern: str, index: int) -> tuple[str, _CharSet, int]:
    out = ["["]
    cursor = index + 1
    length = len(pattern)
    negated = cursor < length and pattern[cursor] == "^"
    if negated:
        out.append("^")
        cursor += 1
    content = False
    accumulated = _CharSet()
    previous: _CharSet | None = None
    while cursor < length:
        char = pattern[cursor]
        if char == "]":
            if not content:
                raise ValueError("empty character class or unescaped ']'")
            out.append("]")
            if negated:
                accumulated = _CharSet(
                    bytearray(0 if bit else 1 for bit in accumulated.bits),
                    True,
                )
            return "".join(out), accumulated, cursor + 1
        if (
            char == "-"
            and previous is not None
            and cursor + 1 < length
            and pattern[cursor + 1] != "]"
        ):
            next_char = pattern[cursor + 1]
            if next_char == "\\":
                high_token, high_set, next_cursor = _escape(
                    pattern, cursor + 1, in_class=True
                )
                high_chars = [i for i, bit in enumerate(high_set.bits) if bit]
                if len(high_chars) != 1 or high_set.non_ascii:
                    raise ValueError("unsupported character class range")
                high = high_chars[0]
                cursor = next_cursor
            else:
                high_token = next_char
                high = ord(next_char)
                cursor += 2
            low_chars = [i for i, bit in enumerate(previous.bits) if bit]
            if len(low_chars) != 1 or previous.non_ascii:
                raise ValueError("unsupported character class range")
            low = low_chars[0]
            if high < low:
                raise ValueError("invalid character class range")
            out.append("-")
            out.append(high_token)
            for code in range(low, high + 1):
                accumulated.bits[code] = 1
            previous = None
            content = True
            continue
        if char == "\\":
            charset, cursor = _class_escape_set(pattern, cursor)
        elif char == "[":
            out.append("\\[")
            charset = _single_set("[")
            cursor += 1
        else:
            out.append(char)
            charset = _single_set(char)
            cursor += 1
        _union(accumulated, charset)
        previous = charset
        content = True
    raise ValueError("unterminated character class")
