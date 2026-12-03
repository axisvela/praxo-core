#include "kelivela.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    char method[16];
    char url[512];
    char auth[128];
    char key[128];
    char body[8192];
} Capture;

static Capture captures[64];
static int capture_count;
static int fake_status;
static const char *fake_error;
static char stored_base64[4096];
static bool sandbox_closed;

static bool ends_with(const char *text, const char *suffix) {
    size_t text_length = strlen(text);
    size_t suffix_length = strlen(suffix);
    return text_length >= suffix_length &&
        strcmp(text + text_length - suffix_length, suffix) == 0;
}

static Capture *capture_request(const char *method, const char *url,
        const char *authorization, const char *idempotency_key,
        const char *body) {
    Capture *capture = &captures[capture_count < 64 ? capture_count : 63];
    snprintf(capture->method, sizeof(capture->method), "%s", method);
    snprintf(capture->url, sizeof(capture->url), "%s", url);
    snprintf(capture->auth, sizeof(capture->auth), "%s",
        authorization == NULL ? "" : authorization);
    snprintf(capture->key, sizeof(capture->key), "%s",
        idempotency_key == NULL ? "" : idempotency_key);
    snprintf(capture->body, sizeof(capture->body), "%s",
        body == NULL ? "" : body);
    if (capture_count < 64) capture_count++;
    return capture;
}

static bool fake_transport(const char *method, const char *url,
        const char *authorization, const char *idempotency_key,
        const char *body, void *ctx, PxKelivelaResponse *response,
        const char **error) {
    PxArena *arena = (PxArena *)ctx;
    capture_request(method, url, authorization, idempotency_key, body);
    if (fake_status != 0) {
        response->status = fake_status;
        response->body = fake_error;
        return true;
    }
    response->status = 200;
    response->body = "{}";
    if (strcmp(method, "POST") == 0 && ends_with(url, "/sandboxes")) {
        response->status = 201;
        response->body = "{\"id\":\"sbx-1\",\"state\":\"creating\"}";
        return true;
    }
    if (strcmp(method, "GET") == 0 && ends_with(url, "/sandboxes/sbx-1")) {
        response->body = sandbox_closed
            ? "{\"id\":\"sbx-1\",\"state\":\"closed\"}"
            : "{\"id\":\"sbx-1\",\"state\":\"ready\"}";
        return true;
    }
    if (strcmp(method, "POST") == 0 && strstr(url, "/sbx-3/attach") != NULL) {
        response->body = "{\"id\":\"sbx-3\",\"state\":\"ready\"}";
        return true;
    }
    if (strcmp(method, "PUT") == 0 && strstr(url, "/files") != NULL) {
        PxValue *value = px_parse(arena, body);
        const char *content = px_get_str(value, "contentBase64");
        snprintf(stored_base64, sizeof(stored_base64), "%s",
            content == NULL ? "" : content);
        response->body =
            "{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"version\":\"1\"}";
        return true;
    }
    if (strcmp(method, "GET") == 0 && strstr(url, "/files") != NULL) {
        static char body_buffer[8192];
        snprintf(body_buffer, sizeof(body_buffer),
            "{\"path\":\"notes.txt\",\"contentBase64\":\"%s\"}", stored_base64);
        response->body = body_buffer;
        return true;
    }
    if (strcmp(method, "DELETE") == 0 && strstr(url, "/files") != NULL) {
        stored_base64[0] = '\0';
        response->status = 204;
        response->body = "";
        return true;
    }
    if (strcmp(method, "GET") == 0 && strstr(url, "/entries") != NULL) {
        response->body =
            "{\"entries\":[{\"path\":\"notes.txt\",\"name\":\"notes.txt\"}]}";
        return true;
    }
    if (strcmp(method, "POST") == 0 && strstr(url, "/operations") != NULL) {
        response->status = 201;
        response->body = "{\"id\":\"op-1\",\"state\":\"queued\"}";
        return true;
    }
    if (strcmp(method, "GET") == 0 && strstr(url, "/operations/op-1") != NULL) {
        response->body = "{\"id\":\"op-1\",\"state\":\"succeeded\","
            "\"exitCode\":0,\"stdout\":\"ok\",\"stderr\":\"\"}";
        return true;
    }
    if (strcmp(method, "POST") == 0 && strstr(url, "/close") != NULL) {
        sandbox_closed = true;
        response->body = "{\"id\":\"sbx-1\",\"state\":\"closing\"}";
        return true;
    }
    response->status = 404;
    response->body = "{\"error\":{\"code\":\"NOT_FOUND\"}}";
    (void)error;
    return true;
}

static Capture *find_capture(const char *method, const char *suffix) {
    for (int index = 0; index < capture_count; index++) {
        if (strcmp(captures[index].method, method) == 0 &&
                strstr(captures[index].url, suffix) != NULL) {
            return &captures[index];
        }
    }
    return NULL;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);
    const char *error = NULL;
    PxKelivelaConfig config = px_kelivela_config(
        "https://kelivela.test", "token", "reference", "1",
        fake_transport, &arena);
    PxKelivelaSession session;
    assert(px_kelivela_open(&arena, &config, "create-1", &session, &error));
    assert(error == NULL);
    assert(strcmp(session.id, "sbx-1") == 0);

    Capture *create = find_capture("POST", "/sandboxes");
    assert(create != NULL && strstr(create->url, "/attach") == NULL);
    assert(strcmp(create->auth, "token") == 0);
    assert(strcmp(create->key, "create-1") == 0);
    assert(strcmp(create->url,
        "https://kelivela.test/sandbox/v1/sandboxes") == 0);
    PxValue *created = px_parse(&arena, create->body);
    assert(strcmp(px_get_str(created, "templateId"), "reference") == 0);
    assert(px_obj_get(created, "capabilities")->as.array.len == 3);
    assert(strcmp(px_get_str(
        px_obj_get(created, "requirements"), "network"), "deny") == 0);

    PxValue *tools = px_kelivela_tools(&arena);
    assert(tools->type == PX_ARR && tools->as.array.len == 5);

    PxValue *written = px_kelivela_invoke(&arena, &session, "fs.write",
        px_parse(&arena, "{\"path\":\"notes.txt\",\"content\":\"hello\"}"),
        &error);
    assert(written != NULL && error == NULL);
    assert(strcmp(px_get_str(written, "version"), "1") == 0);
    PxValue *read = px_kelivela_invoke(&arena, &session, "fs.read",
        px_parse(&arena, "{\"path\":\"notes.txt\"}"), &error);
    if (read == NULL) {
        fprintf(stderr, "read failed: %s\n", error == NULL ? "" : error);
    }
    assert(read != NULL);
    assert(strcmp(px_get_str(read, "content"), "hello") == 0);
    PxValue *listed = px_kelivela_invoke(&arena, &session, "fs.list",
        px_parse(&arena, "{}"), &error);
    assert(listed != NULL);
    assert(px_obj_get(listed, "entries")->as.array.len == 1);
    PxValue *executed = px_kelivela_invoke(&arena, &session, "fs.execute",
        px_parse(&arena, "{\"command\":[\"echo\",\"ok\"]}"), &error);
    assert(executed != NULL);
    assert(strcmp(px_get_str(executed, "stdout"), "ok") == 0);
    PxValue *deleted = px_kelivela_invoke(&arena, &session, "fs.delete",
        px_parse(&arena, "{\"path\":\"notes.txt\"}"), &error);
    assert(deleted != NULL);
    assert(strcmp(px_get_str(deleted, "status"), "deleted") == 0);
    assert(stored_base64[0] == '\0');

    Capture *submit = find_capture("POST", "/operations");
    assert(submit != NULL && submit->key[0] != '\0');

    PxValue *closed = NULL;
    assert(px_kelivela_close(&arena, &session, &closed, &error));
    assert(closed != NULL);
    assert(strcmp(px_get_str(closed, "state"), "closed") == 0);
    Capture *close = find_capture("POST", "/close");
    assert(close != NULL && close->key[0] != '\0');
    assert(atoll(close->key) > 0);

    fake_status = 403;
    fake_error = "{\"error\":{\"code\":\"PERMISSION_DENIED\","
        "\"message\":\"denied\"}}";
    assert(!px_kelivela_open(&arena, &config, "key", &session, &error));
    assert(strstr(error, "PERMISSION_DENIED") != NULL);
    fake_status = 0;

    int calls_before = capture_count;
    PxKelivelaConfig invalid = px_kelivela_config("http://example.com",
        "token", "reference", "1", fake_transport, &arena);
    assert(!px_kelivela_open(&arena, &invalid, "key", &session, &error));
    assert(strstr(error, "loopback") != NULL);
    assert(capture_count == calls_before);

    sandbox_closed = false;
    PxKelivelaConfig detach = px_kelivela_config("https://kelivela.test",
        "token", "reference", "1", fake_transport, &arena);
    detach.cleanup = "detach";
    assert(px_kelivela_open(&arena, &detach, "create-2", &session, &error));
    int after_open = capture_count;
    assert(px_kelivela_close(&arena, &session, &closed, &error));
    assert(capture_count == after_open);

    PxKelivelaSession attached;
    assert(px_kelivela_attach(&arena, &config, "sbx-3", &attached, &error));
    assert(strcmp(attached.id, "sbx-3") == 0);

    printf("C KELIVELA adapter tests passed\n");
    px_arena_free(&arena);
    return 0;
}
