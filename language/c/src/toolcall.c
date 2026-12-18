#include "toolcall.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

/* DeepSeek DSML delimiters use the full-width vertical bar U+FF5C (UTF-8
 * EF BD 9C). Broken into adjacent literals so the hex escapes stay two digits. */
#define DSML_MARK "<\xEF\xBD\x9C\xEF\xBD\x9C" "DSML" "\xEF\xBD\x9C\xEF\xBD\x9C"
#define DSML_PIPES "\xEF\xBD\x9C\xEF\xBD\x9C"

static bool is_space(char ch) {
    return ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';
}

static char *trim(char *text) {
    while (is_space(*text)) {
        text++;
    }
    char *end = text + strlen(text);
    while (end > text && is_space(end[-1])) {
        end--;
    }
    *end = '\0';
    return text;
}

static char *substring(PxArena *arena, const char *start, const char *end) {
    size_t size = (size_t)(end - start);
    char *out = px_arena_alloc(arena, size + 1);
    if (out == NULL) {
        return NULL;
    }
    memcpy(out, start, size);
    out[size] = '\0';
    return out;
}

static const char *find_last(const char *text, const char *needle) {
    const char *last = NULL;
    const char *cursor = text;
    while ((cursor = strstr(cursor, needle)) != NULL) {
        last = cursor;
        cursor += strlen(needle);
    }
    return last;
}

static char *trim_edges(char *text, const char *delims) {
    while (*text != '\0' && strchr(delims, *text) != NULL) {
        text++;
    }
    char *end = text + strlen(text);
    while (end > text && strchr(delims, end[-1]) != NULL) {
        end--;
    }
    *end = '\0';
    return text;
}

static PxValue *parse_json_value(PxArena *arena, const char *raw) {
    if (raw == NULL) {
        return NULL;
    }
    char *copy = px_arena_strdup(arena, raw);
    if (copy == NULL) {
        return NULL;
    }
    char *text = trim(copy);
    if (*text == '\0') {
        return NULL;
    }
    return px_parse(arena, text);
}

PxValue *px_parse_input_json(PxArena *arena, const char *raw) {
    if (raw == NULL) {
        return NULL;
    }
    char *copy = px_arena_strdup(arena, raw);
    PxValue *value = px_parse(arena, trim(copy));
    if (value != NULL && value->type == PX_OBJ) {
        return value;
    }
    size_t size = strlen(raw);
    char *escaped = px_arena_alloc(arena, size * 2 + 1);
    if (escaped == NULL) {
        return NULL;
    }
    size_t index = 0;
    for (size_t source = 0; source < size; source++) {
        if (raw[source] == '\\') {
            escaped[index++] = '\\';
        }
        escaped[index++] = raw[source];
    }
    escaped[index] = '\0';
    value = px_parse(arena, trim(escaped));
    return value != NULL && value->type == PX_OBJ ? value : NULL;
}

static PxToolCall *make_call(
    PxArena *arena, const char *name, PxValue *input) {
    PxToolCall *call = px_arena_alloc(arena, sizeof(PxToolCall));
    if (call == NULL) {
        return NULL;
    }
    call->name = px_arena_strdup(arena, name);
    call->input = input;
    return call;
}

static PxToolCall *parse_xml(PxArena *arena, const char *content) {
    const char *start = find_last(content, "<tool_call name=\"");
    if (start == NULL) {
        return NULL;
    }
    const char *name_start = start + strlen("<tool_call name=\"");
    const char *name_end = strchr(name_start, '"');
    if (name_end == NULL) {
        return NULL;
    }
    const char *body = strchr(name_end, '>');
    if (body == NULL) {
        return NULL;
    }
    const char *end = strstr(body, "</tool_call>");
    if (end == NULL) {
        return NULL;
    }
    char *name = substring(arena, name_start, name_end);
    PxValue *input = px_parse_input_json(
        arena, substring(arena, body + 1, end));
    if (input == NULL) {
        return NULL;
    }
    return make_call(arena, name, input);
}

static PxToolCall *parse_tag(PxArena *arena, const char *content) {
    const char *open = content;
    const char *name_start = NULL;
    const char *name_end = NULL;
    while ((open = strchr(open, '<')) != NULL) {
        const char *end = strchr(open, '>');
        if (open[1] != '/' && end != NULL) {
            char *candidate = substring(arena, open + 1, end);
            if (strchr(candidate, '.') != NULL) {
                name_start = open + 1;
                name_end = end;
            }
        }
        open++;
    }
    if (name_start == NULL) {
        return NULL;
    }
    const char *brace = strchr(name_end, '{');
    if (brace == NULL) {
        return NULL;
    }
    const char *end = strstr(brace, "</");
    if (end == NULL) {
        end = brace + strlen(brace);
    }
    char *name = substring(arena, name_start, name_end);
    PxValue *input = px_parse_input_json(arena, substring(arena, brace, end));
    if (input == NULL) {
        return NULL;
    }
    return make_call(arena, name, input);
}

static char *toolcall_next_line(char **cursor) {
    char *start = *cursor;
    if (start == NULL || *start == '\0') {
        *cursor = NULL;
        return NULL;
    }
    char *newline = strchr(start, '\n');
    if (newline != NULL) {
        *newline = '\0';
        *cursor = newline + 1;
    } else {
        *cursor = NULL;
    }
    return start;
}

static PxToolCall *parse_plain(PxArena *arena, const char *content) {
    char *copy = px_arena_strdup(arena, content);
    char *line_cursor = copy;
    char *line;
    while ((line = toolcall_next_line(&line_cursor)) != NULL) {
        char *text = trim(line);
        char *space = strchr(text, ' ');
        if (space != NULL && strchr(text, '.') != NULL && space > text) {
            *space = '\0';
            PxValue *input = px_parse_input_json(arena, space + 1);
            if (input != NULL) {
                return make_call(arena, text, input);
            }
        }
    }
    return NULL;
}

static PxToolCall *parse_dsml(PxArena *arena, const char *content) {
    if (strstr(content, DSML_MARK) == NULL) {
        return NULL;
    }
    if (strstr(content, DSML_MARK "tool_calls>") == NULL) {
        const char *open = strstr(content, DSML_MARK "tool_call name=\"");
        if (open == NULL) {
            return NULL;
        }
        const char *name_start = open + strlen(DSML_MARK "tool_call name=\"");
        const char *name_end = strchr(name_start, '"');
        if (name_end == NULL) {
            return NULL;
        }
        const char *body = strchr(name_end, '>');
        if (body == NULL) {
            return NULL;
        }
        const char *close = "</" DSML_PIPES "DSML" DSML_PIPES "tool_call>";
        const char *end = strstr(body, close);
        if (end == NULL) {
            return NULL;
        }
        char *name = substring(arena, name_start, name_end);
        char *raw = substring(arena, body + 1, end);
        if (name == NULL || raw == NULL) {
            return NULL;
        }
        PxValue *input = px_parse_input_json(arena, raw);
        if (input == NULL) {
            input = px_obj(arena);
            char *copy = px_arena_strdup(arena, raw);
            px_obj_set(arena, input, "content", px_str(arena, trim(copy)));
        }
        return make_call(arena, name, input);
    }
    const char *invoke = strstr(content, DSML_MARK "invoke name=\"");
    if (invoke == NULL) {
        return NULL;
    }
    const char *name_start = invoke + strlen(DSML_MARK "invoke name=\"");
    const char *name_end = strchr(name_start, '"');
    if (name_end == NULL) {
        return NULL;
    }
    char *name = substring(arena, name_start, name_end);
    if (name == NULL) {
        return NULL;
    }
    PxValue *input = px_obj(arena);
    const char *param_open = DSML_MARK "parameter name=\"";
    const char *param_close = "</" DSML_PIPES "DSML" DSML_PIPES "parameter>";
    const char *cursor = name_end;
    while ((cursor = strstr(cursor, param_open)) != NULL) {
        const char *key_start = cursor + strlen(param_open);
        const char *key_end = strchr(key_start, '"');
        if (key_end == NULL) {
            break;
        }
        const char *gt = strchr(key_end, '>');
        if (gt == NULL) {
            break;
        }
        const char *body_end = strstr(gt, param_close);
        if (body_end == NULL) {
            break;
        }
        char *key = substring(arena, key_start, key_end);
        char *raw = substring(arena, gt + 1, body_end);
        if (key == NULL || raw == NULL) {
            break;
        }
        PxValue *param = parse_json_value(arena, raw);
        if (param == NULL) {
            char *copy = px_arena_strdup(arena, raw);
            param = px_str(arena, trim(copy));
        }
        px_obj_set(arena, input, key, param);
        cursor = body_end + strlen(param_close);
    }
    return make_call(arena, name, input);
}

static PxToolCall *parse_invoke(PxArena *arena, const char *content) {
    if (strstr(content, "<tool_call_invoke>") == NULL) {
        return NULL;
    }
    const char *name_open = strstr(content, "<tool_name>");
    if (name_open == NULL) {
        return NULL;
    }
    const char *name_start = name_open + strlen("<tool_name>");
    const char *name_end = strstr(name_start, "</tool_name>");
    if (name_end == NULL) {
        return NULL;
    }
    PxValue *input = px_obj(arena);
    const char *params = strstr(content, "<parameters");
    if (params != NULL) {
        const char *tag_end = strchr(params, '>');
        const char *actual = strstr(params, "actual=\"");
        if (tag_end != NULL && actual != NULL && actual < tag_end) {
            const char *raw_start = actual + strlen("actual=\"");
            const char *raw_end = strchr(raw_start, '"');
            if (raw_end == NULL) {
                return NULL;
            }
            char *raw = substring(arena, raw_start, raw_end);
            if (raw == NULL) {
                return NULL;
            }
            char *write = raw;
            for (char *read = raw; *read != '\0'; read++) {
                if (read[0] == '\\' && read[1] == '"') {
                    *write++ = '"';
                    read++;
                } else {
                    *write++ = *read;
                }
            }
            *write = '\0';
            PxValue *parsed = px_parse_input_json(arena, raw);
            if (parsed == NULL) {
                return NULL;
            }
            input = parsed;
        } else if (tag_end != NULL) {
            const char *brace = strchr(tag_end, '{');
            const char *close = strstr(tag_end, "</parameters>");
            if (brace != NULL && close != NULL && brace < close) {
                PxValue *parsed =
                    px_parse_input_json(arena, substring(arena, brace, close));
                if (parsed == NULL) {
                    return NULL;
                }
                input = parsed;
            }
        }
    }
    char *name = substring(arena, name_start, name_end);
    if (name == NULL) {
        return NULL;
    }
    return make_call(arena, trim(name), input);
}

static PxToolCall *parse_todo(PxArena *arena, const char *content) {
    const char *open = strstr(content, "<todo_");
    if (open == NULL) {
        return NULL;
    }
    const char *name_start = open + strlen("<todo_");
    const char *name_end = strchr(name_start, '>');
    if (name_end == NULL) {
        return NULL;
    }
    const char *body = name_end + 1;
    const char *close = strstr(body, "</todo_");
    if (close == NULL) {
        return NULL;
    }
    char *action = substring(arena, name_start, name_end);
    char *raw = substring(arena, body, close);
    if (action == NULL || raw == NULL) {
        return NULL;
    }
    char *name = px_arena_alloc(arena, strlen("todo.") + strlen(action) + 1);
    if (name == NULL) {
        return NULL;
    }
    strcpy(name, "todo.");
    strcat(name, action);
    char *trimmed = px_arena_strdup(arena, raw);
    PxValue *input = px_parse_input_json(arena, trimmed);
    if (input == NULL) {
        input = px_obj(arena);
        px_obj_set(arena, input, "content", px_str(arena, trim(trimmed)));
    }
    return make_call(arena, name, input);
}

static PxToolCall *parse_skill_install(PxArena *arena, const char *content) {
    const char *open = strstr(content, "<skill.install");
    if (open == NULL) {
        return NULL;
    }
    const char *attrs_start = open + strlen("<skill.install");
    const char *attrs_end = strchr(attrs_start, '>');
    if (attrs_end == NULL) {
        return NULL;
    }
    const char *body = attrs_end + 1;
    const char *close = strstr(body, "</skill.install>");
    if (close == NULL) {
        return NULL;
    }
    char *attrs = substring(arena, attrs_start, attrs_end);
    if (attrs == NULL) {
        return NULL;
    }
    PxValue *input = px_obj(arena);
    char *cursor = attrs;
    while (*cursor != '\0') {
        while (*cursor == ' ') {
            cursor++;
        }
        if (*cursor == '\0') {
            break;
        }
        char *end = strchr(cursor, ' ');
        if (end != NULL) {
            *end = '\0';
        }
        char *eq = strchr(cursor, '=');
        if (eq != NULL) {
            *eq = '\0';
            char *key = trim_edges(cursor, "\"");
            char *value = trim_edges(eq + 1, " \"\\");
            px_obj_set(arena, input, key, px_str(arena, value));
        }
        if (end == NULL) {
            break;
        }
        cursor = end + 1;
    }
    const char *url = px_get_str(input, "url");
    if (url == NULL || url[0] == '\0') {
        char *copy = px_arena_strdup(arena, substring(arena, body, close));
        px_obj_set(arena, input, "name", px_str(arena, trim(copy)));
    }
    return make_call(arena, "skill.install", input);
}

PxToolCall *px_parse_toolcall(PxArena *arena, const char *content) {
    if (content == NULL) {
        return NULL;
    }
    PxValue *value = px_parse(arena, content);
    if (value != NULL && value->type == PX_OBJ
            && px_get_str(value, "name") != NULL) {
        PxValue *input = px_obj_get(value, "input");
        if (input == NULL || input->type != PX_OBJ) {
            input = px_obj(arena);
        }
        return make_call(arena, px_get_str(value, "name"), input);
    }
    PxToolCall *call = parse_dsml(arena, content);
    if (call != NULL) {
        return call;
    }
    call = parse_xml(arena, content);
    if (call != NULL) {
        return call;
    }
    call = parse_invoke(arena, content);
    if (call != NULL) {
        return call;
    }
    call = parse_tag(arena, content);
    if (call != NULL) {
        return call;
    }
    call = parse_todo(arena, content);
    if (call != NULL) {
        return call;
    }
    call = parse_skill_install(arena, content);
    if (call != NULL) {
        return call;
    }
    return parse_plain(arena, content);
}

char *px_strip_toolcall(PxArena *arena, const char *content) {
    char *out = px_arena_strdup(arena, content == NULL ? "" : content);
    while (true) {
        char *start = strstr(out, "<tool_call ");
        if (start == NULL) {
            break;
        }
        char *end = strstr(start, "</tool_call>");
        if (end == NULL) {
            *start = '\0';
            break;
        }
        memmove(start, end + strlen("</tool_call>"),
                strlen(end + strlen("</tool_call>")) + 1);
    }
    return trim(out);
}
