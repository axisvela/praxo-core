#include "correlation_internal.h"

#include <string.h>

#define PXC_MCP_META_KEY "praxo.correlation/0.5.0"
#define PXC_PROP_KIND "praxo/correlation"

bool px_correlation_encode_envelope(PxArena *arena, const PxValue *snapshot,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *validated = NULL;
    if (!pxc_validate_snapshot(arena, snapshot, false, &validated, error)) {
        return false;
    }
    const char *run_id = pxc_get_string(validated, "runId");
    const char *root_id = pxc_get_string(validated, "rootRunId");
    if (run_id == NULL || root_id == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *envelope = px_obj(arena);
    px_obj_set(arena, envelope, "kind", px_str(arena, PXC_PROP_KIND));
    px_obj_set(arena, envelope, "version",
        px_str(arena, PRAXO_CORRELATION_SPEC_VERSION));
    px_obj_set(arena, envelope, "runId", px_str(arena, run_id));
    px_obj_set(arena, envelope, "rootRunId", px_str(arena, root_id));
    PxValue *session = px_obj_get(validated, "sessionId");
    if (session != NULL) {
        px_obj_set(arena, envelope, "sessionId", session);
    }
    static const char *const ref_fields[] = {
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
    };
    for (size_t index = 0; index < 4; index++) {
        PxValue *item = px_obj_get(validated, ref_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, envelope, ref_fields[index],
                pxc_project_ref(arena, item));
        }
    }
    PxValue *domain = px_obj_get(validated, "domainRefs");
    if (domain != NULL) {
        if (domain->as.array.len > PXC_MAX_ENVELOPE_DOMAIN_REFS) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < domain->as.array.len; index++) {
            px_arr_push(arena, array,
                pxc_project_ref(arena, domain->as.array.items[index]));
        }
        px_obj_set(arena, envelope, "domainRefs", array);
    }
    PxValue *links = px_obj_get(validated, "causalLinks");
    if (links != NULL) {
        if (links->as.array.len > PXC_MAX_ENVELOPE_LINKS) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < links->as.array.len; index++) {
            PxValue *link = links->as.array.items[index];
            PxValue *projected = px_obj(arena);
            px_obj_set(arena, projected, "type",
                px_str(arena, pxc_get_string(link, "type")));
            px_obj_set(arena, projected, "target",
                pxc_project_ref(arena, px_obj_get(link, "target")));
            px_arr_push(arena, array, projected);
        }
        px_obj_set(arena, envelope, "causalLinks", array);
    }
    if (pxc_byte_len(envelope) > PXC_MAX_ENVELOPE_BYTES) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (out != NULL) {
        *out = envelope;
    }
    return true;
}

bool px_correlation_decode_envelope(PxArena *arena, const PxValue *envelope,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (envelope == NULL || envelope->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const allowed_keys[] = {
        "kind", "version", "runId", "rootRunId", "sessionId",
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
        "domainRefs", "causalLinks",
    };
    for (size_t index = 0; index < envelope->as.object.len; index++) {
        if (!pxc_type_allowed(envelope->as.object.pairs[index].key,
                allowed_keys, 11)) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    const char *kind = pxc_get_string(envelope, "kind");
    const char *version = pxc_get_string(envelope, "version");
    if (kind == NULL || strcmp(kind, PXC_PROP_KIND) != 0 || version == NULL ||
            strcmp(version, PRAXO_CORRELATION_SPEC_VERSION) != 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (pxc_byte_len(envelope) > PXC_MAX_ENVELOPE_BYTES) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *snapshot = px_obj(arena);
    static const char *const strings[] = {"runId", "rootRunId", "sessionId"};
    for (size_t index = 0; index < 3; index++) {
        PxValue *item = px_obj_get(envelope, strings[index]);
        if (item != NULL) {
            px_obj_set(arena, snapshot, strings[index], item);
        }
    }
    if (px_obj_get(snapshot, "runId") == NULL ||
            px_obj_get(snapshot, "rootRunId") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const ref_fields[] = {
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
    };
    for (size_t index = 0; index < 4; index++) {
        PxValue *item = px_obj_get(envelope, ref_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, snapshot, ref_fields[index], item);
        }
    }
    PxValue *domain = px_obj_get(envelope, "domainRefs");
    if (domain != NULL) {
        if (domain->type != PX_ARR ||
                domain->as.array.len > PXC_MAX_ENVELOPE_DOMAIN_REFS) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, snapshot, "domainRefs", domain);
    }
    PxValue *links = px_obj_get(envelope, "causalLinks");
    if (links != NULL) {
        if (links->type != PX_ARR ||
                links->as.array.len > PXC_MAX_ENVELOPE_LINKS) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, snapshot, "causalLinks", links);
    }
    return pxc_validate_snapshot(arena, snapshot, true, out, error);
}

bool px_correlation_encode_worker(PxArena *arena, const PxValue *snapshot,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *envelope = NULL;
    if (!px_correlation_encode_envelope(arena, snapshot, &envelope, error)) {
        return false;
    }
    char *canonical = pxc_canonical_json(arena, envelope);
    if (strlen(canonical) > PXC_MAX_ENVELOPE_BYTES) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (out != NULL) {
        *out = px_str(arena, canonical);
    }
    return true;
}

bool px_correlation_decode_worker(PxArena *arena, const PxValue *payload,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (payload == NULL || payload->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (strlen(payload->as.string) > PXC_MAX_ENVELOPE_BYTES) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *parsed = px_parse(arena, payload->as.string);
    if (parsed == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    return px_correlation_decode_envelope(arena, parsed, out, error);
}

bool px_correlation_encode_mcp_meta(PxArena *arena, const PxValue *snapshot,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *envelope = NULL;
    if (!px_correlation_encode_envelope(arena, snapshot, &envelope, error)) {
        return false;
    }
    PxValue *meta = px_obj(arena);
    px_obj_set(arena, meta, PXC_MCP_META_KEY, envelope);
    if (out != NULL) {
        *out = meta;
    }
    return true;
}

bool px_correlation_decode_mcp_meta(PxArena *arena, const PxValue *meta,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (meta == NULL || meta->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *entry = px_obj_get(meta, PXC_MCP_META_KEY);
    if (entry == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    return px_correlation_decode_envelope(arena, entry, out, error);
}

bool px_correlation_adopt_context(PxArena *arena, const PxValue *incoming,
        const char *local_run_id, const char *session_id,
        const PxValue *host_scope_ref, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *validated = NULL;
    if (!pxc_validate_snapshot(arena, incoming, true, &validated, error)) {
        return false;
    }
    const char *incoming_run = pxc_get_string(validated, "runId");
    if (incoming_run == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (!pxc_valid_id_cstr(local_run_id)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (strcmp(incoming_run, local_run_id) == 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "runId", px_str(arena, local_run_id));
    px_obj_set(arena, result, "rootRunId", px_str(arena, local_run_id));
    if (session_id != NULL) {
        px_obj_set(arena, result, "sessionId", px_str(arena, session_id));
    } else {
        PxValue *session = px_obj_get(validated, "sessionId");
        if (session != NULL) {
            px_obj_set(arena, result, "sessionId", session);
        }
    }
    static const char *const ref_fields[] = {
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
    };
    for (size_t index = 0; index < 4; index++) {
        PxValue *item = px_obj_get(validated, ref_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, result, ref_fields[index],
                pxc_copy_ref_verified(arena, item, false));
        }
    }
    if (host_scope_ref != NULL && host_scope_ref->type != PX_NULL) {
        const char *allowed[1] = {"scope"};
        PxValue *scope = NULL;
        if (!pxc_validate_ref(arena, host_scope_ref, allowed, 1, false,
                &scope, error)) {
            return false;
        }
        px_obj_set(arena, result, "scopeRef", scope);
    }
    PxValue *domain = px_obj_get(validated, "domainRefs");
    if (domain != NULL) {
        PxValue *array = px_arr(arena);
        size_t limit = domain->as.array.len;
        if (limit > PXC_MAX_ENVELOPE_DOMAIN_REFS) {
            limit = PXC_MAX_ENVELOPE_DOMAIN_REFS;
        }
        for (size_t index = 0; index < limit; index++) {
            px_arr_push(arena, array,
                pxc_copy_ref_verified(arena,
                    domain->as.array.items[index], false));
        }
        px_obj_set(arena, result, "domainRefs", array);
    }
    PxValue *links = px_arr(arena);
    PxValue *incoming_links = px_obj_get(validated, "causalLinks");
    if (incoming_links != NULL) {
        for (size_t index = 0; index < incoming_links->as.array.len; index++) {
            PxValue *link = incoming_links->as.array.items[index];
            PxValue *copy = px_obj(arena);
            px_obj_set(arena, copy, "type",
                px_str(arena, pxc_get_string(link, "type")));
            px_obj_set(arena, copy, "target",
                pxc_copy_ref_verified(arena,
                    px_obj_get(link, "target"), false));
            px_arr_push(arena, links, copy);
        }
    }
    PxValue *new_target = px_obj(arena);
    px_obj_set(arena, new_target, "source", px_str(arena, "praxo-core"));
    px_obj_set(arena, new_target, "type", px_str(arena, "run"));
    px_obj_set(arena, new_target, "id", px_str(arena, incoming_run));
    px_obj_set(arena, new_target, "verified", px_bool(arena, false));
    PxValue *new_link = px_obj(arena);
    px_obj_set(arena, new_link, "type", px_str(arena, "links-run"));
    px_obj_set(arena, new_link, "target", new_target);
    bool duplicate = false;
    for (size_t index = 0; index < links->as.array.len; index++) {
        if (pxc_same_link_key(links->as.array.items[index], new_link)) {
            duplicate = true;
            break;
        }
    }
    if (!duplicate) {
        px_arr_push(arena, links, new_link);
    }
    if (links->as.array.len > PXC_MAX_CAUSAL_LINKS) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (links->as.array.len > 0) {
        px_obj_set(arena, result, "causalLinks", links);
    }
    return pxc_validate_snapshot(arena, result, false, out, error);
}

bool px_correlation_adopt_worker_context(PxArena *arena,
        const PxValue *payload, const char *local_run_id,
        const char *session_id, const PxValue *host_scope_ref, PxValue **out,
        const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *incoming = NULL;
    if (!px_correlation_decode_worker(arena, payload, &incoming, error)) {
        if (out != NULL) {
            *out = NULL;
        }
        return false;
    }
    return px_correlation_adopt_context(arena, incoming, local_run_id,
        session_id, host_scope_ref, out, error);
}

bool px_correlation_adopt_mcp_context(PxArena *arena, const PxValue *meta,
        const char *local_run_id, const char *session_id,
        const PxValue *host_scope_ref, PxValue **out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *incoming = NULL;
    if (!px_correlation_decode_mcp_meta(arena, meta, &incoming, error)) {
        if (out != NULL) {
            *out = NULL;
        }
        return false;
    }
    return px_correlation_adopt_context(arena, incoming, local_run_id,
        session_id, host_scope_ref, out, error);
}
