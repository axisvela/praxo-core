#include "jsonschema.h"
#include "plugin.h"
#include "praxo.h"
#include "toolcall.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static int pattern_error_count(PxArena *arena, const char *pattern,
        const char *value) {
    PxValue *schema = px_obj(arena);
    px_obj_set(arena, schema, "type", px_str(arena, "string"));
    px_obj_set(arena, schema, "pattern", px_str(arena, pattern));
    PxValue *errors = px_arr(arena);
    px_schema_validate(arena, schema, px_str(arena, value), "$", errors);
    return (int)errors->as.array.len;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);

    PxValue *object = px_parse(&arena, "{\"a\":1}");
    assert(object != NULL);
    assert(object->type == PX_OBJ);
    assert(px_get_num(object, "a", 0) == 1);

    PxToolCall *call = px_parse_toolcall(
        &arena, "<echo.echo>{\"text\":\"hi\"}</echo.echo>");
    assert(call != NULL);
    assert(strcmp(call->name, "echo.echo") == 0);
    assert(strcmp(px_get_str(call->input, "text"), "hi") == 0);

    PxToolCall *dsml = px_parse_toolcall(
        &arena,
        "<\xEF\xBD\x9C\xEF\xBD\x9C" "DSML" "\xEF\xBD\x9C\xEF\xBD\x9C"
        "tool_call name=\"echo.echo\">{\"text\":\"hi\"}</"
        "\xEF\xBD\x9C\xEF\xBD\x9C" "DSML" "\xEF\xBD\x9C\xEF\xBD\x9C" "tool_call>");
    assert(dsml != NULL);
    assert(strcmp(dsml->name, "echo.echo") == 0);
    assert(strcmp(px_get_str(dsml->input, "text"), "hi") == 0);

    PxToolCall *invoke = px_parse_toolcall(
        &arena,
        "<tool_call_invoke><tool_name>echo.echo</tool_name>"
        "<parameters>{\"text\":\"hi\"}</parameters></tool_call_invoke>");
    assert(invoke != NULL);
    assert(strcmp(invoke->name, "echo.echo") == 0);
    assert(strcmp(px_get_str(invoke->input, "text"), "hi") == 0);

    PxToolCall *todo = px_parse_toolcall(
        &arena, "<todo_write>{\"content\":\"ship\"}</todo_write>");
    assert(todo != NULL);
    assert(strcmp(todo->name, "todo.write") == 0);
    assert(strcmp(px_get_str(todo->input, "content"), "ship") == 0);

    PxToolCall *skill = px_parse_toolcall(
        &arena,
        "<skill.install url=\"https://example.com/skill.tar.gz\">demo"
        "</skill.install>");
    assert(skill != NULL);
    assert(strcmp(skill->name, "skill.install") == 0);
    assert(strcmp(px_get_str(skill->input, "url"),
                  "https://example.com/skill.tar.gz") == 0);

    PxValue *schema = px_parse(
        &arena,
        "{\"type\":\"object\",\"required\":[\"name\"]}");
    PxValue *data = px_parse(&arena, "{\"name\":\"ok\"}");
    PxValue *errors = px_arr(&arena);
    px_schema_validate(&arena, schema, data, "$", errors);
    assert(errors->as.array.len == 0);

    PxValue *integer = px_parse(&arena, "{\"type\":\"integer\"}");
    PxValue *integer_errors = px_arr(&arena);
    px_schema_validate(&arena, integer, px_parse(&arena, "2.5"), "$", integer_errors);
    assert(integer_errors->as.array.len == 1);
    PxValue *unicode_schema = px_parse(&arena, "{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}");
    PxValue *unicode_errors = px_arr(&arena);
    px_schema_validate(&arena, unicode_schema, px_str(&arena, "你好"), "$", unicode_errors);
    assert(unicode_errors->as.array.len == 0);
    PxValue *short_errors = px_arr(&arena);
    px_schema_validate(&arena, unicode_schema, px_str(&arena, "你"), "$", short_errors);
    assert(short_errors->as.array.len == 1);

    PxValue *untyped_enum = px_parse(&arena,
        "{\"enum\":[\"a\",null,{\"x\":1},[1]]}");
    PxValue *enum_errors = px_arr(&arena);
    px_schema_validate(&arena, untyped_enum, px_str(&arena, "a"), "$", enum_errors);
    px_schema_validate(&arena, untyped_enum, px_null(&arena), "$", enum_errors);
    px_schema_validate(&arena, untyped_enum, px_parse(&arena, "{\"x\":1.0}"), "$", enum_errors);
    px_schema_validate(&arena, untyped_enum, px_parse(&arena, "[1.0]"), "$", enum_errors);
    assert(enum_errors->as.array.len == 0);
    px_schema_validate(&arena, untyped_enum, px_str(&arena, "b"), "$", enum_errors);
    assert(enum_errors->as.array.len == 1);
    PxValue *empty_enum = px_parse(&arena, "{\"enum\":[]}");
    PxValue *empty_enum_errors = px_arr(&arena);
    px_schema_validate(&arena, empty_enum, px_str(&arena, "b"), "$", empty_enum_errors);
    assert(empty_enum_errors->as.array.len == 0);
    PxValue *number_enum = px_parse(&arena, "{\"type\":\"number\",\"enum\":[1]}");
    PxValue *number_enum_errors = px_arr(&arena);
    px_schema_validate(&arena, number_enum, px_parse(&arena, "1.0"), "$", number_enum_errors);
    assert(number_enum_errors->as.array.len == 0);
    PxValue *object_enum = px_parse(&arena, "{\"type\":\"object\",\"enum\":[{\"x\":1}]}");
    PxValue *object_enum_errors = px_arr(&arena);
    px_schema_validate(&arena, object_enum, px_parse(&arena, "{\"x\":1.0}"), "$", object_enum_errors);
    assert(object_enum_errors->as.array.len == 0);
    PxValue *digit_schema = px_parse(&arena, "{\"type\":\"string\",\"pattern\":\"^\\\\d+$\"}");
    PxValue *pattern_errors = px_arr(&arena);
    px_schema_validate(&arena, digit_schema, px_str(&arena, "123"), "$", pattern_errors);
    assert(pattern_errors->as.array.len == 0);
    px_schema_validate(&arena, digit_schema, px_str(&arena, "abc"), "$", pattern_errors);
    assert(pattern_errors->as.array.len == 1);
    PxValue *class_schema = px_parse(&arena, "{\"type\":\"string\",\"pattern\":\"^[a-z]+[0-9]?$\"}");
    PxValue *class_errors = px_arr(&arena);
    px_schema_validate(&arena, class_schema, px_str(&arena, "abc2"), "$", class_errors);
    assert(class_errors->as.array.len == 0);
    PxValue *search_schema = px_parse(&arena, "{\"type\":\"string\",\"pattern\":\"a\"}");
    PxValue *search_errors = px_arr(&arena);
    px_schema_validate(&arena, search_schema, px_str(&arena, "ba"), "$", search_errors);
    assert(search_errors->as.array.len == 0);
    PxValue *invalid_schema = px_parse(&arena, "{\"type\":\"string\",\"pattern\":\"(\"}");
    PxValue *invalid_errors = px_arr(&arena);
    px_schema_validate(&arena, invalid_schema, px_str(&arena, "a"), "$", invalid_errors);
    assert(invalid_errors->as.array.len == 1);
    assert(pattern_error_count(&arena, "^a+$", "aaa") == 0);
    assert(pattern_error_count(&arena, "^a+$", "aaa\n") == 1);
    assert(pattern_error_count(&arena, "^.$", "\xF0\x9F\x98\x80") == 0);
    assert(pattern_error_count(&arena, "^.$", "\n") == 1);
    assert(pattern_error_count(&arena, "^\\d+$", "123") == 0);
    assert(pattern_error_count(&arena, "^\\d+$", "\xD9\xA3") == 1);
    assert(pattern_error_count(&arena, "^\\w+$", "abc_1") == 0);
    assert(pattern_error_count(&arena, "^\\w+$", "caf\xC3\xA9") == 1);
    assert(pattern_error_count(&arena, "^\\W+$", "\xC3\xA9\xE4\xBD\xA0") == 0);
    assert(pattern_error_count(&arena, "^\\s+$", " \t\n\f\r") == 0);
    assert(pattern_error_count(&arena, "^\\s+$", "\xC2\xA0") == 1);
    assert(pattern_error_count(&arena, "^\\bfoo\\b$", "foo") == 0);
    assert(pattern_error_count(&arena, "^\\bfoo\\b$", "\xC3\xA9" "foo") == 1);
    assert(pattern_error_count(&arena, "^\\x41$", "A") == 0);
    assert(pattern_error_count(&arena, "^a+a+a+b$", "aaab") == 0);
    assert(pattern_error_count(&arena, "^(foo|bar)+$", "foobar") == 0);
    assert(pattern_error_count(&arena, "^(ab+c)+$", "abbcabc") == 0);
    assert(pattern_error_count(&arena, "(a+)+$", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(a*)*", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(a|a)+$", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(a|aa)+$", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(a?)+", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(\\w+|\\d+)+$", "aaaa") == 1);
    assert(pattern_error_count(&arena, "a+a+a+a+b", "aaaa") == 1);
    assert(pattern_error_count(&arena, "(a{2,3})+", "aaaa") == 1);
    assert(pattern_error_count(&arena, "a(?=b)", "a") == 1);
    assert(pattern_error_count(&arena, "(?<=a)b", "b") == 1);
    assert(pattern_error_count(&arena, "(a)\\1", "aa") == 1);
    assert(pattern_error_count(&arena, "(?i)a", "a") == 1);
    assert(pattern_error_count(&arena, "a++", "a") == 1);
    assert(pattern_error_count(&arena, "\\q", "q") == 1);
    assert(pattern_error_count(&arena, "\\p{L}", "a") == 1);
    assert(pattern_error_count(&arena, "\\A", "a") == 1);
    assert(pattern_error_count(&arena, "a\\z", "a") == 1);
    assert(pattern_error_count(&arena, "\\x{41}", "A") == 1);
    assert(pattern_error_count(&arena, "a{1001}", "a") == 1);
    assert(pattern_error_count(&arena, "a**", "a") == 1);
    assert(pattern_error_count(&arena, "(?:a", "a") == 1);
    assert(pattern_error_count(&arena, "a)", "a") == 1);
    assert(pattern_error_count(&arena, "[abc", "a") == 1);
    assert(pattern_error_count(&arena, "[]", "a") == 1);
    assert(pattern_error_count(&arena, "[^]", "a") == 1);
    assert(pattern_error_count(&arena, "(a|", "a") == 1);
    assert(pattern_error_count(&arena, "\\", "a") == 1);
    assert(pattern_error_count(&arena, "[\\D]", "1") == 1);
    assert(pattern_error_count(&arena, "[\\b]", "b") == 1);
    assert(pattern_error_count(&arena, "a{3,2}", "a") == 1);
    assert(pattern_error_count(&arena, "a{,2}", "a") == 1);
    char many_a[1001];
    memset(many_a, 'a', 1000);
    many_a[1000] = '\0';
    assert(pattern_error_count(&arena, "^a{1,1000}$", many_a) == 0);
    PxValue *max_zero_schema = px_parse(&arena, "{\"type\":\"number\",\"maximum\":0}");
    PxValue *max_zero_errors = px_arr(&arena);
    px_schema_validate(&arena, max_zero_schema, px_parse(&arena, "5"),
        "$", max_zero_errors);
    assert(max_zero_errors->as.array.len == 0);
    PxValue *malformed = px_parse(&arena, "{\"properties\":[]}");
    PxValue *malformed_errors = px_arr(&arena);
    px_schema_validate(&arena, malformed, px_parse(&arena, "{}"),
        "$", malformed_errors);
    assert(malformed_errors->as.array.len == 1);

    PxValue *manifest = px_parse(
        &arena,
        "{\"schemaVersion\":1,\"id\":\"com.example.echo\","
        "\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\","
        "\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},"
        "\"protocol\":\"jsonrpc-2\",\"capabilities\":[],"
        "\"permissions\":{},\"limits\":{},\"health\":{},"
        "\"isolation\":\"process\"}");
    const char *id = NULL;
    const char *kind = NULL;
    assert(px_plugin_validate(manifest, &id, &kind));
    assert(strcmp(id, "com.example.echo") == 0);

    PxValue *bad_schema = px_parse(
        &arena, "{\"type\":\"object\",\"required\":[1]}");
    PxValue *bad_errors = px_arr(&arena);
    px_schema_validate(&arena, bad_schema, px_parse(&arena, "{}"), "$",
        bad_errors);
    assert(bad_errors->as.array.len == 1);

    PxValue *bad_manifest = px_parse(
        &arena,
        "{\"schemaVersion\":1,\"id\":\"com.example.echo\","
        "\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\","
        "\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},"
        "\"protocol\":\"jsonrpc-2\",\"capabilities\":[\"x\",null],"
        "\"permissions\":{},\"limits\":{},\"health\":{},"
        "\"isolation\":\"process\"}");
    const char *bad_id = NULL;
    const char *bad_kind = NULL;
    assert(!px_plugin_validate(bad_manifest, &bad_id, &bad_kind));

    px_arena_free(&arena);
    printf("C core tests passed\n");
    return 0;
}
