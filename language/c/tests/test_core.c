#include "jsonschema.h"
#include "plugin.h"
#include "praxo.h"
#include "toolcall.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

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
