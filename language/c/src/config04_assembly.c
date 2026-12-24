#include "config04_assembly_internal.h"

#include <stdlib.h>

static void publish_validation(PxArena *diag_arena,
        const PxConfig04DiagBuilder *b, PxConfig04Diagnostics *diagnostics) {
    if (!px_c4_diag_publish(diag_arena, b, diagnostics) && diagnostics != NULL) {
        diagnostics->items = NULL;
        diagnostics->len = 0;
    }
}

static void emit_simple(PxArena *arena, const char *stage, const char *code,
        const char *path, PxArena *diag_arena, PxConfig04Diagnostics *out) {
    PxConfig04DiagBuilder b;
    px_c4_diag_init(&b, arena);
    px_c4_diag_simple(&b, stage, code, path);
    publish_validation(diag_arena, &b, out);
}

static void fail_with_cleanup(PxConfig04Assembly *assembly,
        PxConfig04DiagBuilder *primary, PxArena *diag_arena,
        PxConfig04Diagnostics *diagnostics) {
    PxArena tmp;
    px_arena_init(&tmp);
    PxConfig04DiagBuilder cleanup;
    px_c4_diag_init(&cleanup, &tmp);
    px_c4_lifetime_cleanup(&assembly->lifetime,
        assembly->lifetime.cleanup_timeout_ms, &cleanup);
    for (size_t i = 0; i < cleanup.len; i++) {
        px_c4_diag_simple(primary, cleanup.items[i].stage,
            cleanup.items[i].code, cleanup.items[i].path);
    }
    px_arena_free(&tmp);
    publish_validation(diag_arena, primary, diagnostics);
}

static bool open_owned_transports(PxConfig04Assembly *assembly,
        const PxConfig04Plans *plans, PxConfig04DiagBuilder *primary) {
    const PxConfig04Host *host = &assembly->host;
    for (size_t i = 0; i < plans->mcp_count; i++) {
        const PxConfig04McpPlan *plan = &plans->mcp[i];
        if (!plan->owned || host->open_transport == NULL) {
            continue;
        }
        PxConfig04Lease *lease = px_c4_lease_create(host->close_transport,
            host->ctx);
        if (lease == NULL) {
            px_c4_diag_simple(primary, "binding", "CONFIG_BINDING_UNRESOLVED",
                plan->path);
            return false;
        }
        bool tracked = px_c4_lifetime_add_lease(&assembly->lifetime, lease,
            plan->path);
        if (tracked) {
            bool started = px_c4_lease_start_open(lease, host->open_transport,
                host->ctx, plan->id, plan->binding);
            if (started) {
                long long deadline = px_sync04_now_ms()
                    + assembly->lifetime.open_timeout_ms;
                px_sync04_lock(&lease->mu);
                while (!lease->open_done) {
                    long long rem = deadline - px_sync04_now_ms();
                    if (rem <= 0) {
                        break;
                    }
                    px_sync04_wait_ms(&lease->cv, &lease->mu, rem);
                }
                bool opened = lease->open_done && lease->resource != NULL;
                if (!opened) {
                    lease->closing = true;
                    px_sync04_broadcast(&lease->cv);
                }
                px_sync04_unlock(&lease->mu);
                if (opened) {
                    px_c4_lease_unref(lease);
                    continue;
                }
            } else {
                px_sync04_lock(&lease->mu);
                lease->closing = true;
                px_sync04_broadcast(&lease->cv);
                px_sync04_unlock(&lease->mu);
            }
        }
        px_c4_lease_unref(lease);
        px_c4_diag_simple(primary, "binding", "CONFIG_BINDING_UNRESOLVED",
            plan->path);
        return false;
    }
    return true;
}

static bool install_extensions(PxConfig04Assembly *assembly,
        const PxConfig04Plans *plans, PxConfig04DiagBuilder *primary) {
    const PxConfig04Host *host = &assembly->host;
    for (size_t i = 0; i < plans->ext_count; i++) {
        const PxConfig04ExtPlan *plan = &plans->ext[i];
        void *installed = host->extension_install(&plan->plan, host->ctx);
        if (installed == NULL) {
            px_c4_diag_simple(primary, "binding", "CONFIG_EXTENSION_UNRESOLVED",
                "extensions");
            return false;
        }
        if (!px_c4_lifetime_add_extension(&assembly->lifetime, installed,
                &plan->plan, host->extension_cleanup, host->ctx, "extensions")) {
            host->extension_cleanup(&plan->plan, installed, host->ctx);
            px_c4_diag_simple(primary, "binding", "CONFIG_EXTENSION_UNRESOLVED",
                "extensions");
            return false;
        }
        if (!host->extension_activate(&plan->plan, installed, host->ctx)) {
            px_c4_diag_simple(primary, "binding", "CONFIG_EXTENSION_UNRESOLVED",
                "extensions");
            return false;
        }
        assembly->ext_active[assembly->ext_active_count++] = plan->id;
    }
    return true;
}

void px_config04_load_options_init(PxConfig04LoadOptions *options) {
    if (options == NULL) {
        return;
    }
    options->host_allow_no_policy = false;
    options->max_steps_ceiling = 0;
    options->open_timeout_ms = 5000;
    options->cleanup_timeout_ms = 1000;
}

PxConfig04Assembly *px_config04_assemble_n(const char *data, size_t len,
        const PxConfig04Host *host, const PxConfig04LoadOptions *options,
        PxArena *diag_arena, PxConfig04Diagnostics *diagnostics) {
    if (diagnostics != NULL) {
        diagnostics->items = NULL;
        diagnostics->len = 0;
    }
    if (diag_arena == NULL) {
        return NULL;
    }
    PxConfig04LoadOptions opts;
    px_config04_load_options_init(&opts);
    if (options != NULL) {
        opts = *options;
        if (opts.open_timeout_ms == 0) {
            opts.open_timeout_ms = 5000;
        }
        if (opts.cleanup_timeout_ms == 0) {
            opts.cleanup_timeout_ms = 1000;
        }
    }
    if (opts.open_timeout_ms < 0 || opts.cleanup_timeout_ms < 0) {
        PxArena tmp;
        px_arena_init(&tmp);
        emit_simple(&tmp, "binding", "CONFIG_BINDING_UNRESOLVED", "",
            diag_arena, diagnostics);
        px_arena_free(&tmp);
        return NULL;
    }
    PxConfig04Assembly *assembly = calloc(1, sizeof(*assembly));
    if (assembly == NULL) {
        return NULL;
    }
    px_arena_init(&assembly->arena);
    assembly->host = host == NULL ? (PxConfig04Host){0} : *host;
    char *copy = px_arena_alloc(&assembly->arena, len + 1);
    if (copy == NULL) {
        px_arena_free(&assembly->arena);
        free(assembly);
        return NULL;
    }
    if (len > 0 && data != NULL) {
        memcpy(copy, data, len);
    }
    copy[len] = '\0';

    PxConfig04DiagBuilder vb;
    PxValue *root = NULL;
    bool valid = px_c4_validate_internal(&assembly->arena, copy, len,
        opts.host_allow_no_policy, &root, &vb);
    if (!valid) {
        publish_validation(diag_arena, &vb, diagnostics);
        px_arena_free(&assembly->arena);
        free(assembly);
        return NULL;
    }
    px_c4_sha256_hex((const unsigned char *)data, len, assembly->revision);
    if (!px_c4_lifetime_init(&assembly->lifetime, opts.open_timeout_ms,
            opts.cleanup_timeout_ms)) {
        emit_simple(&assembly->arena, "binding", "CONFIG_BINDING_UNRESOLVED", "",
            diag_arena, diagnostics);
        px_arena_free(&assembly->arena);
        free(assembly);
        return NULL;
    }
    assembly->lifetime_ready = true;

    PxConfig04Plans plans;
    PxConfig04DiagBuilder pb;
    px_c4_diag_init(&pb, &assembly->arena);
    bool ok = px_c4_preflight(assembly, root, &opts, &plans, &pb);
    if (ok) {
        ok = open_owned_transports(assembly, &plans, &pb);
        if (ok) {
            ok = install_extensions(assembly, &plans, &pb);
        }
    }
    if (!ok) {
        if (pb.len == 0) {
            px_c4_diag_simple(&pb, "binding", "CONFIG_BINDING_UNRESOLVED", "");
        }
        fail_with_cleanup(assembly, &pb, diag_arena, diagnostics);
        px_c4_lifetime_destroy(&assembly->lifetime);
        px_arena_free(&assembly->arena);
        free(assembly);
        return NULL;
    }
    px_c4_assembly_bind_options(assembly);
    return assembly;
}

PxConfig04Assembly *px_config04_assemble(const char *text,
        const PxConfig04Host *host, const PxConfig04LoadOptions *options,
        PxArena *diag_arena, PxConfig04Diagnostics *diagnostics) {
    return px_config04_assemble_n(text, text == NULL ? 0 : strlen(text), host,
        options, diag_arena, diagnostics);
}

bool px_config04_assembly_release(PxConfig04Assembly *assembly,
        PxConfig04Diagnostics *diagnostics) {
    if (diagnostics != NULL) {
        diagnostics->items = NULL;
        diagnostics->len = 0;
    }
    if (assembly == NULL) {
        return false;
    }
    PxArena tmp;
    px_arena_init(&tmp);
    PxConfig04DiagBuilder cleanup;
    px_c4_diag_init(&cleanup, &tmp);
    px_c4_lifetime_cleanup(&assembly->lifetime,
        assembly->lifetime.cleanup_timeout_ms, &cleanup);

    px_sync04_lock(&assembly->lifetime.cache_mu);
    PxConfig04Diagnostic *items = NULL;
    if (cleanup.len > 0) {
        items = px_arena_alloc(&assembly->arena,
            cleanup.len * sizeof(*items));
    }
    if (items != NULL) {
        for (size_t i = 0; i < cleanup.len; i++) {
            items[i].stage = cleanup.items[i].stage;
            items[i].code = cleanup.items[i].code;
            items[i].path = px_arena_strdup(&assembly->arena,
                cleanup.items[i].path == NULL ? "" : cleanup.items[i].path);
        }
    }
    px_sync04_unlock(&assembly->lifetime.cache_mu);
    px_arena_free(&tmp);
    if (diagnostics != NULL && items != NULL) {
        diagnostics->items = items;
        diagnostics->len = cleanup.len;
    }
    return cleanup.len == 0;
}

void px_config04_assembly_free(PxConfig04Assembly *assembly) {
    if (assembly == NULL) {
        return;
    }
    if (assembly->lifetime_ready) {
        px_config04_assembly_release(assembly, NULL);
        px_c4_lifetime_destroy(&assembly->lifetime);
    }
    px_arena_free(&assembly->arena);
    free(assembly);
}
