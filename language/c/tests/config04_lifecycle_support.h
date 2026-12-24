#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include "praxo_config04.h"

#if defined(_WIN32)
#include <windows.h>
#else
#include <time.h>
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    char binding[64];
    void *state;
} C4Transport;

typedef struct {
    PxValue *doc;
    char events[128][96];
    int event_count;
    int opens;
    int closes;
    int remote_close_calls;
    int model_factories;
    int model_calls;
    int tool_calls;
    int installs;
    int activates;
    int cleanups;
    bool model_fail;
    bool tool_fail;
    bool policy_fail;
    bool absent_other;
    bool wrong_id_other;
    bool empty_caps_other;
    bool fail_plan;
    bool fail_verify;
    bool borrowed_remote;
    bool partial_other;
    bool remote_close_fail;
    bool remote_close_sleep;
    bool no_lifecycle;
    int script_step;
    C4Transport remote_transport;
    C4Transport other_transport;
} C4Lifecycle;

static void record(C4Lifecycle *state, const char *text) {
    assert(state->event_count < 128);
    snprintf(state->events[state->event_count++], 96, "%s", text);
}

static char *upgrade04(const char *raw) {
    const char *from = "\"contractVersion\": \"0.3.0\"";
    const char *to = "\"contractVersion\": \"0.4.0\"";
    size_t len = strlen(raw);
    size_t from_len = strlen(from);
    size_t to_len = strlen(to);
    size_t count = 0;
    for (const char *cursor = raw; (cursor = strstr(cursor, from)) != NULL;
            cursor += from_len) {
        count++;
    }
    char *out = malloc(len + count * (to_len - from_len) + 1);
    assert(out != NULL);
    size_t used = 0;
    const char *cursor = raw;
    const char *next;
    while ((next = strstr(cursor, from)) != NULL) {
        size_t chunk = (size_t)(next - cursor);
        memcpy(out + used, cursor, chunk);
        used += chunk;
        memcpy(out + used, to, to_len);
        used += to_len;
        cursor = next + from_len;
    }
    size_t rest = strlen(cursor);
    memcpy(out + used, cursor, rest);
    out[used + rest] = '\0';
    return out;
}

static char *repo_file(const char *relative) {
    char *root = px_repo_root();
    assert(root != NULL);
    size_t n = strlen(root) + strlen(relative) + 2;
    char *path = malloc(n);
    snprintf(path, n, "%s/%s", root, relative);
    free(root);
    char *text = px_read_file(path);
    free(path);
    assert(text != NULL);
    return text;
}

static PxValue *lifecycle_document(PxArena *arena, bool extensions) {
    char *raw = repo_file("spec/proposals/portable-config/valid/with-mcp-servers.json");
    char *upgraded = upgrade04(raw);
    free(raw);
    PxValue *doc = px_parse(arena, upgraded);
    free(upgraded);
    assert(doc != NULL);
    PxValue *servers = px_obj_get(doc, "mcpServers");
    PxValue *second = px_obj(arena);
    px_obj_set(arena, second, "id", px_str(arena, "calendar.secondary.v1"));
    px_obj_set(arena, second, "transport", px_str(arena, "host-bound"));
    px_obj_set(arena, second, "binding", px_str(arena, "calendar.other.v1"));
    PxValue *caps = px_arr(arena);
    px_arr_push(arena, caps, px_str(arena, "tools.list"));
    px_obj_set(arena, second, "capabilities", caps);
    px_obj_set(arena, second, "required", px_bool(arena, true));
    px_arr_push(arena, servers, second);
    if (extensions) {
        char *ext_raw = repo_file("spec/proposals/portable-config/valid/with-extensions.json");
        char *ext_up = upgrade04(ext_raw);
        free(ext_raw);
        PxValue *ext_doc = px_parse(arena, ext_up);
        free(ext_up);
        PxValue *list = px_obj_get(ext_doc, "extensions");
        for (size_t i = 0; i < list->as.array.len; i++) {
            px_obj_set(arena, list->as.array.items[i], "required",
                px_bool(arena, true));
        }
        px_obj_set(arena, doc, "extensions", list);
    }
    return doc;
}

static PxValue *lc_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)tools;
    C4Lifecycle *state = ctx;
    state->model_calls++;
    PxValue *response = px_obj(arena);
    if (state->script_step) {
        state->script_step++;
        if (state->script_step == 2) {
            PxValue *calls = px_arr(arena);
            PxValue *call = px_obj(arena);
            px_obj_set(arena, call, "id", px_str(arena, "c1"));
            px_obj_set(arena, call, "name", px_str(arena, "catalog.lookup"));
            px_obj_set(arena, call, "arguments", px_obj(arena));
            px_arr_push(arena, calls, call);
            px_obj_set(arena, response, "content", px_str(arena, ""));
            px_obj_set(arena, response, "toolCalls", calls);
            return response;
        }
    }
    (void)messages;
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *lc_invoke(PxArena *arena, PxValue *arguments, void *ctx) {
    (void)arguments;
    C4Lifecycle *state = ctx;
    state->tool_calls++;
    return px_str(arena, "ok");
}

static const char *lc_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static bool lc_model_bind(const char *adapter, const char *model,
        const PxConfig04ModelHints *hints, PxConfig04Model *out, void *ctx) {
    (void)adapter;
    (void)model;
    (void)hints;
    C4Lifecycle *state = ctx;
    state->model_factories++;
    if (state->model_fail) {
        return false;
    }
    out->generate = lc_model;
    out->ctx = state;
    return true;
}

static bool lc_tool_bind(const char *name, const char *binding,
        PxConfig04Tool *out, void *ctx) {
    (void)binding;
    C4Lifecycle *state = ctx;
    if (state->tool_fail) {
        return false;
    }
    out->name = name;
    out->invoke = lc_invoke;
    out->ctx = state;
    return true;
}

static bool lc_policy_bind(const char *binding, PxConfig04Policy *out,
        void *ctx) {
    (void)binding;
    C4Lifecycle *state = ctx;
    if (state->policy_fail) {
        return false;
    }
    out->authorize = lc_authorize;
    out->ctx = state;
    return true;
}

static PxConfig04McpLookup lc_mcp(const char *id, const char *binding,
        PxConfig04MCPBinding *out, void *ctx) {
    C4Lifecycle *state = ctx;
    bool other = strcmp(binding, "calendar.other.v1") == 0;
    if (other && state->absent_other) {
        return PX_CONFIG04_MCP_ABSENT;
    }
    out->id = other && state->wrong_id_other ? "wrong.v1" : id;
    out->binding = binding;
    static const char *const other_caps[] = {"tools.list"};
    static const char *const remote_caps[] = {"tools.list", "tools.call"};
    bool empty = other && state->empty_caps_other;
    out->capabilities = other ? (empty ? NULL : (const char *const *)other_caps)
        : (const char *const *)remote_caps;
    out->capability_count = other ? (empty ? 0 : 1) : 2;
    out->owned = !(state->borrowed_remote && !other);
    return PX_CONFIG04_MCP_FOUND;
}

static bool lc_ext_supported(const char *id, void *ctx) {
    (void)id;
    (void)ctx;
    return true;
}

static bool lc_ext_plan(const char *id, const PxValue *config,
        PxConfig04ExtensionPlan *out, void *ctx) {
    (void)config;
    C4Lifecycle *state = ctx;
    if (state->fail_plan) {
        return false;
    }
    out->id = id;
    out->version = "1.0.0";
    out->digest = "sha256:fixture";
    return true;
}

static bool lc_ext_verify(const PxConfig04ExtensionPlan *plan, void *ctx) {
    (void)plan;
    C4Lifecycle *state = ctx;
    return !state->fail_verify;
}

static void *lc_ext_install(const PxConfig04ExtensionPlan *plan, void *ctx) {
    C4Lifecycle *state = ctx;
    state->installs++;
    char event[96];
    snprintf(event, sizeof(event), "install:%s", plan->id);
    record(state, event);
    return state;
}

static bool lc_ext_activate(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    (void)installed;
    C4Lifecycle *state = ctx;
    state->activates++;
    char event[96];
    snprintf(event, sizeof(event), "activate:%s", plan->id);
    record(state, event);
    return true;
}

static bool lc_ext_cleanup(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    (void)installed;
    C4Lifecycle *state = ctx;
    state->cleanups++;
    char event[96];
    snprintf(event, sizeof(event), "cleanup:%s", plan->id);
    record(state, event);
    return true;
}

static void *lc_open(const char *id, const char *binding, void *ctx) {
    (void)id;
    C4Lifecycle *state = ctx;
    bool other = strcmp(binding, "calendar.other.v1") == 0;
    if (other && state->partial_other) {
        state->opens++;
        record(state, "open:calendar.other.v1");
        return NULL;
    }
    state->opens++;
    char event[96];
    snprintf(event, sizeof(event), "open:%s", binding);
    record(state, event);
    C4Transport *transport = other ? &state->other_transport
        : &state->remote_transport;
    snprintf(transport->binding, sizeof(transport->binding), "%s", binding);
    transport->state = state;
    return transport;
}

static bool lc_close(void *resource, void *ctx) {
    C4Lifecycle *state = ctx;
    if (resource == NULL) {
        return true;
    }
    C4Transport *transport = resource;
    bool remote = strcmp(transport->binding, "calendar.remote.v1") == 0;
    state->closes++;
    if (remote) {
        state->remote_close_calls++;
    }
    char event[96];
    snprintf(event, sizeof(event), "close:%s", transport->binding);
    record(state, event);
    if (remote && state->remote_close_sleep) {
#if defined(_WIN32)
        Sleep(150);
#else
        struct timespec delay;
        delay.tv_sec = 0;
        delay.tv_nsec = 150000000L;
        nanosleep(&delay, NULL);
#endif
    }
    if (remote && state->remote_close_fail) {
        return false;
    }
    return true;
}

static void make_host(PxConfig04Host *host, C4Lifecycle *state) {
    memset(host, 0, sizeof(*host));
    host->ctx = state;
    host->model = lc_model_bind;
    host->tool = lc_tool_bind;
    host->policy = lc_policy_bind;
    static const char *const caps[] = {"final-tool-reauthorization"};
    host->capabilities = caps;
    host->capability_count = 1;
    host->mcp_server = lc_mcp;
    host->open_transport = lc_open;
    host->close_transport = lc_close;
    host->extension_supported = lc_ext_supported;
    host->extension_plan = state->no_lifecycle ? NULL : lc_ext_plan;
    host->extension_verify = lc_ext_verify;
    host->extension_install = lc_ext_install;
    host->extension_activate = lc_ext_activate;
    host->extension_cleanup = lc_ext_cleanup;
}

static bool diag_has_code(const PxConfig04Diagnostics *diags,
        const char *code) {
    for (size_t i = 0; i < diags->len; i++) {
        if (strcmp(diags->items[i].code, code) == 0) {
            return true;
        }
    }
    return false;
}
