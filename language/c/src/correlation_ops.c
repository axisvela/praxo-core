#include "correlation_internal.h"

#include <string.h>

bool px_correlation_resume_run(PxArena *arena, const PxValue *previous,
        const char *new_run_id, const PxValue *checkpoint_ref,
        const char *relation, const PxValue *host_scope_ref, PxValue **out,
        const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *prior = NULL;
    if (!pxc_validate_snapshot(arena, previous, false, &prior, error)) {
        return false;
    }
    const char *previous_run = pxc_get_string(prior, "runId");
    if (previous_run == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (!pxc_valid_id_cstr(new_run_id)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (strcmp(previous_run, new_run_id) == 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (relation == NULL) {
        relation = "resume-of";
    }
    if (strcmp(relation, "resume-of") != 0 &&
            strcmp(relation, "retry-of") != 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "runId", px_str(arena, new_run_id));
    px_obj_set(arena, result, "rootRunId", px_str(arena, new_run_id));
    PxValue *links = px_arr(arena);
    PxValue *prior_target = px_obj(arena);
    px_obj_set(arena, prior_target, "source", px_str(arena, "praxo-core"));
    px_obj_set(arena, prior_target, "type", px_str(arena, "run"));
    px_obj_set(arena, prior_target, "id", px_str(arena, previous_run));
    px_obj_set(arena, prior_target, "verified", px_bool(arena, true));
    PxValue *prior_link = px_obj(arena);
    px_obj_set(arena, prior_link, "type", px_str(arena, relation));
    px_obj_set(arena, prior_link, "target", prior_target);
    px_arr_push(arena, links, prior_link);
    if (checkpoint_ref != NULL && checkpoint_ref->type != PX_NULL) {
        const char *allowed[1] = {"checkpoint"};
        PxValue *checkpoint = NULL;
        if (!pxc_validate_ref(arena, checkpoint_ref, allowed, 1, false,
                &checkpoint, error)) {
            return false;
        }
        px_obj_set(arena, result, "checkpointRef", checkpoint);
        PxValue *checkpoint_link = px_obj(arena);
        px_obj_set(arena, checkpoint_link, "type", px_str(arena, relation));
        px_obj_set(arena, checkpoint_link, "target", checkpoint);
        px_arr_push(arena, links, checkpoint_link);
    }
    const char *copy_fields[] = {"sessionId", "correlationRef", "processRef"};
    for (size_t index = 0; index < 3; index++) {
        PxValue *item = px_obj_get(prior, copy_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, result, copy_fields[index], item);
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
    px_obj_set(arena, result, "causalLinks", links);
    return pxc_validate_snapshot(arena, result, false, out, error);
}

bool px_correlation_add_causal_link(PxArena *arena, const PxValue *snapshot,
        const PxValue *link, bool untrusted, PxValue **out,
        const char **error) {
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
    PxValue *item = NULL;
    if (!pxc_validate_link(arena, link, untrusted, &item, error)) {
        return false;
    }
    PxValue *links = px_obj_get(validated, "causalLinks");
    size_t count = links != NULL ? links->as.array.len : 0;
    for (size_t index = 0; index < count; index++) {
        if (pxc_same_link_key(links->as.array.items[index], item)) {
            return pxc_validate_snapshot(arena, validated, false, out, error);
        }
    }
    if (count >= PXC_MAX_CAUSAL_LINKS) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *updated = px_arr(arena);
    for (size_t index = 0; index < count; index++) {
        px_arr_push(arena, updated, links->as.array.items[index]);
    }
    px_arr_push(arena, updated, item);
    px_obj_set(arena, validated, "causalLinks", updated);
    return pxc_validate_snapshot(arena, validated, false, out, error);
}

bool px_correlation_add_domain_ref(PxArena *arena, const PxValue *snapshot,
        const PxValue *ref, bool untrusted, PxValue **out, const char **error) {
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
    PxValue *item = NULL;
    if (!pxc_validate_ref(arena, ref, NULL, 0, untrusted, &item, error)) {
        return false;
    }
    PxValue *refs = px_obj_get(validated, "domainRefs");
    size_t count = refs != NULL ? refs->as.array.len : 0;
    for (size_t index = 0; index < count; index++) {
        PxValue *existing = refs->as.array.items[index];
        if (!pxc_same_ref_key(existing, item)) {
            continue;
        }
        PxValue *updated = px_arr(arena);
        for (size_t pos = 0; pos < count; pos++) {
            if (pos == index) {
                bool combined = px_get_bool(existing, "verified", false) &&
                    px_get_bool(item, "verified", false);
                px_arr_push(arena, updated,
                    pxc_copy_ref_verified(arena, existing, combined));
            } else {
                px_arr_push(arena, updated, refs->as.array.items[pos]);
            }
        }
        px_obj_set(arena, validated, "domainRefs", updated);
        return pxc_validate_snapshot(arena, validated, false, out, error);
    }
    if (count >= PXC_MAX_DOMAIN_REFS) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *updated = px_arr(arena);
    for (size_t index = 0; index < count; index++) {
        px_arr_push(arena, updated, refs->as.array.items[index]);
    }
    px_arr_push(arena, updated, item);
    px_obj_set(arena, validated, "domainRefs", updated);
    return pxc_validate_snapshot(arena, validated, false, out, error);
}

static PxValue *shallow_copy_object(PxArena *arena, const PxValue *object) {
    PxValue *result = px_obj(arena);
    for (size_t index = 0; index < object->as.object.len; index++) {
        px_obj_set(arena, result, object->as.object.pairs[index].key,
            object->as.object.pairs[index].value);
    }
    return result;
}

bool px_correlation_resolve_context(PxArena *arena,
        const PxValue *explicit_ctx, const PxValue *ambient,
        bool untrusted_explicit, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    bool has_explicit = explicit_ctx != NULL && explicit_ctx->type != PX_NULL;
    bool has_ambient = ambient != NULL && ambient->type != PX_NULL;
    if (!has_explicit && !has_ambient) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *a = NULL;
    PxValue *e = NULL;
    if (has_ambient && !pxc_validate_snapshot(arena, ambient, false, &a,
            error)) {
        return false;
    }
    if (has_explicit && !pxc_validate_snapshot(arena, explicit_ctx,
            untrusted_explicit, &e, error)) {
        return false;
    }
    if (e == NULL) {
        *out = pxc_clone(arena, a);
        return true;
    }
    if (a == NULL) {
        *out = pxc_clone(arena, e);
        return true;
    }
    const char *string_fields[] = {
        "runId", "rootRunId", "sessionId", "parentRunId",
    };
    for (size_t index = 0; index < 4; index++) {
        const char *left = pxc_get_string(a, string_fields[index]);
        const char *right = pxc_get_string(e, string_fields[index]);
        if (left != NULL && right != NULL && strcmp(left, right) != 0) {
            return pxc_fail(error, PXC_CONFLICT);
        }
    }
    const char *ref_fields[] = {
        "scopeRef", "correlationRef", "sessionRef", "processRef",
        "checkpointRef",
    };
    for (size_t index = 0; index < 5; index++) {
        PxValue *left = px_obj_get(a, ref_fields[index]);
        PxValue *right = px_obj_get(e, ref_fields[index]);
        if (left != NULL && right != NULL &&
                !pxc_same_ref_key(left, right)) {
            return pxc_fail(error, PXC_CONFLICT);
        }
    }
    PxValue *merged = shallow_copy_object(arena, a);
    for (size_t index = 0; index < 4; index++) {
        if (px_obj_get(merged, string_fields[index]) == NULL) {
            PxValue *item = px_obj_get(e, string_fields[index]);
            if (item != NULL) {
                px_obj_set(arena, merged, string_fields[index], item);
            }
        }
    }
    const char *overrides[] = {"actionId", "attemptId"};
    for (size_t index = 0; index < 2; index++) {
        PxValue *item = px_obj_get(e, overrides[index]);
        if (item != NULL) {
            px_obj_set(arena, merged, overrides[index], item);
        }
    }
    for (size_t index = 0; index < 5; index++) {
        PxValue *left = px_obj_get(a, ref_fields[index]);
        PxValue *right = px_obj_get(e, ref_fields[index]);
        if (left != NULL && right != NULL) {
            bool combined = px_get_bool(left, "verified", false) &&
                px_get_bool(right, "verified", false);
            px_obj_set(arena, merged, ref_fields[index],
                pxc_copy_ref_verified(arena, right, combined));
        } else if (right != NULL) {
            px_obj_set(arena, merged, ref_fields[index], pxc_clone(arena, right));
        }
    }
    struct DomainEntry {
        const PxValue *ref;
        bool verified;
    } domain[PXC_MAX_DOMAIN_REFS * 2];
    size_t domain_count = 0;
    PxValue *a_domain = px_obj_get(a, "domainRefs");
    PxValue *e_domain = px_obj_get(e, "domainRefs");
    for (int side = 0; side < 2; side++) {
        PxValue *list = side == 0 ? a_domain : e_domain;
        if (list == NULL) {
            continue;
        }
        for (size_t index = 0; index < list->as.array.len; index++) {
            const PxValue *ref = list->as.array.items[index];
            bool verified = px_get_bool(ref, "verified", false);
            bool found = false;
            for (size_t pos = 0; pos < domain_count; pos++) {
                if (pxc_same_ref_key(domain[pos].ref, ref)) {
                    domain[pos].verified = domain[pos].verified || verified;
                    found = true;
                    break;
                }
            }
            if (!found && domain_count < PXC_MAX_DOMAIN_REFS * 2) {
                domain[domain_count].ref = ref;
                domain[domain_count].verified = verified;
                domain_count += 1;
            }
        }
    }
    if (domain_count > 0) {
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < domain_count; index++) {
            px_arr_push(arena, array,
                pxc_copy_ref_verified(arena, domain[index].ref,
                    domain[index].verified));
        }
        px_obj_set(arena, merged, "domainRefs", array);
    }
    const PxValue *links[PXC_MAX_CAUSAL_LINKS * 2];
    size_t link_count = 0;
    for (int side = 0; side < 2; side++) {
        PxValue *list = px_obj_get(side == 0 ? a : e, "causalLinks");
        if (list == NULL) {
            continue;
        }
        for (size_t index = 0; index < list->as.array.len; index++) {
            const PxValue *link = list->as.array.items[index];
            bool found = false;
            for (size_t pos = 0; pos < link_count; pos++) {
                if (pxc_same_link_key(links[pos], link)) {
                    links[pos] = link;
                    found = true;
                    break;
                }
            }
            if (!found && link_count < PXC_MAX_CAUSAL_LINKS * 2) {
                links[link_count++] = link;
            }
        }
    }
    if (link_count > 0) {
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < link_count; index++) {
            px_arr_push(arena, array, (PxValue *)links[index]);
        }
        px_obj_set(arena, merged, "causalLinks", array);
    }
    return pxc_validate_snapshot(arena, merged, false, out, error);
}

bool px_correlation_project(PxArena *arena, const PxValue *snapshot,
        bool include_scope_ref, bool include_domain_refs, PxValue **out,
        const char **error) {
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
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "specVersion",
        px_str(arena, PRAXO_CORRELATION_SPEC_VERSION));
    static const char *const string_fields[] = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId",
    };
    for (size_t index = 0; index < 6; index++) {
        PxValue *item = px_obj_get(validated, string_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, result, string_fields[index], item);
        }
    }
    static const char *const ref_fields[] = {
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
    };
    for (size_t index = 0; index < 4; index++) {
        PxValue *item = px_obj_get(validated, ref_fields[index]);
        if (item != NULL) {
            px_obj_set(arena, result, ref_fields[index],
                pxc_project_ref(arena, item));
        }
    }
    if (include_scope_ref) {
        PxValue *item = px_obj_get(validated, "scopeRef");
        if (item != NULL) {
            px_obj_set(arena, result, "scopeRef", pxc_project_ref(arena, item));
        }
    }
    if (include_domain_refs) {
        PxValue *item = px_obj_get(validated, "domainRefs");
        if (item != NULL) {
            PxValue *array = px_arr(arena);
            for (size_t index = 0; index < item->as.array.len; index++) {
                px_arr_push(arena, array,
                    pxc_project_ref(arena, item->as.array.items[index]));
            }
            px_obj_set(arena, result, "domainRefs", array);
        }
    }
    PxValue *links = px_obj_get(validated, "causalLinks");
    if (links != NULL) {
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
        px_obj_set(arena, result, "causalLinks", array);
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}
