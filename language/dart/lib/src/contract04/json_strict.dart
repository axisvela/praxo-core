import 'dart:convert';

/// Parse-stage error raised by strict JSON parsing.
class Contract04JsonException implements Exception {
  /// Stable diagnostic code.
  final String code;

  /// Human-readable parse message without input values.
  final String message;

  /// Creates a Contract04JsonException instance.
  const Contract04JsonException(this.code, this.message);

  @override
  String toString() => 'Contract04JsonException($code): $message';
}

/// Strict UTF-8 JSON parser for portable configuration and delegation inputs.
class Contract04Json {
  Contract04Json._();

  /// Maximum accepted input byte length (1 MiB).
  static const int maxInputBytes = 1 << 20;

  /// Maximum JSON container nesting depth.
  static const int maxDepth = 128;

  /// Parses a UTF-8 byte sequence that must contain one JSON object.
  static Map<String, dynamic> parseDocumentBytes(List<int> bytes) {
    final value = parseAnyBytes(bytes);
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const Contract04JsonException(
        'CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object');
  }

  /// Parses a JSON string that must contain one JSON object.
  static Map<String, dynamic> parseDocument(String text) =>
      parseDocumentBytes(utf8.encode(text));

  /// Parses one strict JSON value from UTF-8 bytes.
  static dynamic parseAnyBytes(List<int> bytes) {
    if (bytes.length > maxInputBytes) {
      throw const Contract04JsonException(
          'CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit');
    }
    try {
      utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      throw const Contract04JsonException(
          'CONFIG_JSON_INVALID_UTF8', 'input is not valid UTF-8');
    }
    final parser = _StrictJsonByteParser(bytes);
    return parser.parseRoot();
  }

  /// Parses one strict JSON value from a Dart string.
  static dynamic parseAny(String text) => parseAnyBytes(utf8.encode(text));
}

/// Deep-copies a JSON-compatible value.
dynamic contract04DeepCopy(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key.toString(): contract04DeepCopy(entry.value),
    };
  }
  if (value is List) {
    return <dynamic>[for (final item in value) contract04DeepCopy(item)];
  }
  return value;
}

/// JSON structural equality where numbers compare by numeric value.
bool contract04JsonEquals(dynamic left, dynamic right) {
  if (left == null || right == null) return left == right;
  if (left is bool || right is bool) {
    return left is bool && right is bool && left == right;
  }
  if (left is num && right is num) return left == right;
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!contract04JsonEquals(left[index], right[index])) return false;
    }
    return true;
  }
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key)) return false;
      if (!contract04JsonEquals(left[key], right[key])) return false;
    }
    return true;
  }
  return left == right;
}

/// Applies a recursive object patch into [target] in place.
void contract04DeepUpdate(Map<String, dynamic> target, Map patch) {
  for (final entry in patch.entries) {
    final key = entry.key.toString();
    final value = entry.value;
    final existing = target[key];
    if (value is Map && existing is Map<String, dynamic>) {
      contract04DeepUpdate(existing, value);
    } else {
      target[key] = contract04DeepCopy(value);
    }
  }
}

class _StrictJsonByteParser {
  static const int _maxDepth = Contract04Json.maxDepth;

  final List<int> _bytes;
  int _pos = 0;

  _StrictJsonByteParser(List<int> bytes) : _bytes = List<int>.of(bytes);

  Never _invalid([String message = 'configuration is not valid JSON']) {
    throw Contract04JsonException('CONFIG_JSON_INVALID', message);
  }

  bool _isSpace(int byte) =>
      byte == 32 || byte == 9 || byte == 10 || byte == 13;

  void _skipSpace() {
    while (_pos < _bytes.length && _isSpace(_bytes[_pos])) {
      _pos++;
    }
  }

  dynamic parseRoot() {
    _skipSpace();
    final value = _parseValue(0);
    _skipSpace();
    if (_pos != _bytes.length) {
      throw const Contract04JsonException(
          'CONFIG_JSON_TRAILING', 'trailing data after JSON value');
    }
    return value;
  }

  dynamic _parseValue(int depth) {
    if (depth > _maxDepth) {
      _invalid('maximum nesting depth exceeded');
    }
    _skipSpace();
    if (_pos >= _bytes.length) _invalid('unexpected end of input');
    final byte = _bytes[_pos];
    if (byte == 123) return _parseObject(depth + 1);
    if (byte == 91) return _parseArray(depth + 1);
    if (byte == 34) return _parseString();
    if (byte == 116) return _parseLiteral('true', true);
    if (byte == 102) return _parseLiteral('false', false);
    if (byte == 110) return _parseLiteral('null', null);
    if (byte == 45 || (byte >= 48 && byte <= 57)) return _parseNumber();
    _invalid('unexpected character in JSON input');
  }

  dynamic _parseLiteral(String literal, dynamic value) {
    final codes = ascii.encode(literal);
    if (_pos + codes.length > _bytes.length) {
      _invalid('invalid literal');
    }
    for (var index = 0; index < codes.length; index++) {
      if (_bytes[_pos + index] != codes[index]) _invalid('invalid literal');
    }
    _pos += codes.length;
    return value;
  }

  Map<String, dynamic> _parseObject(int depth) {
    _pos++;
    final out = <String, dynamic>{};
    _skipSpace();
    if (_pos < _bytes.length && _bytes[_pos] == 125) {
      _pos++;
      return out;
    }
    while (true) {
      _skipSpace();
      if (_pos >= _bytes.length || _bytes[_pos] != 34) {
        _invalid('object key must be a string');
      }
      final key = _parseString();
      if (out.containsKey(key)) {
        throw const Contract04JsonException(
            'CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key');
      }
      _skipSpace();
      if (_pos >= _bytes.length || _bytes[_pos] != 58) {
        _invalid('expected colon after object key');
      }
      _pos++;
      out[key] = _parseValue(depth);
      _skipSpace();
      if (_pos >= _bytes.length) _invalid('unterminated object');
      final separator = _bytes[_pos++];
      if (separator == 125) return out;
      if (separator != 44) _invalid('expected comma or object end');
    }
  }

  List<dynamic> _parseArray(int depth) {
    _pos++;
    final out = <dynamic>[];
    _skipSpace();
    if (_pos < _bytes.length && _bytes[_pos] == 93) {
      _pos++;
      return out;
    }
    while (true) {
      out.add(_parseValue(depth));
      _skipSpace();
      if (_pos >= _bytes.length) _invalid('unterminated array');
      final separator = _bytes[_pos++];
      if (separator == 93) return out;
      if (separator != 44) _invalid('expected comma or array end');
    }
  }

  int _hex4() {
    if (_pos + 4 > _bytes.length) _invalid('invalid unicode escape');
    var value = 0;
    for (var index = 0; index < 4; index++) {
      final byte = _bytes[_pos++];
      int digit;
      if (byte >= 48 && byte <= 57) {
        digit = byte - 48;
      } else if (byte >= 65 && byte <= 70) {
        digit = byte - 65 + 10;
      } else if (byte >= 97 && byte <= 102) {
        digit = byte - 97 + 10;
      } else {
        _invalid('invalid unicode escape');
      }
      value = value * 16 + digit;
    }
    return value;
  }

  String _parseString() {
    _pos++;
    final buffer = StringBuffer();
    final segment = <int>[];

    void flushSegment() {
      if (segment.isEmpty) return;
      try {
        buffer.write(utf8.decode(segment, allowMalformed: false));
      } on FormatException {
        _invalid('invalid UTF-8 in string');
      }
      segment.clear();
    }

    while (_pos < _bytes.length) {
      final byte = _bytes[_pos++];
      if (byte == 34) {
        flushSegment();
        return buffer.toString();
      }
      if (byte == 92) {
        flushSegment();
        if (_pos >= _bytes.length) _invalid('unterminated escape');
        final escape = _bytes[_pos++];
        switch (escape) {
          case 34:
            buffer.write('"');
          case 92:
            buffer.write('\\');
          case 47:
            buffer.write('/');
          case 98:
            buffer.write('\b');
          case 102:
            buffer.write('\f');
          case 110:
            buffer.write('\n');
          case 114:
            buffer.write('\r');
          case 116:
            buffer.write('\t');
          case 117:
            var code = _hex4();
            if (code >= 0xD800 && code <= 0xDBFF) {
              if (_pos + 2 > _bytes.length ||
                  _bytes[_pos] != 92 ||
                  _bytes[_pos + 1] != 117) {
                _invalid('unpaired surrogate');
              }
              _pos += 2;
              final low = _hex4();
              if (low < 0xDC00 || low > 0xDFFF) _invalid('unpaired surrogate');
              code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
              _invalid('unpaired surrogate');
            }
            buffer.writeCharCode(code);
          default:
            _invalid('invalid escape sequence');
        }
        continue;
      }
      if (byte < 0x20) _invalid('unescaped control character');
      segment.add(byte);
    }
    _invalid('unterminated string');
  }

  bool _isDigit(int byte) => byte >= 48 && byte <= 57;

  dynamic _parseNumber() {
    final start = _pos;
    if (_bytes[_pos] == 45) _pos++;
    if (_pos >= _bytes.length) _invalid('invalid number');
    if (_bytes[_pos] == 48) {
      _pos++;
    } else if (_bytes[_pos] >= 49 && _bytes[_pos] <= 57) {
      _pos++;
      while (_pos < _bytes.length && _isDigit(_bytes[_pos])) {
        _pos++;
      }
    } else {
      _invalid('invalid number');
    }
    var isFloat = false;
    if (_pos < _bytes.length && _bytes[_pos] == 46) {
      isFloat = true;
      _pos++;
      if (_pos >= _bytes.length || !_isDigit(_bytes[_pos])) {
        _invalid('invalid fraction');
      }
      while (_pos < _bytes.length && _isDigit(_bytes[_pos])) {
        _pos++;
      }
    }
    if (_pos < _bytes.length && (_bytes[_pos] == 101 || _bytes[_pos] == 69)) {
      isFloat = true;
      _pos++;
      if (_pos < _bytes.length && (_bytes[_pos] == 43 || _bytes[_pos] == 45)) {
        _pos++;
      }
      if (_pos >= _bytes.length || !_isDigit(_bytes[_pos])) {
        _invalid('invalid exponent');
      }
      while (_pos < _bytes.length && _isDigit(_bytes[_pos])) {
        _pos++;
      }
    }
    final token = ascii.decode(_bytes.sublist(start, _pos));
    if (!isFloat) {
      final integer = int.tryParse(token);
      if (integer == null ||
          integer < -9007199254740991 ||
          integer > 9007199254740991) {
        _invalid('integer exceeds exact JSON range');
      }
      return integer;
    }
    final value = double.tryParse(token);
    if (value == null || !value.isFinite) {
      _invalid('non-finite number is not allowed');
    }
    return value;
  }
}
