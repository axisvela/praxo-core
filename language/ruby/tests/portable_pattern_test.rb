require_relative '../lib/praxo'

module PortablePatternTest
  module_function

  def check(condition, message)
    raise message unless condition
  end

  def pattern_errors(pattern, value)
    Praxo::JsonSchema.validate({ 'type' => 'string', 'pattern' => pattern }, value)
  end

  def assert_valid(pattern, value)
    check(pattern_errors(pattern, value).empty?, "expected match: #{pattern}")
  end

  def assert_not_matched(pattern, value)
    errors = pattern_errors(pattern, value)
    check(errors.length == 1, "expected mismatch: #{pattern}")
    check(errors[0].message.include?('not matched'), 'not matched error')
  end

  def assert_invalid(pattern)
    errors = pattern_errors(pattern, 'aaaa')
    check(errors.length == 1, "expected invalid pattern: #{pattern}")
    check(errors[0].path == '$', 'invalid pattern path')
    check(errors[0].message.start_with?('invalid pattern'), 'invalid pattern message')
  end

  def run
    assert_valid('^a+$', 'aaa')
    assert_not_matched('^a+$', 'b')
    assert_not_matched('^a+$', "aaa\n")
    assert_valid('^a$', 'a')
    assert_not_matched('^a$', "a\n")
    assert_valid('a$', 'ba')
    assert_not_matched('a$', "a\n")
    assert_valid('^a', 'ab')
    assert_not_matched('^a', 'ba')

    assert_valid('^.$', "\u{1F600}")
    assert_not_matched('^.$', "\n")
    assert_valid('^..$', "é你")

    assert_valid('^\\d+$', '123')
    assert_not_matched('^\\d+$', '٣')
    assert_valid('^\\w+$', 'abc_1')
    assert_not_matched('^\\w+$', 'café')
    assert_valid('^\\W+$', 'é你')
    assert_not_matched('^\\W+$', 'a')
    assert_valid('^\\s+$', " \t\n\f\r")
    assert_not_matched('^\\s+$', "\u00A0")
    assert_valid('^\\bfoo\\b$', 'foo')
    assert_not_matched('^\\bfoo\\b$', 'éfoo')

    assert_valid('^é$', 'é')
    assert_not_matched('^é$', 'e')
    assert_valid('^[é]$', 'é')
    assert_valid('^[α-ω]$', 'β')
    assert_valid('^[^a]$', 'é')
    assert_not_matched('^[^a]$', 'a')
    assert_valid('^\\x41$', 'A')
    assert_valid('^a\\.b$', 'a.b')
    assert_not_matched('^a\\.b$', 'axb')

    assert_valid('^a+?$', 'aaa')
    assert_valid('^a{2,3}?$', 'aa')
    assert_not_matched('^a{2,3}?$', 'aaaa')
    assert_valid('^a{2,}$', 'aaaa')
    assert_valid('^a{1,1000}$', 'a' * 1000)
    assert_valid('^a+a+a+b$', 'aaab')

    accepted = [
      ['^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$', 'com.example.echo.v1'],
      ['^[0-9]+\\.[0-9]+\\.[0-9]+$', '1.2.3'],
      ['^[A-Za-z_][A-Za-z0-9_]*$', 'API_KEY_1'],
      ['^https?://', 'https://example.com'],
      ['^(foo|bar)+$', 'foobar'],
      ['^(ab+c)+$', 'abbcabc'],
      ['^[a-z]+([0-9]+)?$', 'abc123'],
      ['^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$', 'a.b+tag@example.com'],
      ['^\\d{4}-\\d{2}-\\d{2}$', '2026-12-18']
    ]
    accepted.each { |pattern, value| assert_valid(pattern, value) }

    pathological = [
      '(a+)+$',
      '(a*)*',
      '(a|a)+$',
      '(a|aa)+$',
      '(a?)+',
      '(\\w+|\\d+)+$',
      'a+a+a+a+b',
      '(a{2,3})+',
      "#{'(' * 40}a#{')' * 40}"
    ]
    pathological.each { |pattern| assert_invalid(pattern) }

    unsupported = [
      'a(?=b)',
      '(?!a)',
      '(?<=a)b',
      '(?<!a)b',
      '(a)\\1',
      '(?i)a',
      '(?P<name>a)',
      '[[:alpha:]]',
      'a++',
      'a*+',
      '\\q',
      '\\p{L}',
      '\\P{L}',
      '\\A',
      'a\\z',
      '\\v',
      '\\a',
      '\\x{41}',
      'a{1001}',
      'a**',
      '(?:a',
      'a)',
      '[abc',
      '[]',
      '[^]',
      '(a|',
      '\\',
      '[\\D]',
      '[\\b]',
      'a{3,2}',
      'a{,2}'
    ]
    unsupported.each { |pattern| assert_invalid(pattern) }

    check(Praxo::JsonSchema.validate({ 'type' => 'number', 'maximum' => 0 }, 5).empty?,
          'maximum zero unset')
    check(Praxo::JsonSchema.validate({ 'enum' => ['a'] }, 'a').empty?, 'bare enum match')
    check(Praxo::JsonSchema.validate({ 'enum' => ['a'] }, 'b').length == 1, 'bare enum reject')
    check(Praxo::JsonSchema.validate({ 'enum' => [1] }, 1.0).empty?, 'numeric enum equality')
    check(Praxo::JsonSchema.validate({ 'enum' => [1] }, true).length == 1,
          'numeric enum boolean distinct')

    unicode_length = { 'type' => 'string', 'minLength' => 2, 'maxLength' => 2 }
    check(Praxo::JsonSchema.validate(unicode_length, '你好').empty?, 'unicode length two')
    check(Praxo::JsonSchema.validate(unicode_length, "\u{1F600}").length == 1,
          'unicode length emoji one code point')

    invalid_shapes = [
      [],
      { 'type' => 42 },
      { 'required' => true },
      { 'properties' => [] },
      { 'items' => false },
      { 'minimum' => 'x' },
      { 'minimum' => true },
      { 'maxLength' => 'x' },
      { 'minLength' => 1.5 },
      { 'enum' => {} },
      { 'pattern' => 42 },
      { 'properties' => { 'absent' => { 'type' => 42 } } }
    ]
    invalid_shapes.each do |schema|
      rejected = false
      begin
        Praxo::JsonSchema.validate(schema, nil)
      rescue ArgumentError
        rejected = true
      end
      check(rejected, "malformed schema accepted: #{schema.inspect}")
    end
  end
end
