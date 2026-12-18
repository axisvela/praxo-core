from __future__ import annotations

import re

REGEX_PROFILE = "praxo-re2-portable-v1"
MAX_REPEAT = 1000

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


def compile_pattern(pattern: str) -> re.Pattern[str]:
    try:
        return re.compile(_translate(pattern), re.ASCII)
    except re.error as exc:
        raise ValueError(str(exc)) from exc


def _translate(pattern: str) -> str:
    out: list[str] = []
    index = 0
    depth = 0
    can_quantify = False
    length = len(pattern)
    while index < length:
        char = pattern[index]
        if char == "\\":
            token, index = _escape(pattern, index, in_class=False)
            out.append(token)
            can_quantify = True
        elif char == "[":
            token, index = _char_class(pattern, index)
            out.append(token)
            can_quantify = True
        elif char == "(":
            if pattern.startswith("(?:", index):
                out.append("(?:")
                index += 3
            elif index + 1 < length and pattern[index + 1] == "?":
                raise ValueError("unsupported regex syntax: '(?' construct")
            else:
                out.append("(")
                index += 1
            depth += 1
            can_quantify = False
        elif char == ")":
            if depth == 0:
                raise ValueError("unbalanced ')'")
            depth -= 1
            out.append(")")
            index += 1
            can_quantify = True
        elif char == "|":
            out.append("|")
            index += 1
            can_quantify = False
        elif char in "*+?":
            if not can_quantify:
                raise ValueError("quantifier has no target")
            out.append(char)
            index += 1
            index = _optional_lazy(pattern, index, out)
            can_quantify = False
        elif char == "{":
            quantifier, index = _quantifier(pattern, index)
            if not can_quantify:
                raise ValueError("quantifier has no target")
            out.append(quantifier)
            index = _optional_lazy(pattern, index, out)
            can_quantify = False
        elif char == "^":
            out.append(r"\A")
            index += 1
            can_quantify = False
        elif char == "$":
            out.append(r"\Z")
            index += 1
            can_quantify = False
        elif char == ".":
            out.append(".")
            index += 1
            can_quantify = True
        elif char == "]":
            raise ValueError("unmatched ']'")
        else:
            out.append(char)
            index += 1
            can_quantify = True
    if depth != 0:
        raise ValueError("unbalanced '('")
    return "".join(out)


def _optional_lazy(pattern: str, index: int, out: list[str]) -> int:
    if index < len(pattern) and pattern[index] == "?":
        out.append("?")
        return index + 1
    if index < len(pattern) and pattern[index] == "+":
        raise ValueError("possessive quantifiers are unsupported")
    return index


def _quantifier(pattern: str, index: int) -> tuple[str, int]:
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
    return pattern[index : end + 1], end + 1


def _escape(pattern: str, index: int, in_class: bool) -> tuple[str, int]:
    if index + 1 >= len(pattern):
        raise ValueError("trailing backslash")
    char = pattern[index + 1]
    if char in _SHORTHAND:
        outside, inside = _SHORTHAND[char]
        if in_class:
            if inside is None:
                raise ValueError(
                    f"unsupported negated shorthand '\\{char}' inside character class"
                )
            return inside, index + 2
        return outside, index + 2
    if char in "bB":
        if in_class:
            raise ValueError("unsupported word boundary inside character class")
        return "\\" + char, index + 2
    if char in _SIMPLE_ESCAPES:
        return _SIMPLE_ESCAPES[char], index + 2
    if char == "x":
        digits = pattern[index + 2 : index + 4]
        if len(digits) != 2 or any(c not in "0123456789abcdefABCDEF" for c in digits):
            raise ValueError("invalid hex escape")
        return "\\x" + digits, index + 4
    if char.isalnum() or char == "_":
        raise ValueError(f"unsupported regex escape '\\{char}'")
    if in_class:
        if char in _CLASS_PUNCTUATION:
            return "\\" + char, index + 2
        return char, index + 2
    if char in _OUTSIDE_PUNCTUATION:
        return "\\" + char, index + 2
    return char, index + 2


def _char_class(pattern: str, index: int) -> tuple[str, int]:
    out = ["["]
    cursor = index + 1
    length = len(pattern)
    if cursor < length and pattern[cursor] == "^":
        out.append("^")
        cursor += 1
    content = False
    while cursor < length:
        char = pattern[cursor]
        if char == "]":
            if not content:
                raise ValueError("empty character class or unescaped ']'")
            out.append("]")
            return "".join(out), cursor + 1
        if char == "\\":
            token, cursor = _escape(pattern, cursor, in_class=True)
            out.append(token)
        elif char == "[":
            out.append("\\[")
            cursor += 1
        else:
            out.append(char)
            cursor += 1
        content = True
    raise ValueError("unterminated character class")
