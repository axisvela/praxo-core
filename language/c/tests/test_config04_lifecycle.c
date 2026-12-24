#include "config04_lifecycle_support.h"

static void test_success_and_borrowed(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxValue *doc = lifecycle_document(&arena, true);
    C4Lifecycle state;
    memset(&state, 0, sizeof(state));
    state.doc = doc;
    PxConfig04Host host;
    make_host(&host, &state);
    char *raw = px_stringify(&arena, doc);
    PxConfig04LoadOptions options;
    px_config04_load_options_init(&options);
    PxConfig04Diagnostics diags = {0};
    PxConfig04Assembly *assembly = px_config04_assemble(raw, &host,
        &options, &arena, &diags);
    assert(assembly != NULL);
    assert(state.opens == 2 && state.closes == 0);
    PxConfig04Diagnostics release_diags = {0};
    for (int i = 0; i < 4; i++) {
        assert(px_config04_assembly_release(assembly, &release_diags));
    }
    assert(state.closes == 2 && state.cleanups == 2);
    int start = state.event_count - 4;
    assert(strcmp(state.events[start], "cleanup:memory.vector.v1") == 0);
    assert(strcmp(state.events[start + 1],
        "cleanup:middleware.pii-redaction.v1") == 0);
    assert(strcmp(state.events[start + 2], "close:calendar.other.v1") == 0);
    assert(strcmp(state.events[start + 3], "close:calendar.remote.v1") == 0);
    px_config04_assembly_free(assembly);

    C4Lifecycle borrowed;
    memset(&borrowed, 0, sizeof(borrowed));
    borrowed.borrowed_remote = true;
    borrowed.doc = lifecycle_document(&arena, false);
    PxConfig04Host borrowed_host;
    make_host(&borrowed_host, &borrowed);
    char *borrowed_raw = px_stringify(&arena, borrowed.doc);
    PxConfig04Assembly *borrowed_assembly = px_config04_assemble(borrowed_raw,
        &borrowed_host, &options, &arena, &diags);
    assert(borrowed_assembly != NULL);
    assert(borrowed.opens == 1 && borrowed.closes == 0);
    assert(px_config04_assembly_release(borrowed_assembly, &release_diags));
    assert(borrowed.closes == 1 && borrowed.remote_close_calls == 0);
    px_config04_assembly_free(borrowed_assembly);
    px_arena_free(&arena);
}

static void test_preflight_failures(void) {
    const char *failures[] = {
        "server", "identity", "capability", "model", "tool", "policy",
        "extension-plan", "extension-verify", "extension-lifecycle", "ceiling",
    };
    for (size_t i = 0; i < sizeof(failures) / sizeof(failures[0]); i++) {
        PxArena arena;
        px_arena_init(&arena);
        PxValue *doc = lifecycle_document(&arena, true);
        if (strcmp(failures[i], "ceiling") == 0) {
            PxValue *agent = px_obj_get(doc, "agent");
            PxValue *limits = px_obj(&arena);
            px_obj_set(&arena, limits, "maxSteps", px_num(&arena, 20));
            px_obj_set(&arena, agent, "limits", limits);
        }
        C4Lifecycle state;
        memset(&state, 0, sizeof(state));
        state.doc = doc;
        if (strcmp(failures[i], "server") == 0) state.absent_other = true;
        if (strcmp(failures[i], "identity") == 0) state.wrong_id_other = true;
        if (strcmp(failures[i], "capability") == 0) state.empty_caps_other = true;
        if (strcmp(failures[i], "model") == 0) state.model_fail = true;
        if (strcmp(failures[i], "tool") == 0) state.tool_fail = true;
        if (strcmp(failures[i], "policy") == 0) state.policy_fail = true;
        if (strcmp(failures[i], "extension-plan") == 0) state.fail_plan = true;
        if (strcmp(failures[i], "extension-verify") == 0) state.fail_verify = true;
        if (strcmp(failures[i], "extension-lifecycle") == 0) state.no_lifecycle = true;
        PxConfig04Host host;
        make_host(&host, &state);
        char *raw = px_stringify(&arena, doc);
        PxConfig04LoadOptions options;
        px_config04_load_options_init(&options);
        options.max_steps_ceiling = strcmp(failures[i], "ceiling") == 0 ? 4 : 0;
        PxConfig04Diagnostics diags = {0};
        PxConfig04Assembly *assembly = px_config04_assemble(raw, &host,
            &options, &arena, &diags);
        assert(assembly == NULL && diags.len > 0);
        assert(state.opens == 0 && state.closes == 0);
        assert(state.installs == 0 && state.activates == 0
            && state.cleanups == 0);
        if (strcmp(failures[i], "extension-lifecycle") == 0) {
            assert(diag_has_code(&diags, "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED"));
        }
        px_arena_free(&arena);
    }
}

int main(void) {
    test_success_and_borrowed();
    test_preflight_failures();
    puts("c config04 lifecycle tests passed");
    return 0;
}
