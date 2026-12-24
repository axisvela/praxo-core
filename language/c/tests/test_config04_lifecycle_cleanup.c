#include "config04_lifecycle_support.h"

static void test_partial_cleanup_and_timeout(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *doc = lifecycle_document(&arena, false);
    char *raw = px_stringify(&arena, doc);
    PxConfig04LoadOptions options;
    px_config04_load_options_init(&options);

    C4Lifecycle partial;
    memset(&partial, 0, sizeof(partial));
    partial.doc = doc;
    partial.partial_other = true;
    PxConfig04Host partial_host;
    make_host(&partial_host, &partial);
    PxConfig04Diagnostics diags = {0};
    PxConfig04Assembly *partial_assembly = px_config04_assemble(raw,
        &partial_host, &options, &arena, &diags);
    assert(partial_assembly == NULL && diags.len > 0);
    assert(strcmp(diags.items[0].code, "CONFIG_BINDING_UNRESOLVED") == 0);
    assert(partial.opens == 2 && partial.closes == 1);

    C4Lifecycle cleanup;
    memset(&cleanup, 0, sizeof(cleanup));
    cleanup.doc = doc;
    cleanup.remote_close_fail = true;
    PxConfig04Host cleanup_host;
    make_host(&cleanup_host, &cleanup);
    PxConfig04Assembly *cleanup_assembly = px_config04_assemble(raw,
        &cleanup_host, &options, &arena, &diags);
    assert(cleanup_assembly != NULL);
    PxConfig04Diagnostics release_diags = {0};
    assert(!px_config04_assembly_release(cleanup_assembly, &release_diags));
    assert(diag_has_code(&release_diags, "CONFIG_CLEANUP_FAILED"));
    PxConfig04Diagnostics again = {0};
    assert(!px_config04_assembly_release(cleanup_assembly, &again));
    assert(diag_has_code(&again, "CONFIG_CLEANUP_FAILED"));
    assert(cleanup.remote_close_calls == 1);
    px_config04_assembly_free(cleanup_assembly);

    C4Lifecycle timeout;
    memset(&timeout, 0, sizeof(timeout));
    timeout.doc = doc;
    timeout.remote_close_sleep = true;
    PxConfig04Host timeout_host;
    make_host(&timeout_host, &timeout);
    PxConfig04LoadOptions fast = options;
    fast.cleanup_timeout_ms = 20;
    PxConfig04Assembly *timeout_assembly = px_config04_assemble(raw,
        &timeout_host, &fast, &arena, &diags);
    assert(timeout_assembly != NULL);
    PxConfig04Diagnostics timeout_diags = {0};
    assert(!px_config04_assembly_release(timeout_assembly, &timeout_diags));
    assert(diag_has_code(&timeout_diags, "CONFIG_CLEANUP_INCOMPLETE")
        || diag_has_code(&timeout_diags, "CONFIG_CLEANUP_FAILED"));
    assert(timeout.remote_close_calls == 1);
    px_config04_assembly_free(timeout_assembly);
    px_arena_free(&arena);
}

static void test_revision_frozen_and_legacy(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *doc = lifecycle_document(&arena, false);
    PxValue *ext = px_obj_get(doc, "extensions");
    (void)ext;
    C4Lifecycle state;
    memset(&state, 0, sizeof(state));
    state.doc = doc;
    state.script_step = 1;
    PxConfig04Host host;
    make_host(&host, &state);
    char *raw = px_stringify(&arena, doc);
    PxConfig04LoadOptions options;
    px_config04_load_options_init(&options);
    PxConfig04Diagnostics diags = {0};
    PxConfig04Assembly *assembly = px_config04_assemble(raw, &host,
        &options, &arena, &diags);
    assert(assembly != NULL);
    PxConfig04Report report;
    px_config04_assembly_report(assembly, &report);
    assert(report.revision != NULL && strlen(report.revision) == 64);
    char revision[65];
    snprintf(revision, sizeof(revision), "%s", report.revision);
    PxArena run_arena;
    px_arena_init(&run_arena);
    PxAgentResult result;
    assert(px_config04_assembly_run(assembly, &run_arena, "frozen", "go",
        &result) == NULL);
    assert(strcmp(result.output, "done") == 0 && state.tool_calls == 1);
    px_arena_free(&run_arena);
    PxConfig04Diagnostics release_diags = {0};
    assert(px_config04_assembly_release(assembly, &release_diags));
    px_config04_assembly_free(assembly);

    C4Lifecycle again_state;
    memset(&again_state, 0, sizeof(again_state));
    again_state.doc = px_parse(&arena, raw);
    PxConfig04Host again_host;
    make_host(&again_host, &again_state);
    PxConfig04Assembly *again = px_config04_assemble(raw, &again_host,
        &options, &arena, &diags);
    assert(again != NULL);
    PxConfig04Report again_report;
    px_config04_assembly_report(again, &again_report);
    assert(strcmp(again_report.revision, revision) == 0);
    px_config04_assembly_free(again);

    char *other_raw = malloc(strlen(raw) + 1);
    strcpy(other_raw, raw);
    char *needle = strstr(other_raw, "example-model");
    assert(needle != NULL);
    memcpy(needle, "other-modelxx", 13);
    C4Lifecycle changed_state;
    memset(&changed_state, 0, sizeof(changed_state));
    changed_state.doc = px_parse(&arena, raw);
    PxConfig04Host changed_host;
    make_host(&changed_host, &changed_state);
    PxConfig04Assembly *changed = px_config04_assemble(other_raw,
        &changed_host, &options, &arena, &diags);
    assert(changed != NULL);
    PxConfig04Report changed_report;
    px_config04_assembly_report(changed, &changed_report);
    assert(strcmp(changed_report.revision, revision) != 0);
    px_config04_assembly_free(changed);
    free(other_raw);

    char *legacy_raw = repo_file(
        "spec/proposals/portable-config/example.catalog-read.json");
    C4Lifecycle legacy_state;
    memset(&legacy_state, 0, sizeof(legacy_state));
    legacy_state.doc = px_parse(&arena, legacy_raw);
    PxConfig04Host legacy_host;
    make_host(&legacy_host, &legacy_state);
    PxConfig04Diagnostics legacy_diags = {0};
    PxConfig04Assembly *legacy_assembly = px_config04_assemble(legacy_raw,
        &legacy_host, &options, &arena, &legacy_diags);
    assert(legacy_assembly == NULL
        && diag_has_code(&legacy_diags, "CONFIG_CONTRACT_UNSUPPORTED"));
    free(legacy_raw);
    px_arena_free(&arena);
}

int main(void) {
    test_partial_cleanup_and_timeout();
    test_revision_frozen_and_legacy();
    puts("c config04 lifecycle cleanup tests passed");
    return 0;
}
