#include "praxo_correlation.h"
#include "correlation05_cor_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool fail_invalid(const char **error) {
    if (error != NULL) {
        *error = PRAXO_CORRELATION_INVALID;
    }
    return false;
}

static bool req_string(const PxValue *object, const char *key,
        const char **out, const char **error) {
    PxValue *value = px_obj_get(object, key);
    if (value == NULL || value->type != PX_STR) {
        return fail_invalid(error);
    }
    *out = value->as.string;
    return true;
}

static bool opt_string(const PxValue *object, const char *key,
        const char **out, const char **error) {
    PxValue *value = px_obj_get(object, key);
    if (value == NULL || value->type == PX_NULL) {
        *out = NULL;
        return true;
    }
    if (value->type != PX_STR) {
        return fail_invalid(error);
    }
    *out = value->as.string;
    return true;
}

static const PxValue *opt_value(const PxValue *object, const char *key) {
    PxValue *value = px_obj_get(object, key);
    if (value == NULL || value->type == PX_NULL) {
        return NULL;
    }
    return value;
}

static bool opt_bool(const PxValue *object, const char *key, bool fallback,
        bool *out, const char **error) {
    PxValue *value = px_obj_get(object, key);
    if (value == NULL) {
        *out = fallback;
        return true;
    }
    if (value->type != PX_BOOL) {
        return fail_invalid(error);
    }
    *out = value->as.boolean;
    return true;
}

static bool is_object(const PxValue *value) {
    return value != NULL && value->type == PX_OBJ;
}

static bool dispatch(const char *op, const PxValue *input, PxArena *arena,
        PxValue **out, const char **error) {
    if (strcmp(op, "validate") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        bool untrusted = false;
        if (!opt_bool(input, "untrusted", false, &untrusted, error)) {
            return false;
        }
        return px_correlation_validate(arena, px_obj_get(input, "snapshot"),
            untrusted, out, error);
    }
    if (strcmp(op, "start_run") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *run_id = NULL;
        const char *session_id = NULL;
        if (!req_string(input, "run_id", &run_id, error) ||
                !opt_string(input, "session_id", &session_id, error)) {
            return false;
        }
        return px_correlation_start_run(arena, opt_value(input, "parent"),
            run_id, session_id, opt_value(input, "host"), out, error);
    }
    if (strcmp(op, "start_action") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *action_id = NULL;
        if (!req_string(input, "action_id", &action_id, error)) {
            return false;
        }
        return px_correlation_start_action(arena,
            px_obj_get(input, "snapshot"), action_id, out, error);
    }
    if (strcmp(op, "start_attempt") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *attempt_id = NULL;
        if (!req_string(input, "attempt_id", &attempt_id, error)) {
            return false;
        }
        return px_correlation_start_attempt(arena,
            px_obj_get(input, "snapshot"), attempt_id, out, error);
    }
    if (strcmp(op, "authorize_retry") == 0) {
        return px_correlation_authorize_retry(arena, input, out, error);
    }
    if (strcmp(op, "resume_run") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *new_run_id = NULL;
        const char *relation = NULL;
        if (!req_string(input, "new_run_id", &new_run_id, error)) {
            return false;
        }
        PxValue *relation_value = px_obj_get(input, "relation");
        if (relation_value != NULL) {
            if (relation_value->type != PX_STR) return fail_invalid(error);
            relation = relation_value->as.string;
        }
        return px_correlation_resume_run(arena,
            px_obj_get(input, "previous"), new_run_id,
            opt_value(input, "checkpoint_ref"), relation,
            opt_value(input, "host_scope_ref"), out, error);
    }
    if (strcmp(op, "add_causal_link") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        bool untrusted = false;
        if (!opt_bool(input, "untrusted", false, &untrusted, error)) {
            return false;
        }
        return px_correlation_add_causal_link(arena,
            px_obj_get(input, "snapshot"), px_obj_get(input, "link"),
            untrusted, out, error);
    }
    if (strcmp(op, "add_domain_ref") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        bool untrusted = false;
        if (!opt_bool(input, "untrusted", false, &untrusted, error)) {
            return false;
        }
        return px_correlation_add_domain_ref(arena,
            px_obj_get(input, "snapshot"), px_obj_get(input, "ref"),
            untrusted, out, error);
    }
    if (strcmp(op, "resolve_context") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        bool untrusted = false;
        if (!opt_bool(input, "untrusted_explicit", false, &untrusted,
                error)) {
            return false;
        }
        return px_correlation_resolve_context(arena,
            opt_value(input, "explicit"), opt_value(input, "ambient"),
            untrusted, out, error);
    }
    if (strcmp(op, "project") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        bool include_scope = false;
        bool include_domain = false;
        if (!opt_bool(input, "include_scope_ref", false, &include_scope,
                error) ||
                !opt_bool(input, "include_domain_refs", false,
                    &include_domain, error)) {
            return false;
        }
        return px_correlation_project(arena, px_obj_get(input, "snapshot"),
            include_scope, include_domain, out, error);
    }
    if (strcmp(op, "validate_traceparent") == 0) {
        return px_correlation_validate_traceparent(arena, input, out, error);
    }
    if (strcmp(op, "format_traceparent") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *trace_id = NULL;
        const char *span_id = NULL;
        const char *flags = NULL;
        if (!req_string(input, "trace_id", &trace_id, error) ||
                !req_string(input, "span_id", &span_id, error)) {
            return false;
        }
        PxValue *flags_value = px_obj_get(input, "flags");
        if (flags_value != NULL) {
            if (flags_value->type != PX_STR) return fail_invalid(error);
            flags = flags_value->as.string;
        }
        return px_correlation_format_traceparent(arena, trace_id, span_id,
            flags, out, error);
    }
    if (strcmp(op, "validate_tracestate") == 0) {
        return px_correlation_validate_tracestate(arena, input, out, error);
    }
    if (strcmp(op, "encode_observation") == 0) {
        return px_correlation_encode_observation(arena, input, out, error);
    }
    if (strcmp(op, "decode_observation") == 0) {
        return px_correlation_decode_observation(arena, input, out, error);
    }
    if (strcmp(op, "encode_envelope") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        return px_correlation_encode_envelope(arena,
            px_obj_get(input, "snapshot"), out, error);
    }
    if (strcmp(op, "decode_envelope") == 0) {
        return px_correlation_decode_envelope(arena, input, out, error);
    }
    if (strcmp(op, "encode_worker") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        return px_correlation_encode_worker(arena,
            px_obj_get(input, "snapshot"), out, error);
    }
    if (strcmp(op, "decode_worker") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        return px_correlation_decode_worker(arena,
            px_obj_get(input, "payload"), out, error);
    }
    if (strcmp(op, "encode_mcp_meta") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        return px_correlation_encode_mcp_meta(arena,
            px_obj_get(input, "snapshot"), out, error);
    }
    if (strcmp(op, "decode_mcp_meta") == 0) {
        return px_correlation_decode_mcp_meta(arena, input, out, error);
    }
    if (strcmp(op, "adopt_worker_context") == 0 ||
            strcmp(op, "adopt_mcp_context") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *local_run_id = NULL;
        const char *session_id = NULL;
        if (!req_string(input, "local_run_id", &local_run_id, error) ||
                !opt_string(input, "session_id", &session_id, error)) {
            return false;
        }
        const PxValue *scope = opt_value(input, "host_scope_ref");
        if (strcmp(op, "adopt_worker_context") == 0) {
            return px_correlation_adopt_worker_context(arena,
                px_obj_get(input, "payload"), local_run_id, session_id,
                scope, out, error);
        }
        return px_correlation_adopt_mcp_context(arena,
            px_obj_get(input, "meta"), local_run_id, session_id, scope, out,
            error);
    }
    if (strcmp(op, "map_ref") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *product = NULL;
        const char *kind = NULL;
        bool trusted = false;
        if (!req_string(input, "product", &product, error) ||
                !req_string(input, "kind", &kind, error) ||
                !opt_bool(input, "trusted", false, &trusted, error)) {
            return false;
        }
        return px_correlation_map_ref(arena, product, kind,
            px_obj_get(input, "record"), trusted, out, error);
    }
    if (strcmp(op, "map_eidovela_context") == 0) {
        if (!is_object(input)) return fail_invalid(error);
        const char *profile = NULL;
        if (!req_string(input, "profile", &profile, error)) {
            return false;
        }
        return px_correlation_map_eidovela_context(arena,
            px_obj_get(input, "record"), profile, out, error);
    }
    if (!is_object(input)) return fail_invalid(error);
    const PxValue *record = px_obj_get(input, "record");
    if (strcmp(op, "map_nomivela_evidence") == 0) {
        return px_correlation_map_nomivela_evidence(arena, record, out,
            error);
    }
    if (strcmp(op, "map_symbivela_record") == 0) {
        return px_correlation_map_symbivela_record(arena, record, out, error);
    }
    if (strcmp(op, "map_rheovela_record") == 0) {
        return px_correlation_map_rheovela_record(arena, record, out, error);
    }
    if (strcmp(op, "map_aegivela_record") == 0) {
        return px_correlation_map_aegivela_record(arena, record, out, error);
    }
    if (strcmp(op, "map_harmovela_envelope") == 0) {
        return px_correlation_map_harmovela_envelope(arena, record, out,
            error);
    }
    if (strcmp(op, "map_ontovela_assertion") == 0) {
        return px_correlation_map_ontovela_assertion(arena, record, out,
            error);
    }
    if (strcmp(op, "map_ontovela_effect") == 0) {
        return px_correlation_map_ontovela_effect(arena, record, out, error);
    }
    if (strcmp(op, "map_kelivela_record") == 0) {
        return px_correlation_map_kelivela_record(arena, record, out, error);
    }
    return fail_invalid(error);
}

static char *read_fixture(const char *name) {
    char *root = px_repo_root();
    if (root == NULL) {
        return NULL;
    }
    char path[2300];
    snprintf(path, sizeof(path), "%s/spec/contract-0.5.0/%s", root, name);
    char *text = px_read_file(path);
    free(root);
    return text;
}

static int run_vector_fixture(const char *name, int expected_cases) {
    char *text = read_fixture(name);
    if (text == NULL) {
        fprintf(stderr, "missing fixture %s\n", name);
        return 1;
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *fixture = px_parse(&arena, text);
    free(text);
    if (!is_object(fixture) || strcmp(px_get_str(fixture, "specVersion"),
            "0.5.0") != 0) {
        fprintf(stderr, "invalid fixture %s\n", name);
        px_arena_free(&arena);
        return 1;
    }
    PxValue *cases = px_obj_get(fixture, "cases");
    if (cases == NULL || cases->type != PX_ARR ||
            cases->as.array.len != (size_t)expected_cases) {
        fprintf(stderr, "unexpected case count in %s\n", name);
        px_arena_free(&arena);
        return 1;
    }
    for (size_t index = 0; index < cases->as.array.len; index++) {
        PxValue *item = cases->as.array.items[index];
        const char *id = px_get_str(item, "id");
        const char *op = px_get_str(item, "op");
        PxValue *input = px_obj_get(item, "input");
        PxValue *expected = px_obj_get(item, "expect");
        PxValue *result = NULL;
        const char *error = NULL;
        bool ok = dispatch(op, input, &arena, &result, &error);
        PxValue *actual = px_obj(&arena);
        px_obj_set(&arena, actual, "ok", px_bool(&arena, ok));
        if (ok) {
            px_obj_set(&arena, actual, "result", result);
        } else {
            px_obj_set(&arena, actual, "code", px_str(&arena,
                error != NULL ? error : PRAXO_CORRELATION_INVALID));
        }
        if (!px_equals(actual, expected)) {
            fprintf(stderr, "%s/%s failed\n", name, id != NULL ? id : "?");
            fprintf(stderr, "expected %s\n", px_stringify(&arena, expected));
            fprintf(stderr, "actual   %s\n", px_stringify(&arena, actual));
            px_arena_free(&arena);
            return 1;
        }
    }
    px_arena_free(&arena);
    return 0;
}

static int run_cor_fixture(void) {
    char *text = read_fixture("cor.json");
    if (text == NULL) {
        fprintf(stderr, "missing fixture cor.json\n");
        return 1;
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *fixture = px_parse(&arena, text);
    free(text);
    PxValue *cases = is_object(fixture) ? px_obj_get(fixture, "cases") : NULL;
    if (cases == NULL || cases->type != PX_ARR || cases->as.array.len != 24) {
        fprintf(stderr, "invalid cor.json fixture\n");
        px_arena_free(&arena);
        return 1;
    }
    for (size_t index = 0; index < cases->as.array.len; index++) {
        PxValue *item = cases->as.array.items[index];
        const char *id = px_get_str(item, "id");
        const char *scenario = px_get_str(item, "scenario");
        PxValue *input = px_obj_get(item, "input");
        PxValue *expected = px_obj_get(item, "expect");
        PxValue *actual = correlation05_run_scenario(scenario, input, &arena);
        if (actual == NULL || !px_equals(actual, expected)) {
            fprintf(stderr, "cor.json/%s failed: %s\n",
                id != NULL ? id : "?", scenario != NULL ? scenario : "?");
            fprintf(stderr, "expected %s\n", px_stringify(&arena, expected));
            if (actual != NULL) {
                fprintf(stderr, "actual   %s\n",
                    px_stringify(&arena, actual));
            }
            px_arena_free(&arena);
            return 1;
        }
    }
    px_arena_free(&arena);
    return 0;
}

int main(void) {
    if (run_vector_fixture("correlation.json", 19) != 0 ||
            run_vector_fixture("propagation.json", 18) != 0 ||
            run_vector_fixture("mapping.json", 19) != 0 ||
            run_cor_fixture() != 0) {
        return 1;
    }
    printf("C execution correlation 0.5.0 tests passed (56 vectors + 24 scenarios)\n");
    return 0;
}
