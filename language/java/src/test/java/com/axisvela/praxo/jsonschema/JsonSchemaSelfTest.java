package com.axisvela.praxo.jsonschema;

import com.axisvela.praxo.util.Json;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class JsonSchemaSelfTest {
    private JsonSchemaSelfTest() {
    }

    public static void main(String[] args) {
        Map<String, Object> integer = Map.of("type", "integer");
        check(JsonSchema.validate(integer, 2).isEmpty(), "integer 2 rejected");
        check(JsonSchema.validate(integer, 2.5).size() == 1,
                "fraction accepted as integer");

        Map<String, Object> text = Map.of(
                "type", "string",
                "minLength", 2,
                "maxLength", 2);
        check(JsonSchema.validate(text, "你好").isEmpty(),
                "two Unicode code points rejected");
        check(JsonSchema.validate(text, "你").size() == 1,
                "one Unicode code point accepted");

        Map<String, Object> untypedEnum = Map.of(
                "enum", List.of("a", "b", 1, true));
        check(JsonSchema.validate(untypedEnum, "a").isEmpty(),
                "untyped enum string rejected");
        check(JsonSchema.validate(untypedEnum, "c").size() == 1,
                "untyped enum string outside enum accepted");
        check(JsonSchema.validate(untypedEnum, 2).size() == 1,
                "untyped enum number outside enum accepted");
        check(JsonSchema.validate(untypedEnum, false).size() == 1,
                "untyped enum boolean outside enum accepted");
        check(JsonSchema.validate(untypedEnum, null).size() == 1,
                "untyped enum accepted null outside enum");
        Map<String, Object> nullableEnum = Map.of(
                "enum", java.util.Arrays.asList("a", null));
        check(JsonSchema.validate(nullableEnum, null).isEmpty(),
                "untyped enum rejected allowed null");

        Map<String, Object> typedEnum = Map.of(
                "type", "string", "enum", List.of("a"));
        check(JsonSchema.validate(typedEnum, null).size() == 1,
                "typed schema accepted null");

        List<Object> compositeEnum = Json.asArray(
                Json.parse("[{\"a\":1},[\"x\",2],null]"));
        Map<String, Object> compositeSchema = Map.of("enum", compositeEnum);
        check(JsonSchema.validate(compositeSchema, Map.of("a", 1)).isEmpty(),
                "composite object enum rejected");
        check(JsonSchema.validate(compositeSchema, List.of("x", 2)).isEmpty(),
                "composite array enum rejected");
        check(JsonSchema.validate(compositeSchema, Map.of("a", 2)).size() == 1,
                "composite object outside enum accepted");
        check(JsonSchema.validate(compositeSchema, List.of("x", 3)).size() == 1,
                "composite array outside enum accepted");

        Map<String, Object> nestedEnum = Map.of(
                "type", "object",
                "properties", Map.of(
                        "kind", Map.of("enum", List.of("ok"))));
        check(JsonSchema.validate(nestedEnum, Map.of("kind", "bad")).size() == 1,
                "nested untyped enum accepted invalid member");

        check(valid("^a+$", "aaa"), "simple anchor match failed");
        check(!valid("^a+$", "aaa\n"), "end anchor matched trailing newline");
        check(valid("^.$", "é"), "dot rejected Unicode code point");
        check(!valid("^.$", "\n"), "dot matched newline");
        check(valid("^\\d+$", "123"), "ASCII digit class failed");
        check(!valid("^\\d+$", "١٢٣"), "digit class matched non-ASCII digit");
        check(valid("^\\w+$", "abc_1"), "ASCII word class failed");
        check(!valid("^\\w+$", "é"), "word class matched non-ASCII letter");
        check(valid("^\\s$", " "), "ASCII whitespace class failed");
        check(!valid("^\\s$", "\u00a0"), "whitespace class matched Unicode space");
        check(valid("^é$", "é"), "Unicode literal failed");
        check(valid("^[é-ê]+$", "éê"), "Unicode character class failed");
        check(valid("^\\bword\\b$", "word"), "word boundary failed");
        check(!valid("^\\bword\\b$", "xword"), "word boundary matched inside word");
        check(valid("(?:ab)+", "abab"), "noncapturing group failed");

        Map<String, String> accepted = new LinkedHashMap<>();
        accepted.put("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[a-z][0-9]+$",
                "com.example.echo.v1");
        accepted.put("^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3");
        accepted.put("^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1");
        accepted.put("^[a-z0-9][a-z0-9.-]*$", "example.com");
        accepted.put("^https?://", "https://example.com");
        accepted.put("^(foo|bar)+$", "foobar");
        accepted.put("^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$",
                "a.b+tag@example.com");
        accepted.put("^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18");
        accepted.put("^(ab+c)+$", "abbcabc");
        accepted.put("^[a-z]+([0-9]+)?$", "abc123");
        for (Map.Entry<String, String> entry : accepted.entrySet()) {
            check(valid(entry.getKey(), entry.getValue()),
                    "valid pattern rejected: " + entry.getKey());
        }
        for (String pattern : List.of(
                "(a+)+$", "(a*)*", "(a|a)+$", "(a|aa)+$", "(a?)+",
                "(\\w+|\\d+)+$", "a+a+a+a+b", "(a{2,3})+",
                "(".repeat(40) + "a" + ")".repeat(40))) {
            List<ValidationError> errors = JsonSchema.validate(
                    Map.of("type", "string", "pattern", pattern), "aaaa");
            check(errors.size() == 1
                            && errors.get(0).message().startsWith("invalid pattern"),
                    "pathological pattern accepted: " + pattern);
        }

        for (String pattern : List.of(
                "a(?=b)", "(?<!a)b", "(a)\\1", "(?i)a",
                "[[:alpha:]]", "a++", "\\q", "\\p{L}", "\\P{L}",
                "\\p{Han}", "\\A", "a\\z", "\\v", "\\a",
                "\\x{41}", "a{1001}", "a**", "(?:a", "a)")) {
            List<ValidationError> errors = JsonSchema.validate(
                    Map.of("type", "string", "pattern", pattern), "a");
            check(errors.size() == 1
                            && errors.get(0).message().startsWith("invalid pattern"),
                    "unsupported pattern accepted: " + pattern);
        }
        for (String raw : List.of(
                "[]", "{\"type\":42}", "{\"required\":true}",
                "{\"properties\":[]}", "{\"items\":false}",
                "{\"minimum\":\"x\"}", "{\"minLength\":1.5}",
                "{\"properties\":{\"absent\":{\"type\":42}}}")) {
            check(throwsSchema(raw), "malformed schema accepted: " + raw);
        }
        System.out.println("json schema ok");
    }

    private static boolean throwsSchema(String raw) {
        try {
            Map<String, Object> schema = Json.object(raw);
            JsonSchema.validate(schema, null);
            return false;
        } catch (IllegalArgumentException error) {
            return true;
        }
    }

    private static boolean valid(String pattern, Object data) {
        return JsonSchema.validate(
                Map.of("type", "string", "pattern", pattern), data).isEmpty();
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
