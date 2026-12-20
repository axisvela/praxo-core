function test_schema()
root = fileparts(fileparts(fileparts(fileparts(mfilename('fullpath')))));
vectors = praxo.parse_json(fileread(fullfile(root, 'spec', 'vectors', 'jsonschema.json')));
cases = getfield_node(vectors, 'vectors');
for i = 1:numel(cases.value)
    c = cases.value{i};
    input = getfield_node(c, 'input');
    expect = getfield_node(c, 'expect');
    paths = praxo.validate_schema(getfield_node(input, 'schema'), getfield_node(input, 'data'));
    valid = getfield_node(expect, 'valid');
    assert(isempty(paths) == valid.value);
    if ~valid.value
        expected = getfield_node(expect, 'errorPaths');
        for j = 1:numel(expected.value)
            assert(any(strcmp(paths, expected.value{j}.value)));
        end
        assert(numel(paths) == numel(expected.value));
    end
end
check_schema_edges();
check_portable_patterns();
disp('test_schema passed');
end

function check_schema_edges()
check('{"type":"number","minimum":0,"maximum":0}', '42', {});
check('{"type":"number","maximum":0}', '-5', {});
check('{"type":"number","minimum":1,"maximum":3}', '4', {'$'});
check('{"type":"number","minimum":1.5}', '1', {'$'});
check('{"type":"integer"}', '1.5', {'$'});
check('{"type":"string","minLength":2,"maxLength":2}', '"\u00e9\ud83d\ude00"', {});
check('{"type":"string","maxLength":1}', '"\u00e9\ud83d\ude00"', {'$'});
check('{"type":"string","minLength":2,"maxLength":2}', '"\u4f60\u597d"', {});
check('{"type":"string","minLength":2}', '"\u4f60"', {'$'});
check('{"type":"string","minLength":1,"maxLength":1}', '"\ud83d\ude00"', {});
check('{"type":"object","required":["a","b"],"properties":{"a":{"type":"string"}}}', '{"a":null}', {'$.b','$.a'});
check('{"type":"array","items":{"type":"object","properties":{"x":{"type":"boolean"}}}}', '[{"x":1},{"x":true}]', {'$[0].x'});
check('{"type":"string","pattern":"^[a-z]+$"}', '"abc"', {});
check('{"type":"string","pattern":"^a+$"}', '"a\n"', {'$'});
check('{"type":"boolean","enum":[true]}', 'false', {'$'});
check('{}', 'null', {});
check('{"enum":["a",null,{"x":1},[1]]}', '"a"', {});
check('{"enum":["a",null,{"x":1},[1]]}', 'null', {});
check('{"enum":["a",null,{"x":1},[1]]}', '{"x":1.0}', {});
check('{"enum":["a",null,{"x":1},[1]]}', '[1.0]', {});
check('{"enum":["a",null,{"x":1},[1]]}', '"b"', {'$'});
check('{"enum":[]}', '"b"', {});
check('{"enum":["a","b"]}', '"a"', {});
check('{"enum":["a","b"]}', '"c"', {'$'});
check('{"enum":["a","b"]}', '1', {'$'});
check('{"enum":[1]}', '1', {});
check('{"enum":[1]}', '1.0', {});
check('{"enum":[1]}', 'true', {'$'});
check('{"enum":[0]}', '-0.0', {});
check('{"type":"number","enum":[1]}', '1.0', {});
check('{"type":"number","enum":[1]}', 'true', {'$'});
check('{"type":"object","enum":[{"x":1}]}', '{"x":1.0}', {});
check('{"type":"null"}', 'null', {'$'});
check('{"type":"string","items":null}', '"x"', {});
check('{"type":null}', '"x"', {});
check('{"pattern":null}', '"x"', {});
check('{"properties":null}', '{"x":1}', {});
check('{"required":null}', '{}', {});
check('{"enum":null}', '"x"', {});
check('{"minLength":null}', '"x"', {});
check('{"minimum":null}', '1', {});
check('{"items":null}', '[1]', {});
check('{"properties":{"x":null}}', '{"x":5}', {});
check('{"type":"string","pattern":"^(a|b)+$"}', '"abab"', {});
check('{"type":"string","pattern":"^(a|b)+$"}', '"abc"', {'$'});
check('{"type":"string","pattern":"a"}', '"ba"', {});
check('{"type":"string","pattern":"\\d{4}"}', '"x2026y"', {});
s = struct('kind', 'object', 'value', {{'pattern', struct('kind', 'string', 'value', '[')}});
must_fail(@() praxo.validate_schema(s, praxo.parse_json('null')));
must_fail(@() praxo.validate_schema(praxo.parse_json('{"type":"string","pattern":"^a+$"}'), struct('kind', 'string', 'value', repmat('a', 1, 4097))));
must_fail(@() praxo.validate_schema(praxo.parse_json('{"properties":{"x":{"pattern":"["}}}'), praxo.parse_json('{}')));
must_fail(@() praxo.validate_schema(praxo.parse_json('{"type":"string","pattern":"a{1001}"}'), praxo.parse_json('"a"')));
must_fail(@() praxo.validate_schema(praxo.parse_json('{"type":"string","pattern":"\\q"}'), praxo.parse_json('"a"')));
check('{"type":"string","pattern":"a"}', '"ba"', {});
long_pattern = repmat('a', 1, 4096);
assert(isempty(praxo.validate_schema(string_pattern_schema(long_pattern), ...
    struct('kind', 'string', 'value', long_pattern))));
must_fail(@() praxo.validate_schema(string_pattern_schema(repmat('a', 1, 4097)), praxo.parse_json('"a"')));
invalid = { ...
    '[]', '{"type":42}', '{"required":true}', '{"properties":[]}', ...
    '{"items":false}', '{"minimum":"x"}', '{"minLength":1.5}', ...
    '{"properties":{"absent":{"type":42}}}', '{"pattern":42}', ...
    '{"description":false}', '{"required":["a",null]}', ...
    '{"maxLength":"2"}', '{"maximum":true}', '{"enum":"x"}' ...
};
for i = 1:numel(invalid)
    raw = invalid{i};
    must_fail(@() praxo.validate_schema(praxo.parse_json(raw), praxo.parse_json('null')));
end
end

function check_portable_patterns()
check_pattern('^a+$', '"aaa"', {});
check_pattern('^a+$', '"aaa\n"', {'$'});
check_pattern('^.$', '"\u00e9"', {});
check_pattern('^.$', '"\n"', {'$'});
check_pattern('^.$', '"\ud83d\ude00"', {});
check_pattern('^\d+$', '"123"', {});
check_pattern('^\d+$', '"\u0663"', {'$'});
check_pattern('^\w+$', '"abc_1"', {});
check_pattern('^\w+$', '"\u00e9"', {'$'});
check_pattern('^\s$', '" "', {});
check_pattern('^\s$', '"\u00a0"', {'$'});
check_pattern(['^' json_string('"\u00e9"') '$'], '"\u00e9"', {});
check_pattern(['^' json_string('"\u00e9"') '$'], '"e"', {'$'});
check_pattern(['^[' json_string('"\u00e9"') '-' json_string('"\u00ea"') ']+$'], '"\u00e9\u00ea"', {});
check_pattern(['^[' json_string('"\u03b1"') '-' json_string('"\u03c9"') ']+$'], '"\u03b1\u03b2\u03c9"', {});
check_pattern('^\W+$', '"\u00e9"', {});
check_pattern('^\W+$', '"a"', {'$'});
check_pattern('^\bword\b$', '"word"', {});
check_pattern('^\bword\b$', '"xword"', {'$'});
check_pattern('^a\Bb$', '"ab"', {});
check_pattern('^a\Bb$', '"a b"', {'$'});
check_pattern('^\D+$', '"abc"', {});
check_pattern('^\D+$', '"123"', {'$'});
check_pattern('^\S+$', '"abc"', {});
check_pattern('^\S+$', '"a b"', {'$'});
check_pattern('(?:ab)+', '"abab"', {});
check_pattern('a$', '"ba"', {});
check_pattern('a$', '"a\n"', {'$'});
check_pattern('^a', '"ab"', {});
check_pattern('^a', '"ba"', {'$'});
check_pattern('^a+?$', '"aaa"', {});
check_pattern('^a{2,3}?$', '"aa"', {});
check_pattern('^a{2,3}?$', '"aaa"', {});
check_pattern('^a{2,3}?$', '"a"', {'$'});
check_pattern('^\x41$', '"A"', {});
check_pattern('^\t$', '"\t"', {});
check_pattern('^\.$', '"."', {});
check_pattern('^\$$', '"$"', {});
check_pattern('^a{0}$', '""', {});
check_pattern('^a{0}$', '"b"', {'$'});
check_pattern('^a{1000}$', '"a"', {'$'});
check_pattern('^$', '""', {});
check_pattern('^$', '"a"', {'$'});
check_pattern('^a*$', '"b"', {'$'});
check_pattern('a*$', '"b"', {});
check_pattern('^a{0,1}$', '""', {});
check_pattern('^a{0,1}$', '"a"', {});
check_pattern('^a+a+a+b$', '"aaab"', {});
check_pattern([repmat('(', 1, 31) 'a' repmat(')', 1, 31)], '"a"', {});
cases = { ...
    '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$', '"com.example.echo.v1"'; ...
    '^[0-9]+\.[0-9]+\.[0-9]+$', '"1.2.3"'; ...
    '^[A-Za-z_][A-Za-z0-9_]*$', '"API_KEY_1"'; ...
    '^[a-z0-9][a-z0-9.-]*$', '"example.com"'; ...
    '^https?://', '"https://example.com"'; ...
    '^(foo|bar)+$', '"foobar"'; ...
    '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$', '"a.b+tag@example.com"'; ...
    '^\d{4}-\d{2}-\d{2}$', '"2026-12-18"'; ...
    '^(ab+c)+$', '"abbcabc"'; ...
    '^[a-z]+([0-9]+)?$', '"abc123"' ...
};
for i = 1:size(cases, 1)
    check_pattern(cases{i, 1}, cases{i, 2}, {});
end
pathological = { ...
    '(a+)+$', '(a*)*', '(a|a)+$', '(a|aa)+$', '(a?)+', ...
    '(\w+|\d+)+$', 'a+a+a+a+b', '(a{2,3})+', '(a|)+', ...
    [repmat('(', 1, 32) 'a' repmat(')', 1, 32)] ...
};
for i = 1:numel(pathological)
    reject_pattern(pathological{i});
end
unsupported = { ...
    'a(?=b)', '(?<!a)b', '(?<=a)b', 'a(?!b)', '(a)\1', '(?i)a', ...
    '(?P<name>a)', '(?<name>a)', '[[:alpha:]]', 'a++', 'a*+', 'a{2}+', ...
    '\q', '\p{L}', '\P{L}', '\p{Han}', '\A', 'a\z', '\v', '\a', ...
    '\x{41}', '\x1', '\xGG', 'a{1001}', 'a{1,1001}', 'a**', '(?:a', 'a)', ...
    'a{', 'a{}', 'a{,3}', 'a{2,1}', '[]', '[^]', '[a', ']', '[z-a]', ...
    '[a-\d]', '[\D]', '[\W]', '[\S]', '[\b]', '\0', '\c', '\u1234', ...
    '\Q', '\E', '(?s)a' ...
};
for i = 1:numel(unsupported)
    reject_pattern(unsupported{i});
end
end

function check(schema, data, expected)
actual = praxo.validate_schema(praxo.parse_json(schema), praxo.parse_json(data));
assert(isequal(actual, expected));
end

function check_pattern(pattern, data, expected)
assert(isequal(praxo.validate_schema( ...
    string_pattern_schema(pattern), praxo.parse_json(data)), expected));
end

function schema = string_pattern_schema(pattern)
type = struct('kind', 'string', 'value', 'string');
node = struct('kind', 'string', 'value', pattern);
schema = struct('kind', 'object', ...
    'value', {{'type', type; 'pattern', node}});
end

function reject_pattern(pattern)
schema = string_pattern_schema(pattern);
data = struct('kind', 'string', 'value', 'aaaa');
must_fail(@() praxo.validate_schema(schema, data));
end

function value = json_string(json)
node = praxo.parse_json(json);
assert(strcmp(node.kind, 'string'));
value = node.value;
end

function value = getfield_node(node, key)
idx = find(strcmp(node.value(:, 1), key), 1, 'last');
assert(~isempty(idx));
value = node.value{idx, 2};
end

function must_fail(f)
try
    f();
catch err
    assert(strcmp(err.identifier, 'praxo:schema'));
    return;
end
error('Expected praxo:schema error');
end
