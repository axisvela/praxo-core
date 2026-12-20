function schema_pattern_errors(pattern, value)
    JsonSchema.validate(
        Dict{String,Any}("type" => "string", "pattern" => pattern),
        value,
    )
end

function assert_schema_pattern(pattern, value, matched::Bool)
    errors = schema_pattern_errors(pattern, value)
    if matched
        @test isempty(errors)
    else
        @test length(errors) == 1
        @test occursin("not matched", errors[1].message)
    end
end

function assert_invalid_schema_pattern(pattern)
    errors = schema_pattern_errors(pattern, "aaaa")
    @test length(errors) == 1
    @test errors[1].path == "\$"
    @test startswith(errors[1].message, "invalid pattern")
end

@testset "PraxoCore JSON Schema portable patterns" begin
    valid = [
        (raw"^a+$", "aaa"),
        (raw"^.$", "😀"),
        (raw"^..$", "é你"),
        (raw"^\d+$", "123"),
        (raw"^\w+$", "abc_1"),
        (raw"^\W+$", "é你"),
        (raw"^\s+$", " \t\n\f\r"),
        (raw"^\bfoo\b$", "foo"),
        (raw"^a\Bb$", "ab"),
        (raw"^é$", "é"),
        (raw"^[é]$", "é"),
        (raw"^[α-ω]$", "β"),
        (raw"^[^a]$", "é"),
        (raw"^\x41$", "A"),
        (raw"^a\.b$", "a.b"),
        (raw"^a+?$", "aaa"),
        (raw"^a{2,3}?$", "aa"),
        (raw"^a{2,}$", "aaaa"),
        (raw"^a{1,1000}$", repeat("a", 1000)),
        (raw"^a+a+a+b$", "aaab"),
        (raw"^(foo|bar)+$", "foobar"),
        (raw"^(ab+c)+$", "abbcabc"),
        (raw"^[a-z]+([0-9]+)?$", "abc123"),
    ]
    for (pattern, value) in valid
        assert_schema_pattern(pattern, value, true)
    end

    invalid_matches = [
        (raw"^a+$", "aaa\n"),
        (raw"^a$", "a\n"),
        (raw"^a$", "ba"),
        (raw"a$", "a\n"),
        (raw"^a", "ba"),
        (raw"^.$", "\n"),
        (raw"^\d+$", "٣"),
        (raw"^\w+$", "café"),
        (raw"^\W+$", "a"),
        (raw"^\s+$", "\u00A0"),
        (raw"^\bfoo\b$", "éfoo"),
        (raw"^a\Bb$", "a b"),
        (raw"^[^a]$", "a"),
        (raw"^a{2,3}?$", "aaaa"),
    ]
    for (pattern, value) in invalid_matches
        assert_schema_pattern(pattern, value, false)
    end

    accepted = [
        (raw"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$",
         "com.example.echo.v1"),
        (raw"^[0-9]+\.[0-9]+\.[0-9]+$", "1.2.3"),
        (raw"^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"),
        (raw"^https?://", "https://example.com"),
        (raw"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$",
         "a.b+tag@example.com"),
        (raw"^\d{4}-\d{2}-\d{2}$", "2026-12-18"),
    ]
    for (pattern, value) in accepted
        assert_schema_pattern(pattern, value, true)
    end

    pathological = [
        raw"(a+)+$",
        raw"(a*)*",
        raw"(a|a)+$",
        raw"(a|aa)+$",
        raw"(a?)+",
        raw"(\w+|\d+)+$",
        raw"a+a+a+a+b",
        raw"(a{2,3})+",
        repeat("(", 40) * "a" * repeat(")", 40),
        repeat("(", 32) * "a" * repeat(")", 32),
    ]
    for pattern in pathological
        assert_invalid_schema_pattern(pattern)
    end

    valid_nesting = repeat("(", 31) * "a" * repeat(")", 31)
    assert_schema_pattern(valid_nesting, "a", true)

    unsupported = [
        raw"a(?=b)",
        raw"(?!a)",
        raw"(?<=a)b",
        raw"(?<!a)b",
        raw"(a)\1",
        raw"a\2",
        raw"(?i)a",
        raw"(?P<name>a)",
        raw"(?<name>a)",
        raw"[[:alpha:]]",
        raw"a++",
        raw"a*+",
        raw"a{2,3}+",
        raw"\q",
        raw"\p{L}",
        raw"\P{L}",
        raw"\A",
        raw"a\z",
        raw"\v",
        raw"\a",
        raw"\x{41}",
        raw"a{1001}",
        raw"a{1,1001}",
        raw"a**",
        raw"(?:a",
        raw"a)",
        raw"[abc",
        raw"[]",
        raw"[^]",
        raw"(a|",
        raw"[a",
        raw"[\D]",
        raw"[\b]",
        raw"a{3,2}",
        raw"a{,2}",
        raw"a{2",
        raw"a{}",
        raw"*a",
        raw"+",
        raw"?",
        raw"{2}",
        raw"]",
        raw"[z-a]",
        "\\",
    ]
    for pattern in unsupported
        assert_invalid_schema_pattern(pattern)
    end

    @test isempty(JsonSchema.validate(
        Dict{String,Any}("type" => "number", "maximum" => 0), 5))
    @test isempty(JsonSchema.validate(
        Dict{String,Any}("type" => "string", "maxLength" => 0), "longer"))

    @test isempty(JsonSchema.validate(Dict{String,Any}("enum" => ["a"]), "a"))
    @test length(JsonSchema.validate(Dict{String,Any}("enum" => ["a"]), "b")) == 1
    @test isempty(JsonSchema.validate(Dict{String,Any}("enum" => [1]), 1.0))
    @test length(JsonSchema.validate(Dict{String,Any}("enum" => [1]), true)) == 1

    unicode_length = Dict{String,Any}(
        "type" => "string", "minLength" => 2, "maxLength" => 2,
    )
    @test isempty(JsonSchema.validate(unicode_length, "你好"))
    @test length(JsonSchema.validate(unicode_length, "😀")) == 1

    invalid_shapes = Any[
        Json.parse_json("[]"),
        Dict{String,Any}("type" => 42),
        Dict{String,Any}("required" => true),
        Dict{String,Any}("properties" => Any[]),
        Dict{String,Any}("items" => false),
        Dict{String,Any}("minimum" => "x"),
        Dict{String,Any}("minimum" => true),
        Dict{String,Any}("maximum" => Inf),
        Dict{String,Any}("maxLength" => "x"),
        Dict{String,Any}("minLength" => 1.5),
        Dict{String,Any}("minLength" => true),
        Dict{String,Any}("enum" => Dict{String,Any}()),
        Dict{String,Any}("pattern" => 42),
        Dict{String,Any}("properties" =>
            Dict{String,Any}("absent" => Dict{String,Any}("type" => 42))),
    ]
    for schema in invalid_shapes
        @test_throws ArgumentError JsonSchema.validate(schema, nothing)
    end
end
