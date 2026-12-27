#include "praxo_config04.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int model_factories;
    int model_calls;
    int tool_calls;
    PxValue *doc;
    const char *mcp_mode;
    const char *binding_id;
    const char *binding_name;
    const char *const *caps;
    size_t cap_count;
} C4ManifestState;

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
    assert(path != NULL);
    snprintf(path, n, "%s/%s", root, relative);
    free(root);
    char *text = px_read_file(path);
    free(path);
    assert(text != NULL);
    return text;
}

static PxValue *c4_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    C4ManifestState *state = ctx;
    state->model_calls++;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *c4_invoke(PxArena *arena, PxValue *arguments, void *ctx) {
    (void)arguments;
    C4ManifestState *state = ctx;
    state->tool_calls++;
    return px_str(arena, "ok");
}

static const char *c4_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static bool c4_model_bind(const char *adapter, const char *model,
        const PxConfig04ModelHints *hints, PxConfig04Model *out, void *ctx) {
    (void)adapter;
    (void)model;
    (void)hints;
    C4ManifestState *state = ctx;
    state->model_factories++;
    out->generate = c4_model;
    out->ctx = state;
    return true;
}

static bool c4_tool_bind(const char *name, const char *binding,
        PxConfig04Tool *out, void *ctx) {
    (void)binding;
    C4ManifestState *state = ctx;
    out->name = name;
    out->invoke = c4_invoke;
    out->ctx = state;
    return true;
}

static bool c4_policy_bind(const char *binding, PxConfig04Policy *out,
        void *ctx) {
    (void)binding;
    out->authorize = c4_authorize;
    out->ctx = ctx;
    return true;
}

static PxConfig04McpLookup c4_mcp(const char *id, const char *binding,
        PxConfig04MCPBinding *out, void *ctx) {
    C4ManifestState *state = ctx;
    if (state->mcp_mode != NULL) {
        if (strcmp(state->mcp_mode, "absent") == 0) {
            return PX_CONFIG04_MCP_ABSENT;
        }
        out->id = strcmp(state->mcp_mode, "mismatched") == 0
            ? id : state->binding_id;
        out->binding = strcmp(state->mcp_mode, "mismatched") == 0
            ? "wrong.binding.v1" : state->binding_name;
        out->capabilities = state->caps;
        out->capability_count = state->cap_count;
        out->owned = false;
        if (strcmp(state->mcp_mode, "mismatched") == 0) {
            out->id = id;
        }
        return PX_CONFIG04_MCP_FOUND;
    }
    PxValue *servers = px_obj_get(state->doc, "mcpServers");
    if (servers == NULL || servers->type != PX_ARR) {
        return PX_CONFIG04_MCP_ABSENT;
    }
    for (size_t i = 0; i < servers->as.array.len; i++) {
        PxValue *server = servers->as.array.items[i];
        if (server == NULL || server->type != PX_OBJ) {
            continue;
        }
        const char *sid = px_get_str(server, "id");
        const char *sb = px_get_str(server, "binding");
        if (sid != NULL && sb != NULL && strcmp(sid, id) == 0
                && strcmp(sb, binding) == 0) {
            out->id = sid;
            out->binding = sb;
            PxValue *cap_arr = px_obj_get(server, "capabilities");
            if (cap_arr != NULL && cap_arr->type == PX_ARR) {
                const char **caps = calloc(cap_arr->as.array.len,
                    sizeof(*caps));
                for (size_t k = 0; k < cap_arr->as.array.len; k++) {
                    caps[k] = cap_arr->as.array.items[k]->as.string;
                }
                out->capabilities = caps;
                out->capability_count = cap_arr->as.array.len;
            }
            out->owned = false;
            return PX_CONFIG04_MCP_FOUND;
        }
    }
    return PX_CONFIG04_MCP_ABSENT;
}

static bool c4_ext_supported(const char *id, void *ctx) {
    (void)id;
    (void)ctx;
    return true;
}

static bool c4_ext_plan(const char *id, const PxValue *config,
        PxConfig04ExtensionPlan *out, void *ctx) {
    (void)config;
    (void)ctx;
    out->id = id;
    out->version = "1.0.0";
    out->digest = "sha256:fixture";
    return true;
}

static bool c4_ext_verify(const PxConfig04ExtensionPlan *plan, void *ctx) {
    (void)plan;
    (void)ctx;
    return true;
}

static void *c4_ext_install(const PxConfig04ExtensionPlan *plan, void *ctx) {
    (void)plan;
    return ctx;
}

static bool c4_ext_activate(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    (void)plan;
    (void)installed;
    (void)ctx;
    return true;
}

static bool c4_ext_cleanup(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    (void)plan;
    (void)installed;
    (void)ctx;
    return true;
}

static void make_host(PxConfig04Host *host, C4ManifestState *state,
        const char *const *caps, size_t cap_count) {
    memset(host, 0, sizeof(*host));
    host->ctx = state;
    host->model = c4_model_bind;
    host->tool = c4_tool_bind;
    host->policy = c4_policy_bind;
    host->capabilities = caps;
    host->capability_count = cap_count;
    host->mcp_server = c4_mcp;
    host->extension_supported = c4_ext_supported;
    host->extension_plan = c4_ext_plan;
    host->extension_verify = c4_ext_verify;
    host->extension_install = c4_ext_install;
    host->extension_activate = c4_ext_activate;
    host->extension_cleanup = c4_ext_cleanup;
}

static bool diag_has(const PxConfig04Diagnostics *diags, const char *stage,
        const char *code) {
    for (size_t i = 0; i < diags->len; i++) {
        if (strcmp(diags->items[i].stage, stage) == 0
                && strcmp(diags->items[i].code, code) == 0) {
            return true;
        }
    }
    return false;
}

static const char *decision_of(const PxConfig04Diagnostics *diags) {
    if (diags == NULL || diags->len == 0) {
        return "accepted";
    }
    const char *code = diags->items[0].code;
    if (strcmp(code, "CONFIG_CONTRACT_UNSUPPORTED") == 0) {
        return "contract-denied";
    }
    if (strcmp(code, "CONFIG_CAPABILITY_UNSUPPORTED") == 0) {
        return "capability-denied";
    }
    if (strcmp(code, "CONFIG_BINDING_UNRESOLVED") == 0) {
        return "binding-denied";
    }
    if (strcmp(code, "CONFIG_SCHEMA_INVALID") == 0) {
        return "schema-denied";
    }
    return "unexpected";
}

static void test_manifest_40(const char *root) {
    char path[1024];
    snprintf(path, sizeof(path), "%s/spec/contract-0.4.0/config-manifest.json",
        root);
    char *manifest_text = px_read_file(path);
    assert(manifest_text != NULL);
    PxArena top;
    px_arena_init(&top);
    PxValue *manifest = px_parse(&top, manifest_text);
    free(manifest_text);
    assert(manifest != NULL);
    PxValue *cases = px_obj_get(manifest, "cases");
    assert(cases != NULL && cases->type == PX_ARR && cases->as.array.len == 40);
    const char *const default_caps[] = {"final-tool-reauthorization"};
    for (size_t i = 0; i < cases->as.array.len; i++) {
        PxValue *item = cases->as.array.items[i];
        const char *file = px_get_str(item, "file");
        const char *source = px_get_str(item, "source");
        assert(strcmp(px_get_str(manifest, "targetSpecVersion"), "0.4.0") == 0);
        (void)source;
        char fixture[1024];
        snprintf(fixture, sizeof(fixture),
            "%s/spec/portable-config/%s", root, file);
        char *raw = px_read_file(fixture);
        assert(raw != NULL);
        char *upgraded = upgrade04(raw);
        free(raw);
        bool valid = px_get_bool(item, "valid", false);
        bool allow = px_get_bool(item, "hostAllowNoPolicy", false);
        PxArena arena;
        px_arena_init(&arena);
        PxConfig04Diagnostics diags = {0};
        bool validated = px_config04_validate(&arena, upgraded, allow, &diags);
        assert(validated == valid);
        if (!valid) {
            PxValue *expect = px_obj_get(item, "expect");
            assert(expect != NULL && expect->type == PX_ARR);
            for (size_t k = 0; k < expect->as.array.len; k++) {
                const char *stage = px_get_str(expect->as.array.items[k], "stage");
                const char *code = px_get_str(expect->as.array.items[k], "code");
                assert(diag_has(&diags, stage, code));
            }
        }
        C4ManifestState state;
        memset(&state, 0, sizeof(state));
        state.doc = px_parse(&arena, upgraded);
        PxConfig04Host host;
        make_host(&host, &state, default_caps, 1);
        PxConfig04LoadOptions options;
        px_config04_load_options_init(&options);
        options.host_allow_no_policy = allow;
        options.open_timeout_ms = 2000;
        options.cleanup_timeout_ms = 2000;
        PxConfig04Diagnostics result_diags = {0};
        PxConfig04Assembly *assembly = px_config04_assemble(upgraded, &host,
            &options, &arena, &result_diags);
        if (valid) {
            assert(assembly != NULL);
            PxConfig04Report report;
            px_config04_assembly_report(assembly, &report);
            assert(report.revision != NULL && strlen(report.revision) == 64);
            PxArena run_arena;
            px_arena_init(&run_arena);
            PxAgentResult result;
            const char *error = px_config04_assembly_run(assembly,
                &run_arena, "manifest", "go", &result);
            assert(error == NULL && strcmp(result.output, "done") == 0);
            px_arena_free(&run_arena);
            assert(px_config04_assembly_release(assembly, &result_diags));
            px_config04_assembly_free(assembly);
        } else {
            assert(assembly == NULL);
            PxValue *expect = px_obj_get(item, "expect");
            for (size_t k = 0; k < expect->as.array.len; k++) {
                const char *stage = px_get_str(expect->as.array.items[k], "stage");
                const char *code = px_get_str(expect->as.array.items[k], "code");
                assert(diag_has(&result_diags, stage, code));
            }
        }
        free(upgraded);
        px_arena_free(&arena);
    }
    px_arena_free(&top);
    puts("c config04 manifest 40 cases passed");
}

static void test_configuration_scenarios(const char *root) {
    char path[1024];
    snprintf(path, sizeof(path), "%s/spec/contract-0.4.0/configuration.json",
        root);
    char *fixture_text = px_read_file(path);
    assert(fixture_text != NULL);
    PxArena top;
    px_arena_init(&top);
    PxValue *fixture = px_parse(&top, fixture_text);
    free(fixture_text);
    assert(fixture != NULL);
    PxValue *cases = px_obj_get(fixture, "cases");
    assert(cases != NULL && cases->type == PX_ARR && cases->as.array.len == 8);
    PxValue *binding = px_obj_get(fixture, "binding");
    const char *binding_id = px_get_str(binding, "id");
    const char *binding_name = px_get_str(binding, "binding");
    PxValue *binding_caps = px_obj_get(binding, "capabilities");
    for (size_t i = 0; i < cases->as.array.len; i++) {
        PxValue *item = cases->as.array.items[i];
        const char *id = px_get_str(item, "id");
        PxArena arena;
        px_arena_init(&arena);
        PxValue *document = px_parse(&arena,
            px_stringify(&top, px_obj_get(fixture, "document")));
        px_obj_set(&top, document, "contractVersion",
            px_str(&top, "0.4.0"));
        PxValue *servers = px_obj_get(document, "mcpServers");
        PxValue *server = servers->as.array.items[0];
        PxValue *required = px_obj_get(item, "required");
        if (required != NULL) {
            px_obj_set(&arena, server, "required",
                px_bool(&arena, required->as.boolean));
        }
        const char *inline_cmd = px_get_str(item, "inlineCommand");
        if (inline_cmd != NULL) {
            px_obj_set(&arena, server, "command", px_str(&arena, inline_cmd));
        }
        const char *installed = px_get_str(item, "installedContract");
        if (installed != NULL) {
            px_obj_set(&arena, document, "contractVersion",
                px_str(&arena, installed));
        }
        const char *mode = px_get_str(item, "bindings");
        C4ManifestState state;
        memset(&state, 0, sizeof(state));
        state.doc = document;
        state.mcp_mode = mode;
        state.binding_id = binding_id;
        state.binding_name = binding_name;
        PxValue *caps_arr = px_obj_get(item, "hostCapabilities");
        const char *const default_caps[] = {"final-tool-reauthorization"};
        const char *scenario_caps[16];
        size_t scenario_cap_count = 0;
        const char *const *cap_ptrs = default_caps;
        size_t cap_count = 1;
        if (caps_arr != NULL && caps_arr->type == PX_ARR) {
            for (size_t k = 0; k < caps_arr->as.array.len && k < 16; k++) {
                scenario_caps[k] = caps_arr->as.array.items[k]->as.string;
            }
            scenario_cap_count = caps_arr->as.array.len;
            cap_ptrs = scenario_caps;
            cap_count = scenario_cap_count;
        }
        if (mode != NULL && strcmp(mode, "missing-capability") == 0) {
            const char *only_list[] = {"tools.list"};
            state.caps = (const char *const *)only_list;
            state.cap_count = 1;
        } else if (binding_caps != NULL) {
            const char *caps[16];
            for (size_t k = 0; k < binding_caps->as.array.len && k < 16; k++) {
                caps[k] = binding_caps->as.array.items[k]->as.string;
            }
            static const char *scenario_binding_caps[16];
            for (size_t k = 0; k < binding_caps->as.array.len && k < 16; k++) {
                scenario_binding_caps[k] = caps[k];
            }
            state.caps = scenario_binding_caps;
            state.cap_count = binding_caps->as.array.len;
        }
        PxConfig04Host host;
        make_host(&host, &state, cap_ptrs, cap_count);
        char *raw = px_stringify(&arena, document);
        PxConfig04Diagnostics diags = {0};
        PxConfig04LoadOptions options;
        px_config04_load_options_init(&options);
        PxConfig04Assembly *assembly = px_config04_assemble(raw, &host,
            &options, &arena, &diags);
        const char *decision = decision_of(assembly == NULL ? &diags : NULL);
        PxValue *expect = px_obj_get(item, "expect");
        const char *expected = px_get_str(expect, "decision");
        if (strcmp(decision, expected) != 0) {
            fprintf(stderr, "%s: decision %s != %s\n", id, decision, expected);
            assert(false);
        }
        PxValue *expected_skipped = px_obj_get(expect, "skipped");
        if (assembly != NULL) {
            PxConfig04Report report;
            px_config04_assembly_report(assembly, &report);
            size_t expected_count = expected_skipped != NULL
                && expected_skipped->type == PX_ARR
                ? expected_skipped->as.array.len : 0;
            assert(report.skipped_mcp_server_count == expected_count);
            for (size_t k = 0; k < expected_count; k++) {
                assert(strcmp(report.skipped_mcp_servers[k],
                    expected_skipped->as.array.items[k]->as.string) == 0);
            }
            PxArena run_arena;
            px_arena_init(&run_arena);
            PxAgentResult result;
            assert(px_config04_assembly_run(assembly, &run_arena, id, "go",
                &result) == NULL);
            assert(strcmp(result.output, "done") == 0);
            px_arena_free(&run_arena);
            assert(state.model_calls == 1);
            PxConfig04Diagnostics release_diags = {0};
            assert(px_config04_assembly_release(assembly, &release_diags));
            px_config04_assembly_free(assembly);
        } else {
            assert(strcmp(decision, "accepted") != 0);
        }
        px_arena_free(&arena);
    }
    px_arena_free(&top);
    puts("c config04 configuration scenarios 8 cases passed");
}

#ifdef _WIN32
#include <windows.h>
#include <dbghelp.h>
#pragma comment(lib, "dbghelp.lib")
static void temp_out(const char *s) {
    DWORD n = 0;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), s, (DWORD)strlen(s), &n, NULL);
}
static LONG WINAPI praxo_temp_dump_handler(EXCEPTION_POINTERS *info) {
    char modPath[1024];
    GetModuleFileNameA(NULL, modPath, sizeof(modPath));
    char linebuf[1200];
    HANDLE hf = CreateFileA("praxo-temp-crash.dmp", GENERIC_WRITE, 0, NULL,
        CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hf != INVALID_HANDLE_VALUE) {
        MINIDUMP_EXCEPTION_INFORMATION mei;
        mei.ThreadId = GetCurrentThreadId();
        mei.ExceptionPointers = info;
        mei.ClientPointers = FALSE;
        MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), hf,
            MiniDumpWithFullMemory, info ? &mei : NULL, NULL, NULL);
        CloseHandle(hf);
        temp_out("WROTE praxo-temp-crash.dmp\n");
    }

    SymSetOptions(SYMOPT_LOAD_LINES | SYMOPT_UNDNAME);
    SymInitialize(GetCurrentProcess(), NULL, FALSE);
    DWORD64 base = (DWORD64)GetModuleHandleA(NULL);
    DWORD64 loaded = SymLoadModule64(GetCurrentProcess(), NULL, modPath, NULL, base, 0);
    snprintf(linebuf, sizeof(linebuf), "SymLoadModule64 base=0x%llx loaded=0x%llx err=%lu\n",
             (unsigned long long)base, (unsigned long long)loaded, GetLastError());
    temp_out(linebuf);

    char sym_storage[sizeof(SYMBOL_INFO) + 256];
    memset(sym_storage, 0, sizeof(sym_storage));
    SYMBOL_INFO *sym = (SYMBOL_INFO *)sym_storage;
    sym->SizeOfStruct = sizeof(SYMBOL_INFO);
    sym->MaxNameLen = 255;

    STACKFRAME64 sf;
    memset(&sf, 0, sizeof(sf));
    CONTEXT ctx = *info->ContextRecord;
    sf.AddrPC.Offset = ctx.Rip; sf.AddrPC.Mode = AddrModeFlat;
    sf.AddrStack.Offset = ctx.Rsp; sf.AddrStack.Mode = AddrModeFlat;
    sf.AddrFrame.Offset = ctx.Rbp; sf.AddrFrame.Mode = AddrModeFlat;

    temp_out("=== TEMP_STACKWALK_BEGIN ===\n");
    for (int frame = 0; frame < 20; frame++) {
        if (!StackWalk64(IMAGE_FILE_MACHINE_AMD64, GetCurrentProcess(),
                GetCurrentThreadId(), &sf, &ctx, NULL,
                SymFunctionTableAccess64, SymGetModuleBase64, NULL)) break;
        DWORD64 addr = sf.AddrPC.Offset;
        if (addr == 0) break;
        DWORD64 disp = 0, line_disp = 0;
        IMAGEHLP_LINE64 il;
        memset(&il, 0, sizeof(il));
        il.SizeOfStruct = sizeof(il);
        const char *fname = "??";
        char sfile[512] = "??";
        unsigned long lineno = 0;
        if (SymFromAddr(GetCurrentProcess(), addr, &disp, sym)) fname = sym->Name;
        if (SymGetLineFromAddr64(GetCurrentProcess(), addr, &line_disp, &il)) {
            lineno = il.LineNumber;
            strncpy(sfile, il.FileName, sizeof(sfile)-1);
        }
        snprintf(linebuf, sizeof(linebuf), "FRAME %2d: %s+0x%llx at %s:%lu (rva=0x%llx)\n",
                 frame, fname, (unsigned long long)disp, sfile, lineno,
                 (unsigned long long)(addr - base));
        temp_out(linebuf);
    }
    temp_out("=== TEMP_STACKWALK_END ===\n");
    return EXCEPTION_EXECUTE_HANDLER;
}
#endif

int main(void) {
#ifdef _WIN32
    SetUnhandledExceptionFilter(praxo_temp_dump_handler);
#endif
    char *root = px_repo_root();
    assert(root != NULL);
    test_manifest_40(root);
    test_configuration_scenarios(root);
    printf("c config04 tests passed\n");
    free(root);
    return 0;
}
