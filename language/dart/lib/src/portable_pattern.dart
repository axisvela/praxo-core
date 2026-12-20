import 'portable_char_set.dart';

const _maxRepeat = 1000;
const _maxDepth = 32;
const _classPunctuation = '[]\\^-';
const _outsidePunctuation = '.[]{}()*+?^\$|\\';

class _Translation {
  final String text;
  final int next;
  final PortableCharSet charset;
  final int? single;
  final bool boundary;
  final bool negateBoundary;

  const _Translation(
    this.text,
    this.next,
    this.charset, {
    this.single,
    this.boundary = false,
    this.negateBoundary = false,
  });
}

class _Quantifier {
  final String text;
  final int next;
  final int minimum;
  final int? maximum;

  const _Quantifier(this.text, this.next, this.minimum, this.maximum);
}

bool _isAsciiDigit(int cp) => cp >= 48 && cp <= 57;

bool _isEscapeAlnum(int cp) {
  if (cp < 128) {
    return _isAsciiDigit(cp) ||
        (cp >= 65 && cp <= 90) ||
        (cp >= 97 && cp <= 122);
  }
  return (cp >= 0x00C0 && cp <= 0x02FF) ||
      (cp >= 0x0370 && cp <= 0x1FFF) ||
      (cp >= 0x2C00 && cp <= 0x2FFF) ||
      (cp >= 0x3040 && cp <= 0x30FF) ||
      (cp >= 0x3400 && cp <= 0x9FFF) ||
      (cp >= 0xAC00 && cp <= 0xD7AF) ||
      (cp >= 0xF900 && cp <= 0xFAFF) ||
      (cp >= 0x20000 && cp <= 0x2FA1F);
}

bool _containsCode(String text, int cp) => text.runes.contains(cp);

int _hexValue(int cp) {
  if (cp >= 48 && cp <= 57) return cp - 48;
  if (cp >= 97 && cp <= 102) return cp - 97 + 10;
  if (cp >= 65 && cp <= 70) return cp - 65 + 10;
  return -1;
}

RegExp compilePortablePattern(String pattern) {
  return RegExp(_translatePortablePattern(pattern), unicode: true);
}

bool portablePatternMatches(String pattern, String text) {
  return compilePortablePattern(pattern).hasMatch(text);
}

String _translatePortablePattern(String pattern) {
  final chars = pattern.runes.toList();
  final out = StringBuffer();
  final stack = <PortableGroupState>[PortableGroupState()];
  PortableAtomInfo? lastAtom;
  var index = 0;

  void appendCode(int cp) {
    out.write(String.fromCharCode(cp));
  }

  void flushAtom() {
    final atom = lastAtom;
    if (atom != null) {
      stack.last.addUnquantified(atom);
      lastAtom = null;
    }
  }

  _Translation translateEscape(int start, bool inClass) {
    if (start + 1 >= chars.length) {
      throw const FormatException('trailing backslash');
    }
    final next = chars[start + 1];
    switch (next) {
      case 0x64:
        return _Translation(
          inClass ? '0-9' : '[0-9]',
          start + 2,
          PortableCharSet.predicate('0123456789'),
        );
      case 0x44:
        if (inClass) {
          throw const FormatException(
              'unsupported negated shorthand inside class');
        }
        return _Translation(
          '[^0-9]',
          start + 2,
          PortableCharSet.predicate('0123456789', true),
        );
      case 0x77:
        return _Translation(
          inClass ? 'A-Za-z0-9_' : '[A-Za-z0-9_]',
          start + 2,
          PortableCharSet.predicate(
              '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_'),
        );
      case 0x57:
        if (inClass) {
          throw const FormatException(
              'unsupported negated shorthand inside class');
        }
        return _Translation(
          '[^A-Za-z0-9_]',
          start + 2,
          PortableCharSet.predicate(
              '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_',
              true),
        );
      case 0x73:
        return _Translation(
          inClass ? ' \\t\\n\\f\\r' : '[ \\t\\n\\f\\r]',
          start + 2,
          PortableCharSet.predicate(' \t\n\u000C\r'),
        );
      case 0x53:
        if (inClass) {
          throw const FormatException(
              'unsupported negated shorthand inside class');
        }
        return _Translation(
          '[^ \\t\\n\\f\\r]',
          start + 2,
          PortableCharSet.predicate(' \t\n\u000C\r', true),
        );
      case 0x62:
      case 0x42:
        if (inClass) {
          throw const FormatException(
              'word boundary inside class unsupported');
        }
        return _Translation(
          next == 0x62 ? r'\b' : r'\B',
          start + 2,
          PortableCharSet.empty(),
          boundary: true,
        );
      case 0x6E:
        return _Translation(
          r'\n',
          start + 2,
          PortableCharSet.single(10),
          single: 10,
        );
      case 0x72:
        return _Translation(
          r'\r',
          start + 2,
          PortableCharSet.single(13),
          single: 13,
        );
      case 0x74:
        return _Translation(
          r'\t',
          start + 2,
          PortableCharSet.single(9),
          single: 9,
        );
      case 0x66:
        return _Translation(
          r'\f',
          start + 2,
          PortableCharSet.single(12),
          single: 12,
        );
      case 0x78:
        if (start + 4 > chars.length) {
          throw const FormatException('invalid hex escape');
        }
        final high = _hexValue(chars[start + 2]);
        final low = _hexValue(chars[start + 3]);
        if (high < 0 || low < 0) {
          throw const FormatException('invalid hex escape');
        }
        final value = (high << 4) | low;
        return _Translation(
          '\\x' +
              String.fromCharCode(chars[start + 2]) +
              String.fromCharCode(chars[start + 3]),
          start + 4,
          PortableCharSet.single(value),
          single: value,
        );
      default:
        if (_isEscapeAlnum(next) || next == 0x5F) {
          throw const FormatException('unsupported regex escape');
        }
        final text = String.fromCharCode(next);
        if (inClass) {
          if (_containsCode(_classPunctuation, next)) {
            return _Translation(
              '\\$text',
              start + 2,
              PortableCharSet.single(next),
              single: next,
            );
          }
          return _Translation(
            text,
            start + 2,
            PortableCharSet.single(next),
            single: next,
          );
        }
        if (_containsCode(_outsidePunctuation, next)) {
          return _Translation(
            '\\$text',
            start + 2,
            PortableCharSet.single(next),
            single: next,
          );
        }
        return _Translation(
          text,
          start + 2,
          PortableCharSet.single(next),
          single: next,
        );
    }
  }

  _Translation translateClass(int start) {
    final outClass = StringBuffer('[');
    var cursor = start + 1;
    final negated = cursor < chars.length && chars[cursor] == 0x5E;
    if (negated) {
      outClass.write('^');
      cursor += 1;
    }
    var content = false;
    final accumulated = PortableCharSet.empty();
    _Translation? previous;
    while (cursor < chars.length) {
      final ch = chars[cursor];
      if (ch == 0x5D) {
        if (!content) {
          throw const FormatException('empty character class');
        }
        outClass.write(']');
        if (negated) accumulated.negate();
        return _Translation(
          outClass.toString(),
          cursor + 1,
          accumulated,
        );
      }
      if (ch == 0x2D &&
          previous != null &&
          cursor + 1 < chars.length &&
          chars[cursor + 1] != 0x5D) {
        final nextCh = chars[cursor + 1];
        int high;
        String highText;
        if (nextCh == 0x5C) {
          final escaped = translateEscape(cursor + 1, true);
          final escapedSingle = escaped.single;
          if (escapedSingle == null) {
            throw const FormatException('unsupported character class range');
          }
          high = escapedSingle;
          highText = escaped.text;
          cursor = escaped.next;
        } else {
          high = nextCh;
          highText = String.fromCharCode(nextCh);
          cursor += 2;
        }
        final low = previous.single;
        if (low == null) {
          throw const FormatException('unsupported character class range');
        }
        if (high < low) {
          throw const FormatException('invalid character class range');
        }
        outClass.write('-$highText');
        accumulated.addRange(low, high);
        previous = null;
        content = true;
        continue;
      }
      _Translation atom;
      if (ch == 0x5C) {
        atom = translateEscape(cursor, true);
        cursor = atom.next;
      } else if (ch == 0x5B) {
        atom = _Translation(
          r'\[',
          cursor + 1,
          PortableCharSet.single(0x5B),
          single: 0x5B,
        );
        cursor += 1;
      } else {
        final text = String.fromCharCode(ch);
        atom = _Translation(
          text,
          cursor + 1,
          PortableCharSet.single(ch),
          single: ch,
        );
        cursor += 1;
      }
      outClass.write(atom.text);
      accumulated.union(atom.charset);
      previous = atom;
      content = true;
    }
    throw const FormatException('unterminated character class');
  }

  _Quantifier translateQuantifier(int start) {
    var cursor = start + 1;
    final startMin = cursor;
    while (cursor < chars.length && _isAsciiDigit(chars[cursor])) {
      cursor += 1;
    }
    if (cursor == startMin) {
      throw const FormatException("invalid '{' quantifier");
    }
    var minimum = 0;
    for (var pos = startMin; pos < cursor; pos++) {
      minimum = minimum * 10 + (chars[pos] - 48);
      if (minimum > _maxRepeat) minimum = _maxRepeat + 1;
    }
    int? maximum = minimum;
    if (cursor < chars.length && chars[cursor] == 0x2C) {
      cursor += 1;
      final startMax = cursor;
      while (cursor < chars.length && _isAsciiDigit(chars[cursor])) {
        cursor += 1;
      }
      if (cursor > startMax) {
        var value = 0;
        for (var pos = startMax; pos < cursor; pos++) {
          value = value * 10 + (chars[pos] - 48);
          if (value > _maxRepeat) value = _maxRepeat + 1;
        }
        maximum = value;
      } else {
        maximum = null;
      }
    }
    if (cursor >= chars.length || chars[cursor] != 0x7D) {
      throw const FormatException("unterminated '{' quantifier");
    }
    if (minimum > _maxRepeat ||
        (maximum != null && maximum > _maxRepeat)) {
      throw const FormatException('repeat count exceeds 1000');
    }
    if (maximum != null && maximum < minimum) {
      throw const FormatException('invalid repeat range');
    }
    final raw = String.fromCharCodes(chars.sublist(start, cursor + 1));
    return _Quantifier(raw, cursor + 1, minimum, maximum);
  }

  String consumeLazy(int start) {
    if (start < chars.length && chars[start] == 0x3F) {
      return '?';
    }
    if (start < chars.length && chars[start] == 0x2B) {
      throw const FormatException('possessive quantifiers are unsupported');
    }
    return '';
  }

  int consumeLazyIndex(int start) {
    if (start < chars.length && chars[start] == 0x3F) return start + 1;
    if (start < chars.length && chars[start] == 0x2B) {
      throw const FormatException('possessive quantifiers are unsupported');
    }
    return start;
  }

  while (index < chars.length) {
    final ch = chars[index];
    if (ch == 0x5C) {
      flushAtom();
      final escaped = translateEscape(index, false);
      out.write(escaped.text);
      index = escaped.next;
      lastAtom = PortableAtomInfo(
        escaped.charset,
        nullable: escaped.boundary,
      );
    } else if (ch == 0x5B) {
      flushAtom();
      final translated = translateClass(index);
      out.write(translated.text);
      index = translated.next;
      lastAtom = PortableAtomInfo(translated.charset);
    } else if (ch == 0x28) {
      flushAtom();
      if (stack.length >= _maxDepth) {
        throw const FormatException('group nesting exceeds 32');
      }
      if (index + 2 < chars.length &&
          chars[index + 1] == 0x3F &&
          chars[index + 2] == 0x3A) {
        out.write('(?:');
        index += 3;
      } else if (index + 1 < chars.length && chars[index + 1] == 0x3F) {
        throw const FormatException("unsupported regex syntax: '(?' construct");
      } else {
        out.write('(');
        index += 1;
      }
      stack.add(PortableGroupState());
    } else if (ch == 0x29) {
      if (stack.length == 1) {
        throw const FormatException("unbalanced ')'");
      }
      flushAtom();
      final finished = stack.removeLast().finish();
      out.write(')');
      index += 1;
      lastAtom = finished;
    } else if (ch == 0x7C) {
      flushAtom();
      final group = stack.last;
      group.endBranch();
      group.hasAlternation = true;
      if (group.nullable) group.ambiguous = true;
      group.branchFirst = PortableCharSet.empty();
      group.nullable = true;
      group.active = PortableCharSet.empty();
      group.overlapCount = 0;
      out.write('|');
      index += 1;
    } else if (ch == 0x2A || ch == 0x2B || ch == 0x3F) {
      if (lastAtom == null) {
        throw const FormatException('quantifier has no target');
      }
      out.write(String.fromCharCode(ch));
      index += 1;
      final suffix = consumeLazy(index);
      out.write(suffix);
      index = consumeLazyIndex(index);
      final atom = lastAtom!;
      lastAtom = null;
      if (ch == 0x3F) {
        stack.last.addUnquantified(atom.copyWith(nullable: true));
      } else {
        stack.last.addVariable(atom);
      }
    } else if (ch == 0x7B) {
      if (lastAtom == null) {
        throw const FormatException('quantifier has no target');
      }
      final quantifier = translateQuantifier(index);
      out.write(quantifier.text);
      index = quantifier.next;
      final suffix = consumeLazy(index);
      out.write(suffix);
      index = consumeLazyIndex(index);
      final atom = lastAtom!;
      lastAtom = null;
      final maximum = quantifier.maximum;
      if (maximum != null && maximum <= 1) {
        if (quantifier.minimum == 0) {
          stack.last.addUnquantified(atom.copyWith(nullable: true));
        } else {
          stack.last.addUnquantified(atom);
        }
      } else {
        stack.last.addVariable(atom);
      }
    } else if (ch == 0x5E) {
      flushAtom();
      out.write('^');
      index += 1;
    } else if (ch == 0x24) {
      flushAtom();
      out.write(r'(?![\s\S])');
      index += 1;
    } else if (ch == 0x2E) {
      flushAtom();
      out.write(r'[^\n]');
      index += 1;
      lastAtom = PortableAtomInfo(PortableCharSet.dot());
    } else if (ch == 0x5D) {
      throw const FormatException("unmatched ']'");
    } else {
      flushAtom();
      appendCode(ch);
      index += 1;
      lastAtom = PortableAtomInfo(PortableCharSet.single(ch));
    }
  }
  flushAtom();
  if (stack.length != 1) {
    throw const FormatException("unbalanced '('");
  }
  return out.toString();
}
