program pattern_tests
  use praxo_pattern
  use praxo_schema
  use praxo_types, only: sdk_error
  implicit none
  type(sdk_error) :: error
  type(validation_error), allocatable :: errors(:)
  character(:), allocatable :: han, ni, hao, greek, alpha, omega, beta, emoji, eacute, nbsp, arabic
  character(:), allocatable :: bs, range_pattern, escaped_dot, unicode_schema
  logical :: matched
  type(schema) :: rules
  integer :: checks = 0

  ni = char(228)//char(189)//char(160)
  hao = char(229)//char(165)//char(189)
  han = ni//hao
  alpha = char(206)//char(177)
  beta = char(206)//char(178)
  omega = char(207)//char(137)
  greek = alpha//beta
  emoji = char(240)//char(159)//char(152)//char(128)
  eacute = char(195)//char(169)
  nbsp = char(194)//char(160)
  arabic = char(217)//char(163)
  bs = achar(92)

  call expect('^a+$', 'aaa', .true.)
  call expect('^a+$', 'b', .false.)
  call expect('^a+$', 'aaa'//achar(10), .false.)
  call expect('^a$', 'a', .true.)
  call expect('^a$', 'a'//achar(10), .false.)
  call expect('a$', 'ba', .true.)
  call expect('a$', 'a'//achar(10), .false.)
  call expect('^a', 'ab', .true.)
  call expect('^a', 'ba', .false.)
  call expect('b.c', 'xxbzcxx', .true.)
  call expect('a|b', 'a', .true.)
  call expect('^(ab|cd){2,3}$', 'abcdab', .true.)
  call expect('^(ab|cd){2,3}$', 'abcdabcd', .false.)
  call expect('^(?:ab|cd)+$', 'abcd', .true.)
  call expect('^a+?$', 'aaa', .true.)
  call expect('^a+?$', 'xxaa', .false.)
  call expect('^a{2,3}?$', 'aa', .true.)
  call expect('^a{2,3}?$', 'aaaa', .false.)
  call expect('^a{2,}$', 'aaaa', .true.)
  call expect('^a{0}$', '', .true.)
  call expect('^a*$', '', .true.)
  call expect('^a+$', '', .false.)
  call expect('^a{1,1000}$', repeat('a', 1000), .true.)
  call expect('^a+a+a+b$', 'aaab', .true.)

  call expect('^.$', emoji, .true.)
  call expect('^.$', achar(10), .false.)
  call expect('^..$', eacute//ni, .true.)
  call expect('^.{2}$', emoji, .false.)
  call expect('^'//eacute//'$', eacute, .true.)
  call expect('^'//eacute//'$', 'e', .false.)
  call expect('^['//eacute//']$', eacute, .true.)
  range_pattern = '^['//ni//'-'//hao//']{2}$'
  call expect(range_pattern, han, .true.)
  call expect(range_pattern, greek, .false.)
  call expect('^['//alpha//'-'//omega//']$', beta, .true.)
  call expect('^[^a]$', eacute, .true.)
  call expect('^[^a]$', 'a', .false.)
  call expect('^'//bs//'d+$', '123', .true.)
  call expect('^'//bs//'d+$', arabic, .false.)
  call expect('^['//bs//'d]+$', '123', .true.)
  call expect('^'//bs//'w+$', 'abc_1', .true.)
  call expect('^'//bs//'w+$', 'caf'//eacute, .false.)
  call expect('^'//bs//'W+$', eacute//han, .true.)
  call expect('^'//bs//'W+$', 'a', .false.)
  call expect('^'//bs//'s+$', ' '//achar(9)//achar(10)//achar(12)//achar(13), .true.)
  call expect('^'//bs//'s+$', nbsp, .false.)
  call expect('^'//bs//'bfoo'//bs//'b$', 'foo', .true.)
  call expect('^'//bs//'bfoo'//bs//'b$', eacute//'foo', .false.)
  call expect('^'//bs//'Bfoo$', 'foo', .false.)
  call expect('^'//bs//'n'//bs//'r'//bs//'t'//bs//'f$', &
    achar(10)//achar(13)//achar(9)//achar(12), .true.)
  call expect('^'//bs//'x41$', 'A', .true.)
  escaped_dot = '^a'//bs//'.b$'
  call expect(escaped_dot, 'a.b', .true.)
  call expect(escaped_dot, 'axb', .false.)
  call expect('^a'//achar(0)//'b$', 'a'//achar(0)//'b', .true.)
  call expect('^a$', 'a'//achar(0)//'b', .false.)
  call expect('b$', 'ab ', .false.)
  call expect('', '', .true.)
  call expect('', han, .true.)
  call expect('^'//han//'$', han, .true.)
  call expect('^'//han//'$', han//'x', .false.)

  call expect('^[a-z][a-z0-9-]*('//bs//'.'//'[a-z0-9][a-z0-9-]*)+'//bs//'.v[0-9]+$', &
    'com.example.echo.v1', .true.)
  call expect('^[0-9]+'//bs//'.'//'[0-9]+'//bs//'.'//'[0-9]+$', '1.2.3', .true.)
  call expect('^[A-Za-z_][A-Za-z0-9_]*$', 'API_KEY_1', .true.)
  call expect('^https?://', 'https://example.com', .true.)
  call expect('^(foo|bar)+$', 'foobar', .true.)
  call expect('^(ab+c)+$', 'abbcabc', .true.)
  call expect('^[a-z]+([0-9]+)?$', 'abc123', .true.)
  call expect('^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+'//bs//'.'//'[a-zA-Z]{2,}$', &
    'a.b+tag@example.com', .true.)
  call expect('^'//bs//'d{4}-'//bs//'d{2}-'//bs//'d{2}$', '2026-12-18', .true.)
  call expect('^a+$', repeat('a', 262144), .true.)
  call expect('^(?:'//repeat('a?', 100)//')$', repeat('a', 262144), .false.)

  call reject('(a+)+$')
  call reject('(a*)*')
  call reject('(a|a)+$')
  call reject('(a|aa)+$')
  call reject('(a?)+')
  call reject('('//bs//'w+|'//bs//'d+)+$')
  call reject('a+a+a+a+b')
  call reject('(a{2,3})+')
  call reject(repeat('(', 40)//'a'//repeat(')', 40))
  call reject('[z-a]')
  call reject('a{1001}')
  call reject('^a{1001}$')
  call reject('a{1,1001}')
  call reject('a{3,2}')
  call reject('a{,2}')
  call reject('a{}')
  call reject('a{2')
  call reject('a**')
  call reject('(?:a')
  call reject('a)')
  call reject('[abc')
  call reject('[]')
  call reject('[^]')
  call reject('(a|')
  call reject('(')
  call reject(bs)
  call reject('a'//bs//'1')
  call reject('a'//bs//'0')
  call reject('a(?=b)')
  call reject('(?!a)')
  call reject('(?<=a)b')
  call reject('(?<!a)b')
  call reject('(a)'//bs//'1')
  call reject('(?i)a')
  call reject('(?s)^a.b$')
  call reject('(?m)^b$')
  call reject('(?P<name>a)')
  call reject('[[:alpha:]]')
  call reject('a++')
  call reject('a*+')
  call reject('a?+')
  call reject('a{2}+')
  call reject(bs//'q')
  call reject(bs//'p{L}')
  call reject(bs//'P{L}')
  call reject(bs//'A')
  call reject('a'//bs//'z')
  call reject(bs//'v')
  call reject(bs//'a')
  call reject(bs//'x{41}')
  call reject(bs//'Q(a|b){2}'//bs//'E')
  call reject('['//bs//'D]')
  call reject('['//bs//'W]')
  call reject('['//bs//'S]')
  call reject('['//bs//'b]')

  call reject_code('(?i)a', 'SCHEMA_PATTERN_UNSUPPORTED')
  call reject_code('(a+)+$', 'SCHEMA_PATTERN_UNSUPPORTED')
  call reject_code('a{1001}', 'SCHEMA_PATTERN_UNSUPPORTED')
  call reject_code(bs//'p{Han}', 'SCHEMA_PATTERN_UNSUPPORTED')

  matched = match_pattern(char(255), 'a', error)
  call check(error%failed() .and. .not. matched, 'invalid pattern UTF-8')
  matched = match_pattern('.', char(255), error)
  call check(error%failed() .and. .not. matched, 'invalid subject UTF-8')
  matched = match_pattern(repeat('a', 4097), 'a', error)
  call check(error%failed() .and. .not. matched .and. error%code == 'JSON_CAPACITY', &
    'pattern byte limit')
  matched = match_pattern('a', repeat('a', 262145), error)
  call check(error%failed() .and. .not. matched .and. error%code == 'JSON_CAPACITY', &
    'subject byte limit')

  unicode_schema = '{"type":"string","pattern":"^['//ni//'-'//hao//']{2}$"}'
  call validate_schema(unicode_schema, '"'//han//'"', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'Unicode range through schema')
  call validate_schema(unicode_schema, '"'//greek//'"', errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'schema Unicode non-match')
  call validate_schema('{"type":"string","pattern":"^\\p{Han}{2}$"}', &
    '"'//han//'"', errors, error)
  call check(error%failed() .and. error%code == 'SCHEMA_PATTERN_UNSUPPORTED', &
    'Unicode property pattern rejected through schema')
  call validate_schema('{"type":"string","pattern":"("}', '"a"', errors, error)
  call check(error%failed() .and. error%code == 'SCHEMA_PATTERN_UNSUPPORTED', &
    'invalid schema pattern fails closed')
  call validate_schema('{"type":"string","pattern":"(a+)+$"}', '"aaaa"', errors, error)
  call check(error%failed() .and. error%code == 'SCHEMA_PATTERN_UNSUPPORTED', &
    'pathological schema pattern fails closed')

  call validate_schema('{"type":"number","maximum":0}', '5', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'maximum zero unset')
  call validate_schema('{"type":"number","minimum":0}', '-5', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'minimum zero unset')
  call validate_schema('{"type":"number","maximum":0}', '0', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'maximum zero accepts zero')
  call validate_schema('{"type":"number","minimum":1.5}', '1', errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'fractional minimum')
  call validate_schema('{"enum":["a"]}', '"a"', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'bare enum match')
  call validate_schema('{"enum":["a"]}', '"b"', errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'bare enum reject')
  call validate_schema('{"enum":[1]}', '1.0', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'numeric enum equality')
  call validate_schema('{"enum":[1]}', 'true', errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'numeric enum boolean distinct')
  call validate_schema('{"type":"string","minLength":2,"maxLength":2}', '"'//han//'"', &
    errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'Unicode length two')
  call validate_schema('{"type":"string","minLength":2,"maxLength":2}', '"'//emoji//'"', &
    errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'Unicode length emoji one')
  call validate_schema('{"type":"string","minLength":2,"maxLength":2}', '"'//eacute//'"', &
    errors, error)
  call check(.not. error%failed() .and. size(errors) == 1, 'Unicode length eacute one')
  call validate_schema('{"type":"string","enum":[]}', '"x"', errors, error)
  call check(.not. error%failed() .and. size(errors) == 0, 'empty enum unset')

  call bad_schema('[]')
  call bad_schema('42')
  call bad_schema('{"type":42}')
  call bad_schema('{"required":true}')
  call bad_schema('{"required":[null]}')
  call bad_schema('{"required":[42]}')
  call bad_schema('{"properties":[]}')
  call bad_schema('{"properties":{"x":[]}}')
  call bad_schema('{"items":false}')
  call bad_schema('{"items":[]}')
  call bad_schema('{"minimum":"x"}')
  call bad_schema('{"minimum":true}')
  call bad_schema('{"maximum":"x"}')
  call bad_schema('{"maxLength":"x"}')
  call bad_schema('{"minLength":1.5}')
  call bad_schema('{"minLength":true}')
  call bad_schema('{"enum":{}}')
  call bad_schema('{"pattern":42}')
  call bad_schema('{"description":42}')
  call bad_schema('{"properties":{"absent":{"type":42}}}')
  call bad_schema('{"properties":{"absent":{"items":false}}}')

  rules = schema_from_json('{"type":"string","minLength":2}', error)
  call check(.not. error%failed(), 'valid schema from json')
  rules = schema_from_json('{"type":42}', error)
  call check(error%failed() .and. error%code == 'SCHEMA_INVALID', 'schema_from_json shape error')
  rules = schema_from_json('{"required":[null]}', error)
  call check(error%failed() .and. error%code == 'SCHEMA_INVALID', 'required null rejected')
  rules = schema_from_json('null', error)
  call check(.not. error%failed(), 'null schema accepted')
  errors = rules%validate('1', error)
  call check(.not. error%failed() .and. size(errors) == 0, 'null schema accepts value')

  print '(a,i0,a)', 'PASS: ', checks, ' portable JSON Schema pattern and shape assertions'
contains
  subroutine check(ok, label)
    logical, intent(in) :: ok
    character(*), intent(in) :: label
    checks = checks + 1
    if (ok) return
    print '(a)', 'FAIL: '//label
    error stop 1
  end subroutine

  subroutine expect(pattern, text, wanted)
    character(*), intent(in) :: pattern, text
    logical, intent(in) :: wanted
    logical :: found
    found = match_pattern(pattern, text, error)
    call check(.not. error%failed() .and. (found .eqv. wanted), pattern)
  end subroutine

  subroutine reject(pattern)
    character(*), intent(in) :: pattern
    logical :: found
    found = match_pattern(pattern, 'aaaa', error)
    call check(error%failed() .and. .not. found .and. &
      error%code == 'SCHEMA_PATTERN_UNSUPPORTED', 'rejected pattern: '//pattern)
  end subroutine

  subroutine reject_code(pattern, code)
    character(*), intent(in) :: pattern, code
    logical :: found
    found = match_pattern(pattern, 'a', error)
    call check(error%failed() .and. .not. found .and. error%code == code, &
      'pattern error code: '//pattern)
  end subroutine

  subroutine bad_schema(raw)
    character(*), intent(in) :: raw
    call validate_schema(raw, 'null', errors, error)
    call check(error%failed() .and. error%code == 'SCHEMA_INVALID', &
      'malformed schema: '//raw)
    rules = schema_from_json(raw, error)
    call check(error%failed() .and. error%code == 'SCHEMA_INVALID', &
      'malformed schema from json: '//raw)
  end subroutine
end program
