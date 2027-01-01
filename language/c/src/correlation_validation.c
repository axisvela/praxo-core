#include "correlation_internal.h"

#include <string.h>

static const char *const REF_TYPES[] = {
    "scope", "correlation", "session", "process", "checkpoint", "run",
    "event", "namespace", "registryAgent", "principal", "instance",
    "policyEvaluation", "policyDecision", "approval", "grant",
    "humanDecision", "effect", "receipt", "operation", "twin",
    "assertion", "snapshot", "sandbox", "external",
};

bool pxc_validate_ref(PxArena *arena, const PxValue *value,
        const char *const *allowed_types, size_t allowed_count, bool untrusted,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (value == NULL || value->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const allowed_keys[] = {
        "source", "type", "id", "version", "verified",
    };
    for (size_t index = 0; index < value->as.object.len; index++) {
        if (!pxc_type_allowed(value->as.object.pairs[index].key,
                allowed_keys, 5)) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    const char *source = pxc_get_string(value, "source");
    if (!pxc_source_valid(source)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *rtype = pxc_get_string(value, "type");
    if (!pxc_ref_type_valid(rtype) ||
            !pxc_type_allowed(rtype, REF_TYPES,
                sizeof(REF_TYPES) / sizeof(REF_TYPES[0]))) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (allowed_count > 0 &&
            !pxc_type_allowed(rtype, allowed_types, allowed_count)) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *id_value = px_obj_get(value, "id");
    if (id_value == NULL || id_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *rid = id_value->as.string;
    if (rid[0] == '\0' || !pxc_trimmed(rid) || pxc_utf8_len(rid) > 256 ||
            pxc_has_control(rid)) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "source", px_str(arena, source));
    px_obj_set(arena, result, "type", px_str(arena, rtype));
    px_obj_set(arena, result, "id", px_str(arena, rid));
    PxValue *version_value = px_obj_get(value, "version");
    if (version_value != NULL) {
        if (version_value->type != PX_STR || version_value->as.string[0] == '\0' ||
                pxc_utf8_len(version_value->as.string) > 64 ||
                pxc_has_control(version_value->as.string)) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "version",
            px_str(arena, version_value->as.string));
    }
    bool verified = false;
    PxValue *verified_value = px_obj_get(value, "verified");
    if (verified_value != NULL) {
        if (verified_value->type != PX_BOOL) {
            return pxc_fail(error, PXC_INVALID);
        }
        verified = verified_value->as.boolean;
    }
    if (untrusted) {
        verified = false;
    }
    px_obj_set(arena, result, "verified", px_bool(arena, verified));
    if (out != NULL) {
        *out = result;
    }
    return true;
}

bool pxc_validate_link(PxArena *arena, const PxValue *value, bool untrusted,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (value == NULL || value->type != PX_OBJ || value->as.object.len != 2 ||
            px_obj_get(value, "type") == NULL ||
            px_obj_get(value, "target") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *type_value = px_obj_get(value, "type");
    if (type_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *const *allowed = NULL;
    size_t allowed_count = 0;
    if (!pxc_edge_types(type_value->as.string, &allowed, &allowed_count)) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *target = NULL;
    if (!pxc_validate_ref(arena, px_obj_get(value, "target"), allowed,
            allowed_count, untrusted, &target, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "type", px_str(arena, type_value->as.string));
    px_obj_set(arena, result, "target", target);
    if (out != NULL) {
        *out = result;
    }
    return true;
}

bool pxc_validate_snapshot(PxArena *arena, const PxValue *value,
        bool untrusted, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (value == NULL || value->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const fields[] = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
        "checkpointRef", "domainRefs", "causalLinks",
    };
    for (size_t index = 0; index < value->as.object.len; index++) {
        if (!pxc_type_allowed(value->as.object.pairs[index].key, fields, 13)) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    PxValue *result = px_obj(arena);
    static const char *const string_fields[] = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId",
    };
    for (size_t index = 0; index < 6; index++) {
        const char *key = string_fields[index];
        PxValue *item = px_obj_get(value, key);
        if (item == NULL) {
            continue;
        }
        const char *text = strcmp(key, "sessionId") == 0 ?
            pxc_valid_session_value(item) : pxc_valid_id_value(item);
        if (text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, key, px_str(arena, text));
    }
    const char *run_id = pxc_get_string(result, "runId");
    const char *parent_id = pxc_get_string(result, "parentRunId");
    if (run_id != NULL && parent_id != NULL && strcmp(run_id, parent_id) == 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    struct {
        const char *key;
        const char *type;
    } ref_fields[] = {
        {"scopeRef", "scope"},
        {"correlationRef", "correlation"},
        {"sessionRef", "session"},
        {"processRef", "process"},
        {"checkpointRef", "checkpoint"},
    };
    for (size_t index = 0; index < 5; index++) {
        PxValue *item = px_obj_get(value, ref_fields[index].key);
        if (item == NULL) {
            continue;
        }
        PxValue *ref = NULL;
        const char *allowed[1] = {ref_fields[index].type};
        if (!pxc_validate_ref(arena, item, allowed, 1, untrusted, &ref,
                error)) {
            return false;
        }
        px_obj_set(arena, result, ref_fields[index].key, ref);
    }
    PxValue *raw_domain = px_obj_get(value, "domainRefs");
    if (raw_domain != NULL) {
        if (raw_domain->type != PX_ARR ||
                raw_domain->as.array.len > PXC_MAX_DOMAIN_REFS) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *merged = px_arr(arena);
        for (size_t index = 0; index < raw_domain->as.array.len; index++) {
            PxValue *ref = NULL;
            if (!pxc_validate_ref(arena, raw_domain->as.array.items[index],
                    NULL, 0, untrusted, &ref, error)) {
                return false;
            }
            bool duplicate = false;
            for (size_t pos = 0; pos < merged->as.array.len; pos++) {
                if (pxc_same_ref_key(merged->as.array.items[pos], ref)) {
                    duplicate = true;
                    break;
                }
            }
            if (!duplicate) {
                px_arr_push(arena, merged, ref);
            }
        }
        if (merged->as.array.len > 0) {
            px_obj_set(arena, result, "domainRefs", merged);
        }
    }
    PxValue *raw_links = px_obj_get(value, "causalLinks");
    if (raw_links != NULL) {
        if (raw_links->type != PX_ARR ||
                raw_links->as.array.len > PXC_MAX_CAUSAL_LINKS) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *merged = px_arr(arena);
        for (size_t index = 0; index < raw_links->as.array.len; index++) {
            PxValue *link = NULL;
            if (!pxc_validate_link(arena, raw_links->as.array.items[index],
                    untrusted, &link, error)) {
                return false;
            }
            bool duplicate = false;
            for (size_t pos = 0; pos < merged->as.array.len; pos++) {
                if (pxc_same_link_key(merged->as.array.items[pos], link)) {
                    duplicate = true;
                    break;
                }
            }
            if (!duplicate) {
                px_arr_push(arena, merged, link);
            }
        }
        if (merged->as.array.len > 0) {
            px_obj_set(arena, result, "causalLinks", merged);
        }
    }
    if (pxc_byte_len(result) > PXC_MAX_SNAPSHOT_BYTES) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}

static bool ref_key_part_equal(const PxValue *left, const PxValue *right) {
    const char *keys[] = {"source", "type", "id"};
    for (size_t index = 0; index < 3; index++) {
        const char *a = pxc_get_string(left, keys[index]);
        const char *b = pxc_get_string(right, keys[index]);
        if (a == NULL || b == NULL || strcmp(a, b) != 0) {
            return false;
        }
    }
    PxValue *av = px_obj_get(left, "version");
    PxValue *bv = px_obj_get(right, "version");
    if (av == NULL && bv == NULL) {
        return true;
    }
    if (av == NULL || bv == NULL || av->type != PX_STR ||
            bv->type != PX_STR) {
        return false;
    }
    return strcmp(av->as.string, bv->as.string) == 0;
}

bool pxc_same_ref_key(const PxValue *left, const PxValue *right) {
    if (left == NULL || right == NULL || left->type != PX_OBJ ||
            right->type != PX_OBJ) {
        return false;
    }
    return ref_key_part_equal(left, right);
}

bool pxc_same_link_key(const PxValue *left, const PxValue *right) {
    if (left == NULL || right == NULL || left->type != PX_OBJ ||
            right->type != PX_OBJ) {
        return false;
    }
    const char *a = pxc_get_string(left, "type");
    const char *b = pxc_get_string(right, "type");
    if (a == NULL || b == NULL || strcmp(a, b) != 0) {
        return false;
    }
    return pxc_same_ref_key(px_obj_get(left, "target"),
        px_obj_get(right, "target"));
}

PxValue *pxc_project_ref(PxArena *arena, const PxValue *ref) {
    PxValue *result = px_obj(arena);
    const char *fields[] = {"source", "type", "id"};
    for (size_t index = 0; index < 3; index++) {
        const char *text = pxc_get_string(ref, fields[index]);
        if (text != NULL) {
            px_obj_set(arena, result, fields[index], px_str(arena, text));
        }
    }
    PxValue *version = px_obj_get(ref, "version");
    if (version != NULL && version->type == PX_STR) {
        px_obj_set(arena, result, "version", px_str(arena, version->as.string));
    }
    return result;
}

PxValue *pxc_copy_ref_verified(PxArena *arena, const PxValue *ref,
        bool verified) {
    PxValue *result = pxc_project_ref(arena, ref);
    px_obj_set(arena, result, "verified", px_bool(arena, verified));
    return result;
}

static bool pxc_validate(PxArena *arena, const PxValue *snapshot,
        bool untrusted, PxValue **out, const char **error) {
    return pxc_validate_snapshot(arena, snapshot, untrusted, out, error);
}

bool px_correlation_validate_ref(PxArena *arena, const PxValue *ref,
        const char *const *allowed_types, size_t allowed_count, bool untrusted,
        PxValue **out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    return pxc_validate_ref(arena, ref, allowed_types, allowed_count,
        untrusted, out, error);
}

bool px_correlation_validate_link(PxArena *arena, const PxValue *link,
        bool untrusted, PxValue **out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    return pxc_validate_link(arena, link, untrusted, out, error);
}

bool px_correlation_validate(PxArena *arena, const PxValue *snapshot,
        bool untrusted, PxValue **out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    return pxc_validate(arena, snapshot, untrusted, out, error);
}
