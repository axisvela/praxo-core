#include "correlation_internal.h"

#include <ctype.h>
#include <string.h>

typedef struct {
    const char *product;
    const char *kind;
    const char *core_type;
} PxcProductType;

static const PxcProductType PRODUCT_TYPES[] = {
    {"nomivela", "registryAgent", "registryAgent"},
    {"nomivela", "namespace", "namespace"},
    {"nomivela", "instance", "instance"},
    {"nomivela", "evidence", "external"},
    {"eidovela", "verifiedContext", "principal"},
    {"symbivela", "approval", "approval"},
    {"symbivela", "humanDecision", "humanDecision"},
    {"rheovela", "process", "process"},
    {"rheovela", "event", "event"},
    {"aegivela", "policyEvaluation", "policyEvaluation"},
    {"aegivela", "policyDecision", "policyDecision"},
    {"aegivela", "approval", "approval"},
    {"aegivela", "grant", "grant"},
    {"aegivela", "evidence", "external"},
    {"harmovela", "envelope", "correlation"},
    {"harmovela", "event", "event"},
    {"kelivela", "sandbox", "sandbox"},
    {"kelivela", "operation", "operation"},
    {"ontovela", "twin", "twin"},
    {"ontovela", "assertion", "assertion"},
    {"ontovela", "snapshot", "snapshot"},
    {"ontovela", "effect", "effect"},
    {"ontovela", "receipt", "receipt"},
};

static bool product_known(const char *product) {
    for (size_t index = 0;
            index < sizeof(PRODUCT_TYPES) / sizeof(PRODUCT_TYPES[0]);
            index++) {
        if (strcmp(PRODUCT_TYPES[index].product, product) == 0) {
            return true;
        }
    }
    return false;
}

static const char *product_type(const char *product, const char *kind) {
    for (size_t index = 0;
            index < sizeof(PRODUCT_TYPES) / sizeof(PRODUCT_TYPES[0]);
            index++) {
        if (strcmp(PRODUCT_TYPES[index].product, product) == 0 &&
                strcmp(PRODUCT_TYPES[index].kind, kind) == 0) {
            return PRODUCT_TYPES[index].core_type;
        }
    }
    return NULL;
}

static bool string_in(const char *value, const char *const *items,
        size_t count) {
    if (value == NULL) {
        return false;
    }
    for (size_t index = 0; index < count; index++) {
        if (strcmp(value, items[index]) == 0) {
            return true;
        }
    }
    return false;
}

static bool boolean_field(const PxValue *record, const char *key,
        bool *out, const char **error) {
    PxValue *value = px_obj_get(record, key);
    if (value == NULL || value->type != PX_BOOL) {
        return pxc_fail(error, PXC_INVALID);
    }
    *out = value->as.boolean;
    return true;
}

bool px_correlation_map_ref(PxArena *arena, const char *product,
        const char *kind, const PxValue *record, bool trusted, PxValue **out,
        const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (product == NULL || kind == NULL || !product_known(product)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *core_type = product_type(product, kind);
    if (core_type == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *id = pxc_require_text(record, "id");
    if (id == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *ref = px_obj(arena);
    px_obj_set(arena, ref, "source", px_str(arena, product));
    px_obj_set(arena, ref, "type", px_str(arena, core_type));
    px_obj_set(arena, ref, "id", px_str(arena, id));
    if (px_obj_get(record, "version") != NULL) {
        const char *version = pxc_require_text(record, "version");
        if (version == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, ref, "version", px_str(arena, version));
    }
    bool verified = false;
    PxValue *flag = px_obj_get(record, "verified");
    if (flag != NULL) {
        if (flag->type != PX_BOOL) {
            return pxc_fail(error, PXC_INVALID);
        }
        verified = flag->as.boolean;
    }
    if (!trusted) {
        verified = false;
    }
    px_obj_set(arena, ref, "verified", px_bool(arena, verified));
    const char *allowed[1] = {core_type};
    return pxc_validate_ref(arena, ref, allowed, 1, !trusted, out, error);
}

bool px_correlation_map_nomivela_evidence(PxArena *arena,
        const PxValue *record, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *source = pxc_require_text(record, "source");
    const char *correlation_id = pxc_require_text(record, "correlationId");
    if (source == NULL || correlation_id == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *id_value = px_obj_get(record, "id");
    char *evidence_id = NULL;
    if (id_value != NULL && pxc_py_truthy(id_value)) {
        if (id_value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        evidence_id = id_value->as.string;
    } else {
        size_t total = strlen(source) + 1 + strlen(correlation_id);
        evidence_id = px_arena_alloc(arena, total + 1);
        if (evidence_id == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        memcpy(evidence_id, source, strlen(source));
        evidence_id[strlen(source)] = ':';
        memcpy(evidence_id + strlen(source) + 1, correlation_id,
            strlen(correlation_id));
        evidence_id[total] = '\0';
    }
    PxValue *payload = px_obj(arena);
    px_obj_set(arena, payload, "id", px_str(arena, evidence_id));
    if (px_obj_get(record, "version") != NULL) {
        const char *version = pxc_require_text(record, "version");
        if (version == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, payload, "version", px_str(arena, version));
    }
    return px_correlation_map_ref(arena, "nomivela", "evidence", payload,
        false, out, error);
}

static char *join_colon3(PxArena *arena, const char *first, const char *second,
        const char *third) {
    size_t total = strlen(first) + 1 + strlen(second) + 1 + strlen(third);
    char *out = px_arena_alloc(arena, total + 1);
    if (out == NULL) {
        return NULL;
    }
    size_t pos = 0;
    size_t len = strlen(first);
    memcpy(out + pos, first, len);
    pos += len;
    out[pos++] = ':';
    len = strlen(second);
    memcpy(out + pos, second, len);
    pos += len;
    out[pos++] = ':';
    len = strlen(third);
    memcpy(out + pos, third, len);
    pos += len;
    out[pos] = '\0';
    return out;
}

static bool validate_eidovela_instance(PxArena *arena, const PxValue *value,
        PxValue **out, const char **error) {
    if (value == NULL || value->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *result = px_obj(arena);
    const char *keys[] = {"instanceId", "agentId"};
    for (size_t index = 0; index < 2; index++) {
        const char *text = pxc_require_text(value, keys[index]);
        if (text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, keys[index], px_str(arena, text));
    }
    const char *state = pxc_require_text(value, "state");
    static const char *const states[] = {
        "pending", "active", "quarantined", "terminated", "expired",
    };
    if (!string_in(state, states, 5)) {
        return pxc_fail(error, PXC_INVALID);
    }
    px_obj_set(arena, result, "state", px_str(arena, state));
    double generation = 0;
    if (!pxc_int_value(px_obj_get(value, "generation"), &generation) ||
            generation < 1) {
        return pxc_fail(error, PXC_INVALID);
    }
    px_obj_set(arena, result, "generation", px_num(arena, generation));
    bool tokenable = false;
    if (!boolean_field(value, "tokenable", &tokenable, error)) {
        return false;
    }
    px_obj_set(arena, result, "tokenable", px_bool(arena, tokenable));
    const char *optional[] = {
        "namespace", "workloadRegistrationId", "workloadId",
        "artifactDigest", "attestationRef", "leaseExpiresAt",
    };
    for (size_t index = 0; index < 6; index++) {
        if (px_obj_get(value, optional[index]) == NULL) {
            continue;
        }
        const char *text = pxc_require_text(value, optional[index]);
        if (text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, optional[index], px_str(arena, text));
    }
    *out = result;
    return true;
}

bool px_correlation_map_eidovela_context(PxArena *arena,
        const PxValue *record, const char *profile, PxValue **out,
        const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (profile == NULL ||
            (strcmp(profile, "v2") != 0 && strcmp(profile, "v3") != 0)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *issuer = pxc_require_text(record, "issuer");
    if (issuer == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *identity_type = "";
    PxValue *identity_value = px_obj_get(record, "identityType");
    if (identity_value != NULL) {
        if (identity_value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        identity_type = identity_value->as.string;
        static const char *const identity_types[] = {
            "interactive", "autonomous", "digitalEmployee", "",
        };
        if (!string_in(identity_type, identity_types, 4)) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    PxValue *subject = px_obj_get(record, "subjectRef");
    const char *subject_id = NULL;
    if (subject != NULL && subject->type != PX_NULL) {
        if (subject->type == PX_OBJ) {
            subject_id = pxc_require_text(subject, "id");
            if (subject_id == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
        } else if (subject->type == PX_STR) {
            subject_id = pxc_require_text(record, "subjectRef");
            if (subject_id == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
        } else {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    const char *namespace_text = NULL;
    if (strcmp(profile, "v3") == 0) {
        if (px_obj_get(record, "tenant_id") != NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        namespace_text = pxc_require_text(record, "namespace");
        if (namespace_text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (subject_id == NULL) {
        PxValue *agent_id = px_obj_get(record, "agentId");
        if (strcmp(profile, "v3") != 0 ||
                strcmp(identity_type, "autonomous") != 0 ||
                agent_id == NULL || agent_id->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "profile", px_str(arena, profile));
    px_obj_set(arena, result, "issuer", px_str(arena, issuer));
    px_obj_set(arena, result, "namespace", namespace_text == NULL ?
        px_null(arena) : px_str(arena, namespace_text));
    if (subject_id != NULL) {
        char *composite = join_colon3(arena, issuer,
            namespace_text != NULL ? namespace_text : "-", subject_id);
        if (composite == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "id", px_str(arena, composite));
        px_obj_set(arena, payload, "version", px_str(arena, profile));
        PxValue *verified = px_obj_get(record, "verified");
        if (verified != NULL && verified->type != PX_BOOL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, payload, "verified",
            verified != NULL ? verified : px_bool(arena, false));
        PxValue *principal = NULL;
        if (!px_correlation_map_ref(arena, "eidovela", "verifiedContext",
                payload, false, &principal, error)) {
            return false;
        }
        px_obj_set(arena, result, "principalRef", principal);
    }
    const char *text_fields[] = {
        "agentRef", "agentId", "registryClass", "authorityRootRef",
        "sponsorRef",
    };
    for (size_t index = 0; index < 5; index++) {
        if (px_obj_get(record, text_fields[index]) == NULL) {
            continue;
        }
        const char *text = pxc_require_text(record, text_fields[index]);
        if (text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, text_fields[index], px_str(arena, text));
    }
    if (px_obj_get(record, "agentClass") != NULL) {
        const char *agent_class = pxc_require_text(record, "agentClass");
        static const char *const classes[] = {"twin", "service", "ephemeral"};
        if (!string_in(agent_class, classes, 3)) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "agentClass", px_str(arena, agent_class));
    }
    if (px_obj_get(record, "identityType") != NULL) {
        px_obj_set(arena, result, "identityType",
            px_str(arena, identity_type));
        if (strcmp(identity_type, "autonomous") == 0 &&
                px_obj_get(record, "subjectRef") != NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (px_obj_get(record, "agentState") != NULL) {
        const char *state = pxc_require_text(record, "agentState");
        static const char *const states[] = {
            "draft", "registered", "approved", "active", "suspended",
            "retired",
        };
        if (!string_in(state, states, 6)) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "agentState", px_str(arena, state));
    }
    if (px_obj_get(record, "identityState") != NULL) {
        const char *state = pxc_require_text(record, "identityState");
        static const char *const states[] = {
            "allocated", "bound", "active", "suspended", "revoked",
        };
        if (!string_in(state, states, 5)) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "identityState", px_str(arena, state));
    }
    const char *epoch_fields[] = {"agentEpoch", "identityEpoch"};
    for (size_t index = 0; index < 2; index++) {
        if (px_obj_get(record, epoch_fields[index]) == NULL) {
            continue;
        }
        double epoch = 0;
        if (!pxc_int_value(px_obj_get(record, epoch_fields[index]), &epoch) ||
                epoch < 1) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, epoch_fields[index], px_num(arena, epoch));
    }
    if (px_obj_get(record, "tokenable") != NULL) {
        bool tokenable = false;
        if (!boolean_field(record, "tokenable", &tokenable, error)) {
            return false;
        }
        px_obj_set(arena, result, "tokenable", px_bool(arena, tokenable));
    }
    if (px_obj_get(record, "instance") != NULL) {
        PxValue *instance = NULL;
        if (!validate_eidovela_instance(arena, px_obj_get(record, "instance"),
                &instance, error)) {
            return false;
        }
        px_obj_set(arena, result, "instance", instance);
    }
    if (strcmp(profile, "v2") == 0 && px_obj_get(record, "tenant_id") != NULL) {
        PxValue *raw = px_obj_get(record, "tenant_id");
        if (raw->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        bool blank = true;
        for (const char *cursor = raw->as.string; *cursor != '\0'; cursor++) {
            if (!isspace((unsigned char)*cursor)) {
                blank = false;
                break;
            }
        }
        if (blank) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "rawTenantClaim",
            px_str(arena, raw->as.string));
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}
