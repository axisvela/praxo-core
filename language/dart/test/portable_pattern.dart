import '../lib/praxo_core.dart';

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

List<ValidationError> _patternErrors(String pattern, String value) {
  return validate({'type': 'string', 'pattern': pattern}, value);
}

void _assertValid(String pattern, String value) {
  _check(_patternErrors(pattern, value).isEmpty,
      'expected match: pattern=$pattern value=$value');
}

void _assertNotMatched(String pattern, String value) {
  final errors = _patternErrors(pattern, value);
  _check(errors.length == 1, 'expected mismatch: pattern=$pattern');
  _check(errors.first.message.contains('not matched'),
      'expected not matched error: ${errors.first.message}');
}

void _assertInvalidPattern(String pattern) {
  final errors = _patternErrors(pattern, 'aaaa');
  _check(errors.length == 1, 'expected invalid pattern: $pattern');
  _check(errors.first.path == r'$', 'invalid pattern path: $pattern');
  _check(errors.first.message.startsWith('invalid pattern'),
      'expected invalid pattern message: $pattern');
}

void portablePatternTests() {
  _assertValid(r'^a+$', 'aaa');
  _assertNotMatched(r'^a+$', 'b');
  _assertNotMatched(r'^a+$', 'aaa\n');
  _assertValid(r'^a$', 'a');
  _assertNotMatched(r'^a$', 'a\n');
  _assertValid(r'a$', 'ba');
  _assertNotMatched(r'a$', 'a\n');
  _assertValid(r'^a', 'ab');
  _assertNotMatched(r'^a', 'ba');

  _assertValid(r'^.$', '\u{1F600}');
  _assertNotMatched(r'^.$', '\n');
  _assertValid(r'^..$', '\u{00E9}\u{4F60}');

  _assertValid(r'^\d+$', '123');
  _assertNotMatched(r'^\d+$', '\u{0663}');
  _assertValid(r'^\w+$', 'abc_1');
  _assertNotMatched(r'^\w+$', 'caf\u{00E9}');
  _assertValid(r'^\W+$', '\u{00E9}\u{4F60}');
  _assertNotMatched(r'^\W+$', 'a');
  _assertValid(r'^\s+$', ' \t\n\u000C\r');
  _assertNotMatched(r'^\s+$', '\u{00A0}');
  _assertValid(r'^\bfoo\b$', 'foo');
  _assertNotMatched(r'^\bfoo\b$', '\u{00E9}foo');

  _assertValid('^\u{00E9}\$', '\u{00E9}');
  _assertNotMatched('^\u{00E9}\$', 'e');
  _assertValid('^[\u{00E9}]\$', '\u{00E9}');
  _assertValid('^[\u{03B1}-\u{03C9}]\$', '\u{03B2}');
  _assertValid('^[^a]\$', '\u{00E9}');
  _assertNotMatched('^[^a]\$', 'a');
  _assertValid(r'^\x41$', 'A');
  _assertValid(r'^a\.b$', 'a.b');
  _assertNotMatched(r'^a\.b$', 'axb');

  _assertValid(r'^a+?$', 'aaa');
  _assertValid(r'^a{2,3}?$', 'aa');
  _assertNotMatched(r'^a{2,3}?$', 'aaaa');
  _assertValid(r'^a{2,}$', 'aaaa');
  _assertValid(r'^a{1,1000}$', 'a' * 1000);
  _assertValid(r'^a+a+a+b$', 'aaab');

  final accepted = <(String, String)>[
    (r'^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$',
        'com.example.echo.v1'),
    (r'^[0-9]+\.[0-9]+\.[0-9]+$', '1.2.3'),
    (r'^[A-Za-z_][A-Za-z0-9_]*$', 'API_KEY_1'),
    (r'^https?://', 'https://example.com'),
    (r'^(foo|bar)+$', 'foobar'),
    (r'^(ab+c)+$', 'abbcabc'),
    (r'^[a-z]+([0-9]+)?$', 'abc123'),
    (r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
        'a.b+tag@example.com'),
    (r'^\d{4}-\d{2}-\d{2}$', '2026-12-18'),
  ];
  for (final (pattern, value) in accepted) {
    _assertValid(pattern, value);
  }

  final pathological = <String>[
    r'(a+)+$',
    r'(a*)*',
    r'(a|a)+$',
    r'(a|aa)+$',
    r'(a?)+',
    r'(\w+|\d+)+$',
    r'a+a+a+a+b',
    r'(a{2,3})+',
    '${'(' * 40}a${')' * 40}',
  ];
  for (final pattern in pathological) {
    _assertInvalidPattern(pattern);
  }
  final unsupported = <String>[
    r'a(?=b)',
    r'(?!a)',
    r'(?<=a)b',
    r'(?<!a)b',
    r'(a)\1',
    r'(?i)a',
    r'(?P<name>a)',
    r'[[:alpha:]]',
    r'a++',
    r'a*+',
    r'\q',
    r'\p{L}',
    r'\P{L}',
    r'\A',
    r'a\z',
    r'\v',
    r'\a',
    r'\x{41}',
    r'a{1001}',
    r'a**',
    r'(?:a',
    r'a)',
    r'[abc',
    r'[]',
    r'[^]',
    r'(a|',
    r'\',
    r'[\D]',
    r'[\b]',
    r'a{3,2}',
    r'a{,2}',
  ];
  for (final pattern in unsupported) {
    _assertInvalidPattern(pattern);
  }

  _check(validate({'type': 'number', 'maximum': 0}, 5).isEmpty,
      'maximum zero unset');
  _check(validate({'enum': ['a']}, 'a').isEmpty, 'bare enum match');
  _check(validate({'enum': ['a']}, 'b').length == 1, 'bare enum reject');
  _check(validate({'enum': [1]}, 1.0).isEmpty, 'numeric enum equality');
  _check(validate({'enum': [1]}, true).length == 1,
      'numeric enum boolean distinct');
  final unicodeLength = {
    'type': 'string',
    'minLength': 2,
    'maxLength': 2,
  };
  _check(validate(unicodeLength, '\u{4F60}\u{597D}').isEmpty,
      'unicode length two');
  _check(validate(unicodeLength, '\u{1F600}').length == 1,
      'unicode length emoji one code point');

  final invalidShapes = <(String, dynamic)>[
    ('list', []),
    ('type', {'type': 42}),
    ('required', {'required': true}),
    ('properties', {'properties': []}),
    ('items', {'items': false}),
    ('minimum', {'minimum': 'x'}),
    ('minimum bool', {'minimum': true}),
    ('maxLength', {'maxLength': 'x'}),
    ('minLength frac', {'minLength': 1.5}),
    ('enum', {'enum': {}}),
    ('pattern', {'pattern': 42}),
    ('nested', {
      'properties': {
        'absent': {'type': 42},
      },
    }),
  ];
  for (final (label, schema) in invalidShapes) {
    var rejected = false;
    try {
      validate(schema, null);
    } on FormatException {
      rejected = true;
    }
    _check(rejected, 'malformed schema accepted: $label');
  }
}
