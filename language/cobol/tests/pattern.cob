       >>source format free
identification division.
program-id. pattern-tests.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
copy "pattern.cpy".
copy "schema.cpy".
01 failures binary-long value 0.
01 checks binary-long value 0.
01 test-label pic x(160).
01 assertion-expected pic 9.
01 assertion-error pic 9.
01 test-pattern pic x(4096).
01 test-pattern-length binary-long.
01 test-text pic x(8192).
01 test-text-length binary-long.
01 test-schema pic x(32768).
01 test-schema-length binary-long.
01 test-data pic x(32768).
01 test-data-length binary-long.
procedure division.
main-logic.
    perform pattern-cases
    perform schema-cases
    if failures = 0
        display "PASS: " checks " native COBOL pattern and schema cases"
    else
        display "FAIL: COBOL pattern assertions=" failures
        move 1 to return-code
    end-if
    goback.
pattern-cases.
    move '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$' to test-pattern
    move 49 to test-pattern-length
    move 'com.example.echo.v1' to test-text
    move 19 to test-text-length
    move 'real schema identifier' to test-label
    perform assert-match
    move '^[0-9]+\.[0-9]+\.[0-9]+$' to test-pattern
    move 24 to test-pattern-length
    move '1.2.3' to test-text
    move 5 to test-text-length
    move 'real dotted version' to test-label
    perform assert-match
    move '^[A-Za-z_][A-Za-z0-9_]*$' to test-pattern
    move 24 to test-pattern-length
    move 'API_KEY_1' to test-text
    move 9 to test-text-length
    move 'real identifier' to test-label
    perform assert-match
    move '^[a-z0-9][a-z0-9.-]*$' to test-pattern
    move 21 to test-pattern-length
    move 'example.com' to test-text
    move 11 to test-text-length
    move 'real hostname' to test-label
    perform assert-match
    move '^https?://' to test-pattern
    move 10 to test-pattern-length
    move 'https://example.com' to test-text
    move 19 to test-text-length
    move 'real url prefix' to test-label
    perform assert-match
    move '^(foo|bar)+$' to test-pattern
    move 12 to test-pattern-length
    move 'foobar' to test-text
    move 6 to test-text-length
    move 'real alternation group' to test-label
    perform assert-match
    move '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$' to test-pattern
    move 48 to test-pattern-length
    move 'a.b+tag@example.com' to test-text
    move 19 to test-text-length
    move 'real email' to test-label
    perform assert-match
    move '^\d{4}-\d{2}-\d{2}$' to test-pattern
    move 19 to test-pattern-length
    move '2026-12-18' to test-text
    move 10 to test-text-length
    move 'real date' to test-label
    perform assert-match
    move '^(ab+c)+$' to test-pattern
    move 9 to test-pattern-length
    move 'abbcabc' to test-text
    move 7 to test-text-length
    move 'real nested nonoverlap' to test-label
    perform assert-match
    move '^[a-z]+([0-9]+)?$' to test-pattern
    move 17 to test-pattern-length
    move 'abc123' to test-text
    move 6 to test-text-length
    move 'real optional suffix' to test-label
    perform assert-match
    move '^a+$' to test-pattern
    move 4 to test-pattern-length
    move 'aaa' to test-text
    move 3 to test-text-length
    move 'anchor match' to test-label
    perform assert-match
    move '^a+$' to test-pattern
    move 4 to test-pattern-length
    move x"6161610a" to test-text
    move 4 to test-text-length
    move 'end anchor newline' to test-label
    perform assert-nomatch
    move '^.$' to test-pattern
    move 3 to test-pattern-length
    move x"f09f9880" to test-text
    move 4 to test-text-length
    move 'dot unicode' to test-label
    perform assert-match
    move '^.$' to test-pattern
    move 3 to test-pattern-length
    move x"0a" to test-text
    move 1 to test-text-length
    move 'dot newline' to test-label
    perform assert-nomatch
    move '^\d+$' to test-pattern
    move 5 to test-pattern-length
    move '123' to test-text
    move 3 to test-text-length
    move 'ascii digit' to test-label
    perform assert-match
    move '^\d+$' to test-pattern
    move 5 to test-pattern-length
    move x"d9a3" to test-text
    move 2 to test-text-length
    move 'unicode digit rejected' to test-label
    perform assert-nomatch
    move '^\w+$' to test-pattern
    move 5 to test-pattern-length
    move 'abc_1' to test-text
    move 5 to test-text-length
    move 'ascii word' to test-label
    perform assert-match
    move '^\w+$' to test-pattern
    move 5 to test-pattern-length
    move x"c3a9" to test-text
    move 2 to test-text-length
    move 'unicode word rejected' to test-label
    perform assert-nomatch
    move '^\s$' to test-pattern
    move 4 to test-pattern-length
    move ' ' to test-text
    move 1 to test-text-length
    move 'ascii space' to test-label
    perform assert-match
    move '^\s$' to test-pattern
    move 4 to test-pattern-length
    move x"c2a0" to test-text
    move 2 to test-text-length
    move 'unicode space rejected' to test-label
    perform assert-nomatch
    move '^\D+$' to test-pattern
    move 5 to test-pattern-length
    move 'abc' to test-text
    move 3 to test-text-length
    move 'ascii nondigit' to test-label
    perform assert-match
    move '^\D+$' to test-pattern
    move 5 to test-pattern-length
    move 'a1' to test-text
    move 2 to test-text-length
    move 'nondigit rejects digit' to test-label
    perform assert-nomatch
    move '^\W+$' to test-pattern
    move 5 to test-pattern-length
    move '!!' to test-text
    move 2 to test-text-length
    move 'ascii nonword' to test-label
    perform assert-match
    move '^\W+$' to test-pattern
    move 5 to test-pattern-length
    move 'a!' to test-text
    move 2 to test-text-length
    move 'nonword rejects word' to test-label
    perform assert-nomatch
    move '^\S+$' to test-pattern
    move 5 to test-pattern-length
    move 'abc' to test-text
    move 3 to test-text-length
    move 'ascii nonspace' to test-label
    perform assert-match
    move '^\S+$' to test-pattern
    move 5 to test-pattern-length
    move 'a b' to test-text
    move 3 to test-text-length
    move 'nonspace rejects space' to test-label
    perform assert-nomatch
    move x"5ec3a924" to test-pattern
    move 4 to test-pattern-length
    move x"c3a9" to test-text
    move 2 to test-text-length
    move 'unicode literal' to test-label
    perform assert-match
    move x"5e5bc3a92dc3bc5d2b24" to test-pattern
    move 10 to test-pattern-length
    move x"c3a9c3bc" to test-text
    move 4 to test-text-length
    move 'unicode class range' to test-label
    perform assert-match
    move x"5e5bceb12dcf895d2b24" to test-pattern
    move 10 to test-pattern-length
    move x"ceb1ceb2cf89" to test-text
    move 6 to test-text-length
    move 'unicode greek range' to test-label
    perform assert-match
    move '^[^a]+$' to test-pattern
    move 7 to test-pattern-length
    move x"c3a9" to test-text
    move 2 to test-text-length
    move 'unicode negated class' to test-label
    perform assert-match
    move '^\bword\b$' to test-pattern
    move 10 to test-pattern-length
    move 'word' to test-text
    move 4 to test-text-length
    move 'word boundary' to test-label
    perform assert-match
    move '^\bword\b$' to test-pattern
    move 10 to test-pattern-length
    move 'xword' to test-text
    move 5 to test-text-length
    move 'word boundary inside word' to test-label
    perform assert-nomatch
    move '^a\Bb$' to test-pattern
    move 6 to test-pattern-length
    move 'ab' to test-text
    move 2 to test-text-length
    move 'nonboundary' to test-label
    perform assert-match
    move '^a\bb$' to test-pattern
    move 6 to test-pattern-length
    move 'ab' to test-text
    move 2 to test-text-length
    move 'boundary inside' to test-label
    perform assert-nomatch
    move '(?:ab)+' to test-pattern
    move 7 to test-pattern-length
    move 'abab' to test-text
    move 4 to test-text-length
    move 'noncapturing group' to test-label
    perform assert-match
    move 'a$' to test-pattern
    move 2 to test-pattern-length
    move 'ba' to test-text
    move 2 to test-text-length
    move 'suffix anchor' to test-label
    perform assert-match
    move 'a$' to test-pattern
    move 2 to test-pattern-length
    move x"610a" to test-text
    move 2 to test-text-length
    move 'suffix anchor newline' to test-label
    perform assert-nomatch
    move '^a' to test-pattern
    move 2 to test-pattern-length
    move 'ab' to test-text
    move 2 to test-text-length
    move 'prefix anchor' to test-label
    perform assert-match
    move '^a' to test-pattern
    move 2 to test-pattern-length
    move 'ba' to test-text
    move 2 to test-text-length
    move 'prefix anchor unanchored' to test-label
    perform assert-nomatch
    move '^a+?$' to test-pattern
    move 5 to test-pattern-length
    move 'aaa' to test-text
    move 3 to test-text-length
    move 'lazy quantifier' to test-label
    perform assert-match
    move '^a{2,3}?$' to test-pattern
    move 9 to test-pattern-length
    move 'aaa' to test-text
    move 3 to test-text-length
    move 'lazy counted quantifier' to test-label
    perform assert-match
    move '^\n\r\t\f\x41$' to test-pattern
    move 14 to test-pattern-length
    move x"0a0d090c41" to test-text
    move 5 to test-text-length
    move 'escapes' to test-label
    perform assert-match
    move '^\x7a$' to test-pattern
    move 6 to test-pattern-length
    move 'z' to test-text
    move 1 to test-text-length
    move 'hex escape' to test-label
    perform assert-match
    move '^a{2,3}$' to test-pattern
    move 8 to test-pattern-length
    move 'aa' to test-text
    move 2 to test-text-length
    move 'counted repeat min' to test-label
    perform assert-match
    move '^a{2,3}$' to test-pattern
    move 8 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'counted repeat max' to test-label
    perform assert-nomatch
    move '^a{2,}$' to test-pattern
    move 7 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'counted repeat unbounded' to test-label
    perform assert-match
    move '^a{0}$' to test-pattern
    move 6 to test-pattern-length
    move spaces to test-text
    move 0 to test-text-length
    move 'zero repeat' to test-label
    perform assert-match
    move '^a+b+c+d+$' to test-pattern
    move 10 to test-pattern-length
    move 'abbbcccd' to test-text
    move 8 to test-text-length
    move 'disjoint variable quantifiers' to test-label
    perform assert-match
    move '.' to test-pattern
    move 1 to test-pattern-length
    move x"0a" to test-text
    move 1 to test-text-length
    move 'dot newline unanchored' to test-label
    perform assert-nomatch
    move 'foo' to test-pattern
    move 3 to test-pattern-length
    move 'xfooy' to test-text
    move 5 to test-text-length
    move 'unanchored search' to test-label
    perform assert-match
    move '^.*$' to test-pattern
    move 4 to test-pattern-length
    move 'any text' to test-text
    move 8 to test-text-length
    move 'dot star' to test-label
    perform assert-match
    move '^(((((((((((((((((((((((((((((((a)))))))))))))))))))))))))))))))$' to test-pattern
    move 65 to test-pattern-length
    move 'a' to test-text
    move 1 to test-text-length
    move 'group depth 31' to test-label
    perform assert-match
    move '(a+)+$' to test-pattern
    move 6 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 0' to test-label
    perform assert-pattern-error
    move '(a*)*' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 1' to test-label
    perform assert-pattern-error
    move '(a|a)+$' to test-pattern
    move 7 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 2' to test-label
    perform assert-pattern-error
    move '(a|aa)+$' to test-pattern
    move 8 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 3' to test-label
    perform assert-pattern-error
    move '(a?)+' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 4' to test-label
    perform assert-pattern-error
    move '(\w+|\d+)+$' to test-pattern
    move 11 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 5' to test-label
    perform assert-pattern-error
    move 'a+a+a+a+b' to test-pattern
    move 9 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 6' to test-label
    perform assert-pattern-error
    move '(a{2,3})+' to test-pattern
    move 9 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 7' to test-label
    perform assert-pattern-error
    move '((((((((((((((((((((((((((((((((a))))))))))))))))))))))))))))))))' to test-pattern
    move 65 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 8' to test-label
    perform assert-pattern-error
    move 'a(?=b)' to test-pattern
    move 6 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 9' to test-label
    perform assert-pattern-error
    move '(?<!a)b' to test-pattern
    move 7 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 10' to test-label
    perform assert-pattern-error
    move '(a)\1' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 11' to test-label
    perform assert-pattern-error
    move '(?i)a' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 12' to test-label
    perform assert-pattern-error
    move '(?P<name>a)' to test-pattern
    move 11 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 13' to test-label
    perform assert-pattern-error
    move '[[:alpha:]]' to test-pattern
    move 11 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 14' to test-label
    perform assert-pattern-error
    move 'a++' to test-pattern
    move 3 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 15' to test-label
    perform assert-pattern-error
    move '\q' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 16' to test-label
    perform assert-pattern-error
    move '\p{L}' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 17' to test-label
    perform assert-pattern-error
    move '\P{L}' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 18' to test-label
    perform assert-pattern-error
    move '\p{Han}' to test-pattern
    move 7 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 19' to test-label
    perform assert-pattern-error
    move '\A' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 20' to test-label
    perform assert-pattern-error
    move 'a\z' to test-pattern
    move 3 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 21' to test-label
    perform assert-pattern-error
    move '\v' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 22' to test-label
    perform assert-pattern-error
    move '\a' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 23' to test-label
    perform assert-pattern-error
    move '\x{41}' to test-pattern
    move 6 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 24' to test-label
    perform assert-pattern-error
    move 'a{1001}' to test-pattern
    move 7 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 25' to test-label
    perform assert-pattern-error
    move 'a{1,1001}' to test-pattern
    move 9 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 26' to test-label
    perform assert-pattern-error
    move 'a{1001,}' to test-pattern
    move 8 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 27' to test-label
    perform assert-pattern-error
    move 'a**' to test-pattern
    move 3 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 28' to test-label
    perform assert-pattern-error
    move '(?:a' to test-pattern
    move 4 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 29' to test-label
    perform assert-pattern-error
    move 'a)' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 30' to test-label
    perform assert-pattern-error
    move '[]' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 31' to test-label
    perform assert-pattern-error
    move '[^]' to test-pattern
    move 3 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 32' to test-label
    perform assert-pattern-error
    move 'a{' to test-pattern
    move 2 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 33' to test-label
    perform assert-pattern-error
    move 'a{2,1}' to test-pattern
    move 6 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 34' to test-label
    perform assert-pattern-error
    move 'a{,2}' to test-pattern
    move 5 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 35' to test-label
    perform assert-pattern-error
    move 'a{1,2,3}' to test-pattern
    move 8 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 36' to test-label
    perform assert-pattern-error
    move '\x4' to test-pattern
    move 3 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 37' to test-label
    perform assert-pattern-error
    move '\' to test-pattern
    move 1 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 38' to test-label
    perform assert-pattern-error
    move '[a-\d]' to test-pattern
    move 6 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 39' to test-label
    perform assert-pattern-error
    move '[\D]' to test-pattern
    move 4 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    move 'negative 40' to test-label
    perform assert-pattern-error
    move '[\b]' to test-pattern
    move 4 to test-pattern-length
    move 'aaaa' to test-text
    move 4 to test-text-length
    exit paragraph.
schema-cases.
    move '{"type":"string","minLength":2,"maxLength":2}' to test-schema
    move 45 to test-schema-length
    move x"22c3a9c3a922" to test-data
    move 6 to test-data-length
    move 'unicode length two' to test-label
    perform assert-schema-valid
    move '{"type":"string","minLength":1,"maxLength":1}' to test-schema
    move 45 to test-schema-length
    move x"22f09f988022" to test-data
    move 6 to test-data-length
    move 'unicode length emoji' to test-label
    perform assert-schema-valid
    move '{"type":"string","minLength":2}' to test-schema
    move 31 to test-schema-length
    move x"22c3a922" to test-data
    move 4 to test-data-length
    move 'unicode length short' to test-label
    perform assert-schema-data-error
    move '{"type":"string","maxLength":2}' to test-schema
    move 31 to test-schema-length
    move x"22c3a9c3a9c3a922" to test-data
    move 8 to test-data-length
    move 'unicode length long' to test-label
    perform assert-schema-data-error
    move '{"type":"number","maximum":0}' to test-schema
    move 29 to test-schema-length
    move '5' to test-data
    move 1 to test-data-length
    move 'maximum zero unset' to test-label
    perform assert-schema-valid
    move '{"type":"number","minimum":0}' to test-schema
    move 29 to test-schema-length
    move '-5' to test-data
    move 2 to test-data-length
    move 'minimum zero unset' to test-label
    perform assert-schema-valid
    move '{"type":"number","maximum":-5}' to test-schema
    move 30 to test-schema-length
    move '0' to test-data
    move 1 to test-data-length
    move 'negative maximum' to test-label
    perform assert-schema-data-error
    move '{"type":"number","minimum":1.5}' to test-schema
    move 31 to test-schema-length
    move '1' to test-data
    move 1 to test-data-length
    move 'fractional minimum' to test-label
    perform assert-schema-data-error
    move '{"enum":["a",null]}' to test-schema
    move 19 to test-schema-length
    move '"a"' to test-data
    move 3 to test-data-length
    move 'bare enum string' to test-label
    perform assert-schema-valid
    move '{"enum":["a",null]}' to test-schema
    move 19 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'bare enum null' to test-label
    perform assert-schema-valid
    move '{"enum":["a",null]}' to test-schema
    move 19 to test-schema-length
    move '"b"' to test-data
    move 3 to test-data-length
    move 'bare enum reject' to test-label
    perform assert-schema-data-error
    move '{"enum":[1]}' to test-schema
    move 12 to test-schema-length
    move '1.0' to test-data
    move 3 to test-data-length
    move 'numeric enum equality' to test-label
    perform assert-schema-valid
    move '{"enum":[1]}' to test-schema
    move 12 to test-schema-length
    move '2' to test-data
    move 1 to test-data-length
    move 'numeric enum mismatch' to test-label
    perform assert-schema-data-error
    move '{"enum":[1]}' to test-schema
    move 12 to test-schema-length
    move 'true' to test-data
    move 4 to test-data-length
    move 'numeric enum boolean distinct' to test-label
    perform assert-schema-data-error
    move '{"enum":[{"x":1}]}' to test-schema
    move 18 to test-schema-length
    move '{"x":2}' to test-data
    move 7 to test-data-length
    move 'composite enum reject' to test-label
    perform assert-schema-data-error
    move '[]' to test-schema
    move 2 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed []' to test-label
    perform assert-schema-shape-error
    move 'false' to test-schema
    move 5 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed false' to test-label
    perform assert-schema-shape-error
    move '{"type":42}' to test-schema
    move 11 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"type":42}' to test-label
    perform assert-schema-shape-error
    move '{"pattern":5}' to test-schema
    move 13 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"pattern":5}' to test-label
    perform assert-schema-shape-error
    move '{"description":false}' to test-schema
    move 21 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"description":false}' to test-label
    perform assert-schema-shape-error
    move '{"required":true}' to test-schema
    move 17 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"required":true}' to test-label
    perform assert-schema-shape-error
    move '{"required":[1]}' to test-schema
    move 16 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"required":[1]}' to test-label
    perform assert-schema-shape-error
    move '{"properties":[]}' to test-schema
    move 17 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"properties":[]}' to test-label
    perform assert-schema-shape-error
    move '{"items":false}' to test-schema
    move 15 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"items":false}' to test-label
    perform assert-schema-shape-error
    move '{"items":{"type":42}}' to test-schema
    move 21 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"items":{"type":42}}' to test-label
    perform assert-schema-shape-error
    move '{"enum":1}' to test-schema
    move 10 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"enum":1}' to test-label
    perform assert-schema-shape-error
    move '{"minimum":"x"}' to test-schema
    move 15 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"minimum":"x"}' to test-label
    perform assert-schema-shape-error
    move '{"maximum":"x"}' to test-schema
    move 15 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"maximum":"x"}' to test-label
    perform assert-schema-shape-error
    move '{"minLength":1.5}' to test-schema
    move 17 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"minLength":1.5}' to test-label
    perform assert-schema-shape-error
    move '{"maxLength":"2"}' to test-schema
    move 17 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"maxLength":"2"}' to test-label
    perform assert-schema-shape-error
    move '{"properties":{"absent":{"type":42}}}' to test-schema
    move 37 to test-schema-length
    move 'null' to test-data
    move 4 to test-data-length
    move 'malformed {"properties":{"absent":{"type":42}}}' to test-label
    perform assert-schema-shape-error
    exit paragraph.
assert-match.
    move 1 to assertion-expected
    move 0 to assertion-error
    perform run-pattern.
assert-nomatch.
    move 0 to assertion-expected
    move 0 to assertion-error
    perform run-pattern.
assert-pattern-error.
    move 0 to assertion-expected
    move 1 to assertion-error
    perform run-pattern.
run-pattern.
    initialize px-pattern-request px-pattern-result
    move test-pattern to px-pat-pattern
    move test-pattern-length to px-pat-pattern-length
    move test-text to px-pat-text
    move test-text-length to px-pat-text-length
    call "praxo-pattern-check" using px-pattern-request
        px-pattern-result
    add 1 to checks
    if assertion-error = 1
        if px-pat-error = spaces
            add 1 to failures
            display "FAIL " trim(test-label) " expected error"
        end-if
    else
        if px-pat-error not = spaces
            add 1 to failures
            display "FAIL " trim(test-label) " error "
                trim(px-pat-error)
        else
            if px-pat-matched not = assertion-expected
                add 1 to failures
                display "FAIL " trim(test-label) " matched="
                    px-pat-matched
            end-if
        end-if
    end-if.
assert-schema-valid.
    initialize px-schema-request px-schema-result
    move test-schema to px-sch-schema
    move test-schema-length to px-sch-schema-length
    move test-data to px-sch-data
    move test-data-length to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request
        px-schema-result
    add 1 to checks
    if px-sch-error not = spaces or px-sch-error-count not = 0
        add 1 to failures
        display "FAIL " trim(test-label) " error "
            trim(px-sch-error) " count " px-sch-error-count
    end-if.
assert-schema-data-error.
    initialize px-schema-request px-schema-result
    move test-schema to px-sch-schema
    move test-schema-length to px-sch-schema-length
    move test-data to px-sch-data
    move test-data-length to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request
        px-schema-result
    add 1 to checks
    if px-sch-error not = spaces or px-sch-error-count = 0
        add 1 to failures
        display "FAIL " trim(test-label) " expected data error "
            trim(px-sch-error) " count " px-sch-error-count
    end-if.
assert-schema-shape-error.
    initialize px-schema-request px-schema-result
    move test-schema to px-sch-schema
    move test-schema-length to px-sch-schema-length
    move test-data to px-sch-data
    move test-data-length to px-sch-data-length
    call "praxo-jsonschema" using px-schema-request
        px-schema-result
    add 1 to checks
    if px-sch-error(1:14) not = "SCHEMA_INVALID"
        add 1 to failures
        display "FAIL " trim(test-label) " error "
            trim(px-sch-error)
    end-if.
end program pattern-tests.
