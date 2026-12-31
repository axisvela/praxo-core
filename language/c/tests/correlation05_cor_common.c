#include "correlation05_cor_support.h"

#include <string.h>

PxValue *root_run(PxArena *arena, const char *id, const char *session) {
    PxValue *out = NULL;
    const char *error = NULL;
    if (!px_correlation_start_run(arena, NULL, id, session, NULL, &out,
            &error)) {
        return NULL;
    }
    return out;
}

PxValue *start_action(PxArena *arena, const PxValue *snap,
        const char *id) {
    PxValue *out = NULL;
    const char *error = NULL;
    if (!px_correlation_start_action(arena, snap, id, &out, &error)) {
        return NULL;
    }
    return out;
}

PxValue *start_attempt(PxArena *arena, const PxValue *snap,
        const char *id) {
    PxValue *out = NULL;
    const char *error = NULL;
    if (!px_correlation_start_attempt(arena, snap, id, &out, &error)) {
        return NULL;
    }
    return out;
}

PxValue *with_link(PxArena *arena, const PxValue *snap,
        const char *type, const char *source, const char *target_type,
        const char *id) {
    PxValue *target = px_obj(arena);
    px_obj_set(arena, target, "source", px_str(arena, source));
    px_obj_set(arena, target, "type", px_str(arena, target_type));
    px_obj_set(arena, target, "id", px_str(arena, id));
    PxValue *link = px_obj(arena);
    px_obj_set(arena, link, "type", px_str(arena, type));
    px_obj_set(arena, link, "target", target);
    PxValue *out = NULL;
    const char *error = NULL;
    if (!px_correlation_add_causal_link(arena, snap, link, false, &out,
            &error)) {
        return NULL;
    }
    return out;
}

PxValue *with_domain(PxArena *arena, const PxValue *snap,
        const char *source, const char *type, const char *id,
        const char *version) {
    PxValue *ref = px_obj(arena);
    px_obj_set(arena, ref, "source", px_str(arena, source));
    px_obj_set(arena, ref, "type", px_str(arena, type));
    px_obj_set(arena, ref, "id", px_str(arena, id));
    if (version != NULL) {
        px_obj_set(arena, ref, "version", px_str(arena, version));
    }
    PxValue *out = NULL;
    const char *error = NULL;
    if (!px_correlation_add_domain_ref(arena, snap, ref, false, &out,
            &error)) {
        return NULL;
    }
    return out;
}

const char *capture_validate(PxArena *arena, const char *json) {
    PxValue *value = px_parse(arena, json);
    PxValue *out = NULL;
    const char *error = NULL;
    if (px_correlation_validate(arena, value, false, &out, &error)) {
        return "ok";
    }
    return error != NULL ? error : PRAXO_CORRELATION_INVALID;
}

PxValue *array_of_field(PxArena *arena, const PxValue *list,
        const char *key) {
    PxValue *array = px_arr(arena);
    if (list != NULL && list->type == PX_ARR) {
        for (size_t index = 0; index < list->as.array.len; index++) {
            const char *text = px_get_str(list->as.array.items[index], key);
            px_arr_push(arena, array, text != NULL ? px_str(arena, text) :
                px_null(arena));
        }
    }
    return array;
}

PxValue *correlation05_run_scenario(const char *scenario,
        const PxValue *input, PxArena *arena) {
    if (input == NULL || input->type != PX_OBJ) {
        return NULL;
    }
    PxValue *result = correlation05_scenario_a(scenario, input, arena);
    if (result != NULL) {
        return result;
    }
    return correlation05_scenario_b(scenario, input, arena);
}
