#include "praxo_config04.h"
#include "praxo_core.h"
#include "praxo_delegation04.h"

#include <stdio.h>
#include <string.h>

static PxValue *installed_c4_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "configured"));
    return response;
}

static bool installed_c4_model_bind(const char *adapter, const char *model,
        const PxConfig04ModelHints *hints, PxConfig04Model *out, void *ctx) {
    (void)adapter;
    (void)model;
    (void)hints;
    (void)ctx;
    out->generate = installed_c4_model;
    return true;
}

static const char *installed_c4_authorize(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static bool installed_c4_policy(const char *binding, PxConfig04Policy *out,
        void *ctx) {
    (void)binding;
    out->authorize = installed_c4_authorize;
    out->ctx = ctx;
    return true;
}

static PxValue *installed_d4_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static int installed_config_and_delegation(void) {
    PxArena arena;
    px_arena_init(&arena);
    const char *document =
        "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\","
        "\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\"},"
        "\"governance\":{\"policy\":{\"mode\":\"required\","
        "\"binding\":\"policy.installed.v1\"},"
        "\"toolScope\":{\"mode\":\"none\"}}}}";
    const char *const caps[] = {"final-tool-reauthorization"};
    PxConfig04Host host;
    memset(&host, 0, sizeof(host));
    host.model = installed_c4_model_bind;
    host.policy = installed_c4_policy;
    host.capabilities = caps;
    host.capability_count = 1;
    PxConfig04LoadOptions options;
    px_config04_load_options_init(&options);
    PxConfig04Diagnostics diags = {0};
    PxConfig04Assembly *assembly = px_config04_assemble(document, &host,
        &options, &arena, &diags);
    if (assembly == NULL) {
        fprintf(stderr, "installed config04 assembly failed: %zu\n", diags.len);
        px_arena_free(&arena);
        return 1;
    }
    PxConfig04Report report;
    px_config04_assembly_report(assembly, &report);
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    if (report.revision == NULL || strlen(report.revision) != 64
            || px_config04_assembly_run(assembly, &arena, "installed", "go",
                &result) != NULL
            || strcmp(result.output, "configured") != 0
            || !px_config04_assembly_release(assembly, &diags)) {
        px_config04_assembly_free(assembly);
        px_arena_free(&arena);
        return 1;
    }
    px_config04_assembly_free(assembly);

    PxDeleg04RootConfig config;
    px_deleg04_root_config_init(&config);
    config.limits.child_runs = 1;
    config.limits.model_calls = 1;
    config.limits.tool_calls = 0;
    config.limits.max_depth = 1;
    config.generate = installed_d4_model;
    config.max_steps = 2;
    PxDeleg04Manager *manager = NULL;
    if (!px_deleg04_manager_create(&manager, &config, 1, 2, NULL, NULL)) {
        px_arena_free(&arena);
        return 1;
    }
    const char *error = NULL;
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxDeleg04Node *child = px_deleg04_manager_launch(manager, root, NULL,
        "go", NULL, 0, NULL, 0, NULL, NULL, &error);
    PxDeleg04TaskInfo info;
    memset(&info, 0, sizeof(info));
    if (child == NULL || error != NULL
            || px_deleg04_manager_wait(manager, child, 2000, &info) != NULL
            || strcmp(info.status, "completed") != 0
            || strcmp(info.output, "done") != 0) {
        px_deleg04_manager_close(manager, 1000);
        px_deleg04_manager_free(manager);
        px_arena_free(&arena);
        return 1;
    }
    long long c = 0, m = 0, t = 0, e = 0;
    if (!px_deleg04_node_usage(root, &c, &m, &t, &e) || c != 1 || m != 1
            || t != 0 || !px_deleg04_manager_close(manager, 2000)) {
        px_deleg04_manager_free(manager);
        px_arena_free(&arena);
        return 1;
    }
    px_deleg04_manager_free(manager);
    px_arena_free(&arena);
    puts("installed config04/delegation04 consumer passed");
    return 0;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);

    PxValue *left = px_parse(&arena, "{\"value\":1}");
    PxValue *right = px_parse(&arena, "{\"value\":1}");
    if (left == NULL || right == NULL || !px_equals(left, right)) {
        return 1;
    }

    PxContextMessage messages[] = {{"user", "hello"}};
    if (px_estimate_tokens(messages, 1) != 5) {
        return 2;
    }

    PxMemoryStore store;
    px_memory_init(&store);
    if (!px_memory_put(&arena, &store, "installed", "m1", "event",
            "hello", "2026-01-01", NULL)) {
        return 3;
    }

    PxMemoryRecord *records = NULL;
    if (px_memory_search(&arena, &store, "installed", "hello", 1, &records) != 1
            || strcmp(records[0].id, "m1") != 0) {
        return 4;
    }

    px_arena_free(&arena);
    if (installed_config_and_delegation() != 0) {
        return 5;
    }
    puts("installed C consumer passed");
    return 0;
}
