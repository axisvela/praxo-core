#include "kelivela.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "portable_clock.h"

static void set_error(PxArena *arena, const char **error, const char *message) {
    if (error != NULL) {
        *error = px_arena_strdup(arena, message);
    }
}

static char *join3(PxArena *arena, const char *a, const char *b, const char *c) {
    size_t length = strlen(a) + strlen(b) + strlen(c) + 1;
    char *out = px_arena_alloc(arena, length);
    if (out != NULL) {
        snprintf(out, length, "%s%s%s", a, b, c);
    }
    return out;
}

static char *url_encode(PxArena *arena, const char *text) {
    static const char *hex = "0123456789ABCDEF";
    size_t length = strlen(text);
    char *out = px_arena_alloc(arena, length * 3 + 1);
    if (out == NULL) {
        return NULL;
    }
    size_t cursor = 0;
    for (size_t index = 0; index < length; index++) {
        unsigned char value = (unsigned char)text[index];
        if ((value >= 'A' && value <= 'Z') || (value >= 'a' && value <= 'z') ||
                (value >= '0' && value <= '9') || value == '-' || value == '_' ||
                value == '.' || value == '~') {
            out[cursor++] = (char)value;
        } else {
            out[cursor++] = '%';
            out[cursor++] = hex[value >> 4];
            out[cursor++] = hex[value & 0x0F];
        }
    }
    out[cursor] = '\0';
    return out;
}

static char *base64_encode(PxArena *arena, const char *text) {
    static const char *alphabet =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t length = text == NULL ? 0 : strlen(text);
    char *out = px_arena_alloc(arena, ((length + 2) / 3) * 4 + 1);
    if (out == NULL) {
        return NULL;
    }
    size_t cursor = 0;
    for (size_t index = 0; index < length; index += 3) {
        unsigned char first = (unsigned char)text[index];
        unsigned char second = index + 1 < length ? (unsigned char)text[index + 1] : 0;
        unsigned char third = index + 2 < length ? (unsigned char)text[index + 2] : 0;
        out[cursor++] = alphabet[first >> 2];
        out[cursor++] = alphabet[((first & 0x03) << 4) | (second >> 4)];
        out[cursor++] = index + 1 < length
            ? alphabet[((second & 0x0F) << 2) | (third >> 6)] : '=';
        out[cursor++] = index + 2 < length ? alphabet[third & 0x3F] : '=';
    }
    out[cursor] = '\0';
    return out;
}

static int base64_value(char character) {
    if (character >= 'A' && character <= 'Z') return character - 'A';
    if (character >= 'a' && character <= 'z') return character - 'a' + 26;
    if (character >= '0' && character <= '9') return character - '0' + 52;
    if (character == '+') return 62;
    if (character == '/') return 63;
    return -1;
}

static char *base64_decode(PxArena *arena, const char *text) {
    size_t length = text == NULL ? 0 : strlen(text);
    char *out = px_arena_alloc(arena, length + 1);
    if (out == NULL) {
        return NULL;
    }
    size_t cursor = 0;
    unsigned int accumulator = 0;
    int bits = 0;
    for (size_t index = 0; index < length; index++) {
        char character = text[index];
        if (character == '=' || character == ' ' || character == '\t' ||
                character == '\n' || character == '\r') {
            continue;
        }
        int value = base64_value(character);
        if (value < 0) {
            return NULL;
        }
        accumulator = (accumulator << 6) | (unsigned int)value;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out[cursor++] = (char)((accumulator >> bits) & 0xFF);
        }
    }
    out[cursor] = '\0';
    return out;
}

static char *new_key(PxArena *arena) {
    char buffer[64];
    snprintf(buffer, sizeof(buffer), "%lld", px_now_ns());
    return px_arena_strdup(arena, buffer);
}

static void sleep_ms(int milliseconds) {
#if defined(_WIN32)
    Sleep((DWORD)milliseconds);
#else
    struct timespec value;
    value.tv_sec = milliseconds / 1000;
    value.tv_nsec = (long)(milliseconds % 1000) * 1000000L;
    nanosleep(&value, NULL);
#endif
}

static bool loopback_host(const char *host) {
    if (strncmp(host, "localhost", 9) == 0 &&
            (host[9] == '\0' || host[9] == ':' || host[9] == '/')) {
        return true;
    }
    if (strncmp(host, "[::1]", 5) == 0) {
        return true;
    }
    if (strncmp(host, "127.", 4) != 0) {
        return false;
    }
    for (const char *cursor = host; *cursor != '\0' && *cursor != ':' &&
            *cursor != '/'; cursor++) {
        if (!((*cursor >= '0' && *cursor <= '9') || *cursor == '.')) {
            return false;
        }
    }
    return true;
}

static bool validate_config(PxArena *arena, const PxKelivelaConfig *config,
        const char **error) {
    const char *endpoint = config->endpoint == NULL ? "" : config->endpoint;
    bool https = strncmp(endpoint, "https://", 8) == 0;
    bool http = strncmp(endpoint, "http://", 7) == 0;
    if (!https && !http) {
        set_error(arena, error,
            "kelivela: endpoint must use https or loopback http");
        return false;
    }
    if (http && !loopback_host(endpoint + 7)) {
        set_error(arena, error, "kelivela: plain http is limited to loopback");
        return false;
    }
    if (strchr(endpoint, '?') != NULL || strchr(endpoint, '#') != NULL) {
        set_error(arena, error,
            "kelivela: endpoint must not contain credentials, query, or fragment");
        return false;
    }
    const char *authority = strstr(endpoint, "://");
    if (authority != NULL) {
        authority += 3;
        const char *slash = strchr(authority, '/');
        size_t length = slash == NULL ? strlen(authority)
            : (size_t)(slash - authority);
        for (size_t index = 0; index < length; index++) {
            if (authority[index] == '@') {
                set_error(arena, error,
                    "kelivela: endpoint must not contain credentials, query, or fragment");
                return false;
            }
        }
    }
    if (config->token == NULL || config->token[0] == '\0' ||
            config->template_id == NULL || config->template_id[0] == '\0' ||
            config->template_version == NULL ||
            config->template_version[0] == '\0') {
        set_error(arena, error,
            "kelivela: token, template id and version are required");
        return false;
    }
    if (config->ttl_seconds <= 0 || config->ttl_seconds > 86400) {
        set_error(arena, error, "kelivela: ttl must be within (0, 86400]");
        return false;
    }
    if (strcmp(config->cleanup, "destroy") != 0 &&
            strcmp(config->cleanup, "detach") != 0) {
        set_error(arena, error,
            "kelivela: cleanup must be destroy or detach");
        return false;
    }
    if (config->capabilities == NULL || config->capability_count == 0) {
        set_error(arena, error,
            "kelivela: at least one capability is required");
        return false;
    }
    return true;
}

static char *build_url(PxArena *arena, const PxKelivelaConfig *config,
        const char *path, const char *query_key, const char *query_value) {
    size_t length = strlen(config->endpoint);
    while (length > 0 && config->endpoint[length - 1] == '/') {
        length--;
    }
    char *base = px_arena_alloc(arena, length + 1);
    if (base == NULL) {
        return NULL;
    }
    memcpy(base, config->endpoint, length);
    base[length] = '\0';
    char *url = join3(arena, base, "/sandbox/v1", path);
    if (url != NULL && query_key != NULL) {
        char *key = url_encode(arena, query_key);
        char *value = url_encode(arena, query_value == NULL ? "" : query_value);
        char *with_query = join3(arena, url, "?", key);
        url = join3(arena, with_query, "=", value);
    }
    return url;
}

static const char *error_code(const char *code) {
    if (code == NULL || code[0] == '\0') return "KELIVELA_HTTP";
    if (strcmp(code, "NOT_FOUND") == 0) return "KELIVELA_NOT_FOUND";
    if (strcmp(code, "PERMISSION_DENIED") == 0) return "KELIVELA_PERMISSION_DENIED";
    if (strcmp(code, "DEADLINE_EXCEEDED") == 0) return "KELIVELA_DEADLINE_EXCEEDED";
    if (strcmp(code, "CONFLICT") == 0) return "KELIVELA_CONFLICT";
    if (strcmp(code, "UNAUTHENTICATED") == 0) return "KELIVELA_UNAUTHENTICATED";
    if (strcmp(code, "INVALID_ARGUMENT") == 0) return "KELIVELA_INVALID_ARGUMENT";
    return "KELIVELA_ERROR";
}

static void response_error(PxArena *arena, int status, const char *body,
        const char **error) {
    const char *code = NULL;
    const char *message = NULL;
    if (body != NULL && body[0] != '\0') {
        PxValue *value = px_parse(arena, body);
        PxValue *failure = px_obj_get(value, "error");
        code = px_get_str(failure, "code");
        message = px_get_str(failure, "message");
    }
    char buffer[512];
    if (code == NULL || code[0] == '\0') {
        snprintf(buffer, sizeof(buffer), "%s: kelivela: HTTP %d",
            "KELIVELA_HTTP", status);
    } else {
        snprintf(buffer, sizeof(buffer), "%s: kelivela: %s: %s",
            error_code(code), code,
            message == NULL || message[0] == '\0' ? "request failed" : message);
    }
    set_error(arena, error, buffer);
}

static PxValue *request(PxArena *arena, const PxKelivelaConfig *config,
        const char *method, const char *path, const char *query_key,
        const char *query_value, PxValue *body, const char *idempotency_key,
        const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (config->transport == NULL) {
        set_error(arena, error,
            "kelivela: inject a transport; no HTTP client is bundled");
        return NULL;
    }
    char *url = build_url(arena, config, path, query_key, query_value);
    char *payload = body == NULL ? NULL : px_stringify(arena, body);
    if (url == NULL || (body != NULL && payload == NULL)) {
        set_error(arena, error, "kelivela: allocation failed");
        return NULL;
    }
    PxKelivelaResponse response = {0, NULL};
    if (!config->transport(method, url, config->token, idempotency_key,
            payload, config->transport_ctx, &response, error)) {
        return NULL;
    }
    if (response.status < 200 || response.status >= 300) {
        response_error(arena, response.status, response.body, error);
        return NULL;
    }
    if (response.body == NULL || response.body[0] == '\0') {
        return px_obj(arena);
    }
    PxValue *value = px_parse(arena, response.body);
    if (value == NULL) {
        set_error(arena, error, "kelivela: invalid response");
    }
    return value;
}

static PxValue *wait_sandbox(PxArena *arena, const PxKelivelaConfig *config,
        const char *id, long long timeout_ms, bool closed, const char **error) {
    long long deadline = px_now_ns() + timeout_ms * 1000000LL;
    char *encoded = url_encode(arena, id);
    char *path = join3(arena, "/sandboxes/", encoded, "");
    for (;;) {
        PxValue *value = request(arena, config, "GET", path, NULL, NULL,
            NULL, NULL, error);
        if (value == NULL) {
            return NULL;
        }
        const char *state = px_get_str(value, "state");
        bool terminal = closed
            ? (state != NULL && (strcmp(state, "closed") == 0 ||
               strcmp(state, "failed") == 0 ||
               strcmp(state, "cleanup_unknown") == 0))
            : (state != NULL && (strcmp(state, "ready") == 0 ||
               strcmp(state, "closed") == 0 ||
               strcmp(state, "failed") == 0 ||
               strcmp(state, "cleanup_unknown") == 0));
        if (terminal) {
            return value;
        }
        if (px_now_ns() >= deadline) {
            set_error(arena, error, "kelivela: timed out waiting for sandbox");
            return NULL;
        }
        sleep_ms(50);
    }
}

static PxValue *wait_operation(PxArena *arena, const PxKelivelaConfig *config,
        const char *id, long long timeout_ms, const char **error) {
    long long deadline = px_now_ns() + timeout_ms * 1000000LL;
    char *encoded = url_encode(arena, id);
    char *path = join3(arena, "/operations/", encoded, "");
    for (;;) {
        PxValue *value = request(arena, config, "GET", path, NULL, NULL,
            NULL, NULL, error);
        if (value == NULL) {
            return NULL;
        }
        const char *state = px_get_str(value, "state");
        if (state != NULL && (strcmp(state, "succeeded") == 0 ||
                strcmp(state, "failed") == 0 ||
                strcmp(state, "canceled") == 0 ||
                strcmp(state, "outcome_unknown") == 0)) {
            return value;
        }
        if (px_now_ns() >= deadline) {
            set_error(arena, error,
                "kelivela: timed out waiting for operation");
            return NULL;
        }
        sleep_ms(50);
    }
}

PxKelivelaConfig px_kelivela_config(const char *endpoint, const char *token,
        const char *template_id, const char *template_version,
        PxKelivelaTransport transport, void *ctx) {
    static const char *defaults[] = {
        "files.read", "files.write", "commands.execute",
    };
    PxKelivelaConfig config;
    config.endpoint = endpoint;
    config.token = token;
    config.template_id = template_id;
    config.template_version = template_version;
    config.ttl_seconds = 60;
    config.capabilities = defaults;
    config.capability_count = 3;
    config.network = "deny";
    config.isolation = "none";
    config.cleanup = "destroy";
    config.transport = transport;
    config.transport_ctx = ctx;
    return config;
}

bool px_kelivela_open(PxArena *arena, const PxKelivelaConfig *config,
        const char *idempotency_key, PxKelivelaSession *session,
        const char **error) {
    if (error != NULL) *error = NULL;
    if (config == NULL || session == NULL) {
        set_error(arena, error, "kelivela: config and session are required");
        return false;
    }
    if (!validate_config(arena, config, error)) return false;
    if (idempotency_key == NULL || idempotency_key[0] == '\0') {
        set_error(arena, error, "kelivela: idempotency key is required");
        return false;
    }
    PxValue *body = px_obj(arena);
    px_obj_set(arena, body, "templateId", px_str(arena, config->template_id));
    px_obj_set(arena, body, "templateVersion",
        px_str(arena, config->template_version));
    px_obj_set(arena, body, "ttlSeconds", px_num(arena, config->ttl_seconds));
    PxValue *capabilities = px_arr(arena);
    for (size_t index = 0; index < config->capability_count; index++) {
        px_arr_push(arena, capabilities, px_str(arena, config->capabilities[index]));
    }
    px_obj_set(arena, body, "capabilities", capabilities);
    PxValue *requirements = px_obj(arena);
    px_obj_set(arena, requirements, "network", px_str(arena, config->network));
    px_obj_set(arena, requirements, "isolation", px_str(arena, config->isolation));
    px_obj_set(arena, body, "requirements", requirements);
    PxValue *created = request(arena, config, "POST", "/sandboxes", NULL, NULL,
        body, idempotency_key, error);
    if (created == NULL) return false;
    const char *id = px_get_str(created, "id");
    if (id == NULL || id[0] == '\0') {
        set_error(arena, error, "kelivela: create response has no sandbox id");
        return false;
    }
    PxValue *sandbox = wait_sandbox(arena, config, id, 30000, false, error);
    if (sandbox == NULL) return false;
    const char *state = px_get_str(sandbox, "state");
    if (state == NULL || strcmp(state, "ready") != 0) {
        set_error(arena, error, "kelivela: sandbox is not ready");
        return false;
    }
    session->config = *config;
    session->id = id;
    session->sandbox = sandbox;
    return true;
}

bool px_kelivela_attach(PxArena *arena, const PxKelivelaConfig *config,
        const char *sandbox_id, PxKelivelaSession *session,
        const char **error) {
    if (error != NULL) *error = NULL;
    if (config == NULL || session == NULL) {
        set_error(arena, error, "kelivela: config and session are required");
        return false;
    }
    if (!validate_config(arena, config, error)) return false;
    if (sandbox_id == NULL || sandbox_id[0] == '\0') {
        set_error(arena, error, "kelivela: sandbox id is required");
        return false;
    }
    char *encoded = url_encode(arena, sandbox_id);
    char *path = join3(arena, "/sandboxes/", encoded, "/attach");
    PxValue *sandbox = request(arena, config, "POST", path, NULL, NULL,
        NULL, NULL, error);
    if (sandbox == NULL) return false;
    const char *id = px_get_str(sandbox, "id");
    session->config = *config;
    session->id = id == NULL || id[0] == '\0' ? sandbox_id : id;
    session->sandbox = sandbox;
    return true;
}

const char *px_kelivela_read(PxArena *arena, const PxKelivelaSession *session,
        const char *path, const char **error) {
    char *encoded = url_encode(arena, session->id);
    char *files = join3(arena, "/sandboxes/", encoded, "/files");
    PxValue *value = request(arena, &session->config, "GET", files, "path",
        path, NULL, NULL, error);
    if (value == NULL) return NULL;
    const char *content = px_get_str(value, "contentBase64");
    if (content == NULL) {
        set_error(arena, error, "kelivela: read response has no content");
        return NULL;
    }
    const char *decoded = base64_decode(arena, content);
    if (decoded == NULL) {
        set_error(arena, error, "kelivela: invalid base64 content");
    }
    return decoded;
}

PxValue *px_kelivela_write(PxArena *arena, const PxKelivelaSession *session,
        const char *path, const char *content, const char **error) {
    char *encoded = url_encode(arena, session->id);
    char *files = join3(arena, "/sandboxes/", encoded, "/files");
    PxValue *body = px_obj(arena);
    px_obj_set(arena, body, "contentBase64", px_str(arena,
        base64_encode(arena, content)));
    return request(arena, &session->config, "PUT", files, "path", path, body,
        NULL, error);
}

PxValue *px_kelivela_list(PxArena *arena, const PxKelivelaSession *session,
        const char *path, const char **error) {
    char *encoded = url_encode(arena, session->id);
    char *entries = join3(arena, "/sandboxes/", encoded, "/entries");
    PxValue *value = request(arena, &session->config, "GET", entries, "path",
        path, NULL, NULL, error);
    if (value == NULL) return NULL;
    PxValue *list = px_obj_get(value, "entries");
    return list == NULL || list->type != PX_ARR ? px_arr(arena) : list;
}

bool px_kelivela_delete(PxArena *arena, const PxKelivelaSession *session,
        const char *path, bool recursive, const char **error) {
    char *encoded = url_encode(arena, session->id);
    char *files = join3(arena, "/sandboxes/", encoded, "/files");
    char *target = join3(arena, files, "?path=", url_encode(arena, path));
    if (recursive) {
        target = join3(arena, target, "&recursive=true", "");
    }
    PxValue *value = request(arena, &session->config, "DELETE", target, NULL,
        NULL, NULL, NULL, error);
    return value != NULL;
}

PxValue *px_kelivela_execute(PxArena *arena, const PxKelivelaSession *session,
        const char *const *argv, size_t argc, const char *cwd,
        int timeout_ms, const char **error) {
    if (argc == 0) {
        set_error(arena, error, "kelivela: argv is required");
        return NULL;
    }
    char *encoded = url_encode(arena, session->id);
    char *operations = join3(arena, "/sandboxes/", encoded, "/operations");
    PxValue *body = px_obj(arena);
    px_obj_set(arena, body, "kind", px_str(arena, "command"));
    PxValue *values = px_arr(arena);
    for (size_t index = 0; index < argc; index++) {
        px_arr_push(arena, values, px_str(arena, argv[index]));
    }
    px_obj_set(arena, body, "argv", values);
    px_obj_set(arena, body, "timeoutMs", px_num(arena, timeout_ms));
    if (cwd != NULL && cwd[0] != '\0') {
        px_obj_set(arena, body, "dir", px_str(arena, cwd));
    }
    PxValue *operation = request(arena, &session->config, "POST", operations,
        NULL, NULL, body, new_key(arena), error);
    if (operation == NULL) return NULL;
    const char *id = px_get_str(operation, "id");
    if (id == NULL || id[0] == '\0') {
        set_error(arena, error, "kelivela: submit response has no operation id");
        return NULL;
    }
    PxValue *finished = wait_operation(arena, &session->config, id,
        (long long)timeout_ms + 5000, error);
    if (finished == NULL) return NULL;
    const char *state = px_get_str(finished, "state");
    if (state == NULL || strcmp(state, "succeeded") != 0) {
        set_error(arena, error, "kelivela: operation did not succeed");
        return NULL;
    }
    return finished;
}

bool px_kelivela_close(PxArena *arena, const PxKelivelaSession *session,
        PxValue **out, const char **error) {
    if (out != NULL) *out = session->sandbox;
    if (strcmp(session->config.cleanup, "detach") == 0) {
        return true;
    }
    char *encoded = url_encode(arena, session->id);
    char *path = join3(arena, "/sandboxes/", encoded, "/close");
    PxValue *value = request(arena, &session->config, "POST", path, NULL, NULL,
        NULL, new_key(arena), error);
    if (value == NULL) return false;
    PxValue *sandbox = wait_sandbox(arena, &session->config, session->id,
        30000, true, error);
    if (sandbox == NULL) return false;
    if (out != NULL) *out = sandbox;
    return true;
}

PxValue *px_kelivela_tools(PxArena *arena) {
    PxValue *tools = px_arr(arena);
    const char *names[] = {"fs.read", "fs.write", "fs.list", "fs.delete", "fs.execute"};
    const char *descriptions[] = {
        "Read a UTF-8 file from the remote sandbox.",
        "Write a UTF-8 file in the remote sandbox.",
        "List files in a remote sandbox directory.",
        "Delete a file or directory in the remote sandbox.",
        "Execute a command in the remote sandbox.",
    };
    const char *required[][3] = {
        {"path", NULL, NULL}, {"path", "content", NULL}, {NULL, NULL, NULL},
        {"path", NULL, NULL}, {"command", NULL, NULL},
    };
    for (size_t index = 0; index < 5; index++) {
        PxValue *spec = px_obj(arena);
        px_obj_set(arena, spec, "name", px_str(arena, names[index]));
        px_obj_set(arena, spec, "description", px_str(arena, descriptions[index]));
        PxValue *parameters = px_obj(arena);
        px_obj_set(arena, parameters, "type", px_str(arena, "object"));
        PxValue *required_values = px_arr(arena);
        for (size_t slot = 0; slot < 3 && required[index][slot] != NULL; slot++) {
            px_arr_push(arena, required_values,
                px_str(arena, required[index][slot]));
        }
        if (required_values->as.array.len > 0) {
            px_obj_set(arena, parameters, "required", required_values);
        }
        px_obj_set(arena, spec, "parameters", parameters);
        px_arr_push(arena, tools, spec);
    }
    return tools;
}

PxValue *px_kelivela_invoke(PxArena *arena, const PxKelivelaSession *session,
        const char *name, PxValue *arguments, const char **error) {
    if (name == NULL) {
        set_error(arena, error, "kelivela: tool name is required");
        return NULL;
    }
    const char *path = arguments == NULL ? NULL : px_get_str(arguments, "path");
    if (strcmp(name, "fs.read") == 0) {
        const char *content = px_kelivela_read(arena, session, path, error);
        if (content == NULL) return NULL;
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "path", px_str(arena, path));
        px_obj_set(arena, result, "content", px_str(arena, content));
        px_obj_set(arena, result, "bytes", px_num(arena, (double)strlen(content)));
        return result;
    }
    if (strcmp(name, "fs.write") == 0) {
        return px_kelivela_write(arena, session, path,
            arguments == NULL ? NULL : px_get_str(arguments, "content"), error);
    }
    if (strcmp(name, "fs.list") == 0) {
        PxValue *entries = px_kelivela_list(arena, session, path, error);
        if (entries == NULL) return NULL;
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "entries", entries);
        return result;
    }
    if (strcmp(name, "fs.delete") == 0) {
        bool recursive = arguments != NULL && px_get_bool(arguments, "recursive", false);
        if (!px_kelivela_delete(arena, session, path, recursive, error)) {
            return NULL;
        }
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "path", px_str(arena, path));
        px_obj_set(arena, result, "status", px_str(arena, "deleted"));
        return result;
    }
    if (strcmp(name, "fs.execute") == 0) {
        PxValue *command = arguments == NULL ? NULL : px_obj_get(arguments, "command");
        if (command == NULL || command->type != PX_ARR || command->as.array.len == 0) {
            set_error(arena, error, "kelivela: command is required");
            return NULL;
        }
        const char **argv = px_arena_alloc(arena,
            sizeof(const char *) * command->as.array.len);
        size_t argc = command->as.array.len;
        for (size_t index = 0; index < argc; index++) {
            PxValue *item = command->as.array.items[index];
            argv[index] = item->type == PX_STR ? item->as.string : "";
        }
        const char *cwd = arguments == NULL ? NULL : px_get_str(arguments, "cwd");
        int timeout_ms = arguments == NULL ? 30000
            : (int)px_get_num(arguments, "timeoutMs", 30000);
        PxValue *operation = px_kelivela_execute(arena, session, argv, argc,
            cwd, timeout_ms, error);
        if (operation == NULL) return NULL;
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "exitCode",
            px_num(arena, px_get_num(operation, "exitCode", 0)));
        px_obj_set(arena, result, "stdout",
            px_str(arena, px_get_str(operation, "stdout")));
        px_obj_set(arena, result, "stderr",
            px_str(arena, px_get_str(operation, "stderr")));
        return result;
    }
    set_error(arena, error, "kelivela: unknown tool");
    return NULL;
}
