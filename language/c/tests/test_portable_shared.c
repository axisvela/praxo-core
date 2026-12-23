#include "portable_shared.h"

#include "praxo_execution.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int calls;
    int tool_mode;
} ModelState;

typedef struct {
    ModelState model;
    int factory_calls;
    int tool_calls;
    bool deny_tools;
    bool capability_ok;
    const char *supported_extension;
    int hints_calls, hint_timeout_ms, event_count;
    const char *hint_base_url, *hint_credential_env, *plan_fail_id;
    const char *fail_install_id, *fail_activate_id;
    bool mcp_resolved;
    char seq[16];
    const char *ids[16];
    bool plan_mismatch, install_fail, activate_fail;
} Host;

static PxValue *fake_generate(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    ModelState *state = ctx;
    state->calls++;
    PxValue *response = px_obj(arena);
    if (state->tool_mode && state->calls == 1) {
        px_obj_set(arena, response, "content", px_str(arena, ""));
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "call-1"));
        px_obj_set(arena, call, "name", px_str(arena, "catalog.lookup"));
        px_obj_set(arena, call, "arguments", px_obj(arena));
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
    } else {
        px_obj_set(arena, response, "content", px_str(arena, "done"));
    }
    return response;
}

static PxValue *fake_invoke(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx) {
    (void)name;
    (void)arguments;
    Host *host = ctx;
    host->tool_calls++;
    return px_str(arena, "ok");
}

static const char *fake_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    Host *host = ctx;
    if (host->deny_tools && strcmp(kind, "tool.invoke") == 0) {
        return "AGENT_POLICY_DENIED";
    }
    return NULL;
}

static bool model_factory(const char *adapter, const char *model,
        PxSharedModelBinding *out, void *ctx) {
    (void)adapter;
    (void)model;
    Host *host = ctx;
    host->factory_calls++;
    out->generate = fake_generate;
    out->ctx = &host->model;
    return true;
}

static bool tool_factory(const char *name, const char *binding,
        PxSharedToolBinding *out, void *ctx) {
    (void)binding;
    Host *host = ctx;
    host->factory_calls++;
    out->name = name;
    out->invoke = fake_invoke;
    out->ctx = host;
    return true;
}

static bool policy_factory(const char *binding, PxSharedPolicyBinding *out,
        void *ctx) {
    (void)binding;
    Host *host = ctx;
    host->factory_calls++;
    out->authorize = fake_authorize;
    out->ctx = host;
    return true;
}

static bool capability(const char *id, void *ctx) {
    Host *host = ctx;
    return host->capability_ok
        && strcmp(id, "final-tool-reauthorization") == 0;
}

static bool extension_supported(const char *id, void *ctx) {
    Host *host = ctx;
    return host->supported_extension != NULL
        && strcmp(id, host->supported_extension) == 0;
}

static bool extension_resolve(const char *id, const PxValue *config, void *ctx) {
    (void)id;
    (void)config;
    (void)ctx;
    return true;
}

static bool mcp_server_factory(const char *id, const char *binding,
        PxSharedMCPServerBinding *out, void *ctx) {
    Host *host = ctx;
    if (!host->mcp_resolved || strcmp(id, "calendar.calendar-read.v1") != 0
            || strcmp(binding, "calendar.remote.v1") != 0) {
        return false;
    }
    static const char *const caps[] = {"tools.list", "tools.call"};
    out->id = id;
    out->binding = binding;
    out->capabilities = caps;
    out->capability_count = 2;
    return true;
}

static void setup_bindings(PxSharedBindings *bindings, Host *host) {
    memset(bindings, 0, sizeof(*bindings));
    bindings->ctx = host;
    bindings->model = model_factory;
    bindings->tool = tool_factory;
    bindings->policy = policy_factory;
    bindings->capability = capability;
    bindings->extension_supported = extension_supported;
    bindings->extension_resolve = extension_resolve;
    bindings->mcp_server = mcp_server_factory;
}

static void record_event(Host *host, char kind, const char *id) {
    int index = host->event_count++;
    if (index < 16) { host->seq[index] = kind; host->ids[index] = id; }
}

static bool hints_factory(const char *adapter, const char *model,
        const PxSharedModelHints *hints, PxSharedModelBinding *out,
        void *ctx) {
    Host *host = ctx;
    host->hints_calls++;
    host->hint_base_url = hints->base_url;
    host->hint_credential_env = hints->credential_env;
    host->hint_timeout_ms = hints->timeout_ms;
    return model_factory(adapter, model, out, ctx);
}

static bool ext_plan(const char *id, const PxValue *config,
        PxSharedExtensionPlan *out, void *ctx) {
    (void)config;
    Host *host = ctx;
    if (host->plan_fail_id != NULL && strcmp(host->plan_fail_id, id) == 0) {
        return false;
    }
    record_event(host, 'P', id);
    out->id = host->plan_mismatch ? "wrong.id.v1" : id;
    out->version = "1.0.0";
    return true;
}

static bool ext_install(const PxSharedExtensionPlan *plan, void *ctx) {
    Host *host = ctx;
    record_event(host, 'I', plan->id);
    if (host->install_fail) {
        return false;
    }
    return host->fail_install_id == NULL
        || strcmp(host->fail_install_id, plan->id) != 0;
}

static bool ext_activate(const PxSharedExtensionPlan *plan, void *ctx) {
    Host *host = ctx;
    record_event(host, 'A', plan->id);
    if (host->activate_fail) {
        return false;
    }
    return host->fail_activate_id == NULL
        || strcmp(host->fail_activate_id, plan->id) != 0;
}

static bool ext_cleanup(const PxSharedExtensionPlan *plan, void *ctx) {
    Host *host = ctx;
    record_event(host, 'C', plan->id);
    return true;
}

static void setup_installer(PxSharedBindings *bindings, Host *host) {
    setup_bindings(bindings, host);
    bindings->extension_plan = ext_plan;
    bindings->extension_install = ext_install;
    bindings->extension_activate = ext_activate;
    bindings->extension_cleanup = ext_cleanup;
}

static bool event_has(Host *host, char kind, const char *id) {
    for (int index = 0; index < host->event_count && index < 16; index++) {
        if (host->seq[index] == kind && strcmp(host->ids[index], id) == 0) {
            return true;
        }
    }
    return false;
}

static bool has_diag(const PxSharedDiagnosticList *list, const char *stage,
        const char *code) {
    for (size_t index = 0; index < list->len; index++) {
        if (list->items[index].stage != NULL
                && list->items[index].code != NULL
                && strcmp(list->items[index].stage, stage) == 0
                && strcmp(list->items[index].code, code) == 0) {
            return true;
        }
    }
    return false;
}

static char *read_fixture(const char *root, const char *relative) {
    char path[4096];
    snprintf(path, sizeof(path),
        "%s/spec/proposals/portable-config/%s", root, relative);
    char *text = px_read_file(path);
    assert(text != NULL);
    return text;
}

static void test_manifest(PxArena *arena, const char *root) {
    const char *manifests[] = {"fixtures/manifest.json", "fixtures/mcp-manifest.json"};
    for (int which = 0; which < 2; which++) {
        char *manifest_text = read_fixture(root, manifests[which]);
        PxValue *manifest = px_parse(arena, manifest_text);
        free(manifest_text);
        assert(manifest != NULL && manifest->type == PX_OBJ);
        PxValue *cases = px_obj_get(manifest, "cases");
        assert(cases != NULL && cases->type == PX_ARR);
        for (size_t index = 0; index < cases->as.array.len; index++) {
            PxValue *entry = cases->as.array.items[index];
            const char *file = px_get_str(entry, "file");
            bool valid = px_get_bool(entry, "valid", false);
            bool allow = px_get_bool(entry, "hostAllowNoPolicy", false);
            char *text = read_fixture(root, file);
            PxSharedDiagnosticList diagnostics;
            bool accepted =
                px_shared_config_validate(arena, text, allow, &diagnostics);
            free(text);
            assert(accepted == valid);
            if (valid) {
                assert(diagnostics.len == 0);
                continue;
            }
            assert(diagnostics.len > 0);
            for (size_t item = 0; item < diagnostics.len; item++) {
                assert(diagnostics.items[item].path != NULL);
            }
            PxValue *expected = px_obj_get(entry, "expect");
            assert(expected != NULL && expected->type == PX_ARR);
            for (size_t item = 0; item < expected->as.array.len; item++) {
                PxValue *check = expected->as.array.items[item];
                assert(has_diag(&diagnostics, px_get_str(check, "stage"),
                    px_get_str(check, "code")));
            }
        }
    }
}

static void test_mcp_binding(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "valid/with-mcp-servers.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.capability_ok = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(has_diag(&diagnostics, "binding", "CONFIG_BINDING_UNRESOLVED"));
    host.mcp_resolved = true;
    assert(px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(report.mcp_server_count == 1
        && strcmp(report.mcp_servers[0], "calendar.calendar-read.v1") == 0);
    free(text);
}

static void test_valid_run(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "example.catalog-read.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.model.tool_mode = 1;
    host.capability_ok = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    bindings.model_with_hints = hints_factory;
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(host.hints_calls == 1 && host.hint_timeout_ms == 30000);
    assert(strcmp(host.hint_base_url, "https://models.example.com/v1") == 0);
    assert(strcmp(host.hint_credential_env, "PRAXO_API_KEY") == 0);
    free(text);
    assert(agent.max_steps == 8);
    assert(agent.require_policy);
    assert(agent.allowed_tools_count == 1);
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.tool_scope = agent.allowed_tools;
    controls.tool_scope_count = agent.allowed_tools_count;
    controls.tool_scope_provided = true;
    PxCandidateFailure failure;
    PxAgentResult result;
    const char *error = px_candidate_agent_run(arena, &agent, &controls, NULL,
        "hello", &result, &failure);
    assert(error == NULL);
    assert(host.model.calls == 2);
    assert(host.tool_calls == 1);
    assert(strcmp(result.output, "done") == 0);
}

static void test_policy_denial(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "example.catalog-read.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.model.tool_mode = 1;
    host.capability_ok = true;
    host.deny_tools = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    free(text);
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.tool_scope = agent.allowed_tools;
    controls.tool_scope_count = agent.allowed_tools_count;
    controls.tool_scope_provided = true;
    PxCandidateFailure failure;
    PxAgentResult result;
    const char *error = px_candidate_agent_run(arena, &agent, &controls, NULL,
        "hello", &result, &failure);
    assert(error != NULL);
    assert(strcmp(error, "AGENT_POLICY_DENIED") == 0);
    assert(host.tool_calls == 0);
}

static void test_reject_before_factories(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "semantics/missing-policy.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.capability_ok = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    free(text);
    assert(host.factory_calls == 0);
    assert(has_diag(&diagnostics, "semantics", "CONFIG_POLICY_REQUIRED"));
}

static void test_contract_and_ceiling(PxArena *arena) {
    static const char *base =
        "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"%s\","
        "\"agent\":{\"model\":{\"adapter\":\"openai-compatible\","
        "\"model\":\"example-model\"},\"governance\":{\"policy\":"
        "{\"mode\":\"required\",\"binding\":\"policy.example.v1\"},"
        "\"toolScope\":{\"mode\":\"none\"}}%s}}";
    char text[1024];
    snprintf(text, sizeof(text), base, "9.9.9", "");
    Host host;
    memset(&host, 0, sizeof(host));
    host.capability_ok = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(host.factory_calls == 0);
    assert(has_diag(&diagnostics, "assembly", "CONFIG_CONTRACT_UNSUPPORTED"));

    snprintf(text, sizeof(text), base, "0.3.0",
        ",\"limits\":{\"maxSteps\":8}");
    options.max_steps_ceiling = 4;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(host.factory_calls == 0);
    assert(has_diag(&diagnostics, "assembly", "CONFIG_MAX_STEPS_CEILING"));

    snprintf(text, sizeof(text), base, "0.3.0", "");
    options.max_steps_ceiling = 0;
    assert(px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(agent.max_steps == PX_SHARED_CONFIG_DEFAULT_MAX_STEPS);
}

static void test_capability_rejected(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "example.catalog-read.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.capability_ok = false;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    free(text);
    assert(host.factory_calls == 0);
    assert(has_diag(&diagnostics, "assembly",
        "CONFIG_CAPABILITY_UNSUPPORTED"));
}

static void test_extensions(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "valid/with-extensions.json");
    Host host;
    memset(&host, 0, sizeof(host));
    host.capability_ok = true;
    PxSharedBindings bindings;
    setup_bindings(&bindings, &host);
    PxSharedLoadOptions options = {0};
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    assert(host.factory_calls == 0);
    assert(has_diag(&diagnostics, "semantics",
        "CONFIG_EXTENSION_UNSUPPORTED"));

    host.supported_extension = "middleware.pii-redaction.v1";
    assert(px_shared_config_load(arena, text, &bindings, &options, &agent,
        &report, &diagnostics));
    free(text);
    assert(report.extension_count == 1);
    assert(report.skipped_extension_count == 1);
    assert(strcmp(report.extensions[0], "middleware.pii-redaction.v1") == 0);
    assert(strcmp(report.skipped_extensions[0], "memory.vector.v1") == 0);
}

static void test_extension_installer(PxArena *arena, const char *root) {
    char *text = read_fixture(root, "valid/with-extensions.json");
    Host host;
    PxSharedBindings bindings;
    PxAgentOptions agent;
    PxSharedAssemblyReport report;
    PxSharedDiagnosticList diagnostics;

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    setup_installer(&bindings, &host);
    assert(px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(report.extension_count == 2 && report.skipped_extension_count == 0);
    assert(host.event_count == 6 && strcmp(host.seq, "PPIAIA") == 0);
    assert(strcmp(host.ids[0], "middleware.pii-redaction.v1") == 0);
    assert(strcmp(host.ids[1], "memory.vector.v1") == 0);
    assert(strcmp(host.ids[2], "middleware.pii-redaction.v1") == 0);

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    host.plan_fail_id = "middleware.pii-redaction.v1";
    setup_installer(&bindings, &host);
    assert(!px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(has_diag(&diagnostics, "semantics", "CONFIG_EXTENSION_UNSUPPORTED"));

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    host.plan_fail_id = "memory.vector.v1";
    setup_installer(&bindings, &host);
    assert(px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(host.event_count == 3 && host.seq[0] == 'P');

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    host.plan_mismatch = true;
    setup_installer(&bindings, &host);
    assert(!px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(has_diag(&diagnostics, "assembly", "CONFIG_EXTENSION_UNRESOLVED"));

    for (int mode = 0; mode < 2; mode++) {
        memset(&host, 0, sizeof(host)); host.capability_ok = true;
        host.install_fail = mode == 0; host.activate_fail = mode == 1;
        setup_installer(&bindings, &host);
        assert(!px_shared_config_load(arena, text, &bindings, NULL, &agent,
            &report, &diagnostics));
        assert(has_diag(&diagnostics, "assembly", "CONFIG_EXTENSION_UNRESOLVED"));
    }

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    host.fail_install_id = "memory.vector.v1";
    setup_installer(&bindings, &host);
    assert(!px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(event_has(&host, 'C', "middleware.pii-redaction.v1"));

    memset(&host, 0, sizeof(host)); host.capability_ok = true;
    host.fail_activate_id = "memory.vector.v1";
    setup_installer(&bindings, &host);
    assert(!px_shared_config_load(arena, text, &bindings, NULL, &agent,
        &report, &diagnostics));
    assert(event_has(&host, 'C', "memory.vector.v1"));
    assert(event_has(&host, 'C', "middleware.pii-redaction.v1"));
    free(text);
}

static void test_input_bounds(PxArena *arena) {
    size_t size = PX_SHARED_CONFIG_MAX_INPUT_BYTES + 1;
    char *large = malloc(size + 1);
    assert(large != NULL);
    memset(large, 'a', size);
    large[size] = '\0';
    PxSharedDiagnosticList diagnostics;
    assert(!px_shared_config_validate(arena, large, false, &diagnostics));
    assert(has_diag(&diagnostics, "parse", "CONFIG_INPUT_TOO_LARGE"));
    free(large);

    size_t depth = PX_SHARED_CONFIG_MAX_DEPTH + 1;
    char nested[256];
    for (size_t index = 0; index < depth; index++) {
        nested[index] = '[';
        nested[depth + index] = ']';
    }
    nested[depth * 2] = '\0';
    assert(!px_shared_config_validate(arena, nested, false, &diagnostics));
    assert(has_diag(&diagnostics, "parse", "CONFIG_INPUT_TOO_DEEP"));
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);
    char *root = px_repo_root();
    assert(root != NULL);
    test_manifest(&arena, root);
    test_mcp_binding(&arena, root);
    test_valid_run(&arena, root);
    test_policy_denial(&arena, root);
    test_reject_before_factories(&arena, root);
    test_contract_and_ceiling(&arena);
    test_capability_rejected(&arena, root);
    test_extensions(&arena, root);
    test_extension_installer(&arena, root);
    test_input_bounds(&arena);
    free(root);
    px_arena_free(&arena);
    printf("test_portable_shared passed\n");
    return 0;
}
