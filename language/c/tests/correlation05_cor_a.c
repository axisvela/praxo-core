#include "correlation05_cor_support.h"

#include <string.h>
static PxValue *scenario_concurrent_runs(PxArena *arena, const PxValue *input) {
    PxValue *rows = px_obj_get(input, "runs");
    PxValue *run_ids = px_arr(arena);
    PxValue *action_ids = px_arr(arena);
    PxValue *attempt_ids = px_arr(arena);
    PxValue *sessions = px_arr(arena);
    for (size_t index = 0; index < rows->as.array.len; index++) {
        PxValue *row = rows->as.array.items[index];
        PxValue *snap = root_run(arena, px_get_str(row, "id"),
            px_get_str(row, "session"));
        PxValue *action = start_action(arena, snap, px_get_str(row, "action"));
        PxValue *attempt = start_attempt(arena, action,
            px_get_str(row, "attempt"));
        if (attempt == NULL) {
            return NULL;
        }
        px_arr_push(arena, run_ids, px_str(arena, px_get_str(attempt, "runId")));
        px_arr_push(arena, action_ids,
            px_str(arena, px_get_str(attempt, "actionId")));
        px_arr_push(arena, attempt_ids,
            px_str(arena, px_get_str(attempt, "attemptId")));
        px_arr_push(arena, sessions,
            px_str(arena, px_get_str(attempt, "sessionId")));
    }
    bool distinct = true;
    for (size_t i = 0; i < run_ids->as.array.len; i++) {
        for (size_t j = i + 1; j < run_ids->as.array.len; j++) {
            if (strcmp(run_ids->as.array.items[i]->as.string,
                    run_ids->as.array.items[j]->as.string) == 0) {
                distinct = false;
            }
        }
    }
    for (size_t i = 0; i < attempt_ids->as.array.len; i++) {
        for (size_t j = i + 1; j < attempt_ids->as.array.len; j++) {
            if (strcmp(attempt_ids->as.array.items[i]->as.string,
                    attempt_ids->as.array.items[j]->as.string) == 0) {
                distinct = false;
            }
        }
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "runIds", run_ids);
    px_obj_set(arena, out, "actionIds", action_ids);
    px_obj_set(arena, out, "attemptIds", attempt_ids);
    px_obj_set(arena, out, "sessions", sessions);
    px_obj_set(arena, out, "distinct", px_bool(arena, distinct));
    return out;
}

static PxValue *scenario_same_action(PxArena *arena, const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    PxValue *action = start_action(arena, snap, "action-1");
    PxValue *first = start_attempt(arena, action, "att-1");
    first = with_link(arena, first, "evaluated-by", "aegivela",
        "policyEvaluation", "eval-1");
    PxValue *second = start_attempt(arena, first, "att-2");
    second = with_link(arena, second, "evaluated-by", "aegivela",
        "policyEvaluation", "eval-2");
    if (second == NULL) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "actionId",
        px_str(arena, px_get_str(second, "actionId")));
    PxValue *attempts = px_arr(arena);
    px_arr_push(arena, attempts, px_str(arena, px_get_str(first, "attemptId")));
    px_arr_push(arena, attempts,
        px_str(arena, px_get_str(second, "attemptId")));
    px_obj_set(arena, out, "attemptIds", attempts);
    PxValue *links = px_obj_get(second, "causalLinks");
    PxValue *ids = px_arr(arena);
    for (size_t index = 0; index < links->as.array.len; index++) {
        PxValue *target = px_obj_get(links->as.array.items[index], "target");
        px_arr_push(arena, ids, px_str(arena, px_get_str(target, "id")));
    }
    px_obj_set(arena, out, "evaluationIds", ids);
    return out;
}

static PxValue *scenario_delegation_fan_in(PxArena *arena,
        const PxValue *input) {
    PxValue *root = root_run(arena, px_get_str(input, "root"), NULL);
    PxValue *children_input = px_obj_get(input, "children");
    PxValue *parent_ids = px_arr(arena);
    PxValue *root_ids = px_arr(arena);
    PxValue *children = px_arr(arena);
    for (size_t index = 0; index < children_input->as.array.len; index++) {
        PxValue *child = NULL;
        const char *error = NULL;
        if (!px_correlation_start_run(arena, root,
                children_input->as.array.items[index]->as.string, NULL, NULL,
                &child, &error)) {
            return NULL;
        }
        px_arr_push(arena, children, child);
        px_arr_push(arena, parent_ids,
            px_str(arena, px_get_str(child, "parentRunId")));
        px_arr_push(arena, root_ids,
            px_str(arena, px_get_str(child, "rootRunId")));
    }
    PxValue *joined = root;
    PxValue *targets = px_arr(arena);
    for (size_t index = 0; index < children->as.array.len; index++) {
        const char *run_id = px_get_str(children->as.array.items[index],
            "runId");
        joined = with_link(arena, joined, "links-run", "praxo-core", "run",
            run_id);
        if (joined == NULL) {
            return NULL;
        }
        px_arr_push(arena, targets, px_str(arena, run_id));
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "parentRunIds", parent_ids);
    px_obj_set(arena, out, "rootRunIds", root_ids);
    px_obj_set(arena, out, "joinTargets", targets);
    return out;
}

static PxValue *scenario_worker_retry_resume(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *parent = px_parse(arena,
        "{\"runId\":\"run-parent\",\"rootRunId\":\"run-parent\","
        "\"sessionId\":\"sess-1\",\"scopeRef\":{\"source\":\"host\","
        "\"type\":\"scope\",\"id\":\"scope-1\",\"verified\":true},"
        "\"attemptId\":\"attempt-old\"}");
    PxValue *validated = NULL;
    const char *error = NULL;
    if (!px_correlation_validate(arena, parent, false, &validated, &error)) {
        return NULL;
    }
    PxValue *encoded = NULL;
    if (!px_correlation_encode_worker(arena, validated, &encoded, &error)) {
        return NULL;
    }
    PxValue *adopted = NULL;
    if (!px_correlation_adopt_worker_context(arena, encoded, "run-worker",
            NULL, NULL, &adopted, &error)) {
        return NULL;
    }
    PxValue *attempt = start_attempt(arena,
        start_action(arena, adopted, "action-worker"), "att-worker");
    PxValue *checkpoint = px_parse(arena,
        "{\"source\":\"store\",\"type\":\"checkpoint\",\"id\":\"ckpt-w\"}");
    PxValue *resumed = NULL;
    if (!px_correlation_resume_run(arena, attempt, "run-worker-resumed",
            checkpoint, NULL, NULL, &resumed, &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "localRun",
        px_str(arena, px_get_str(adopted, "runId")));
    px_obj_set(arena, out, "localRoot",
        px_str(arena, px_get_str(adopted, "rootRunId")));
    px_obj_set(arena, out, "attemptIdPreserved",
        px_bool(arena, px_obj_get(adopted, "attemptId") != NULL));
    px_obj_set(arena, out, "linkTypes",
        array_of_field(arena, px_obj_get(adopted, "causalLinks"), "type"));
    px_obj_set(arena, out, "resumedRun",
        px_str(arena, px_get_str(resumed, "runId")));
    px_obj_set(arena, out, "resumedTypes",
        array_of_field(arena, px_obj_get(resumed, "causalLinks"), "type"));
    px_obj_set(arena, out, "oldAttemptVisible",
        px_bool(arena, px_obj_get(resumed, "attemptId") != NULL));
    return out;
}

static PxValue *scenario_human_vs_policy(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    snap = with_link(arena, snap, "authorized-by", "aegivela",
        "policyDecision", "dec-1");
    snap = with_link(arena, snap, "approved-by", "symbivela", "approval",
        "appr-1");
    snap = with_link(arena, snap, "human-decided-by", "symbivela",
        "humanDecision", "hd-1");
    if (snap == NULL) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "linkTypes",
        array_of_field(arena, px_obj_get(snap, "causalLinks"), "type"));
    PxValue *links = px_obj_get(snap, "causalLinks");
    PxValue *targets = px_arr(arena);
    for (size_t index = 0; index < links->as.array.len; index++) {
        px_arr_push(arena, targets, px_str(arena,
            px_get_str(px_obj_get(links->as.array.items[index], "target"),
                "type")));
    }
    px_obj_set(arena, out, "targetTypes", targets);
    return out;
}

static PxValue *scenario_effect_unknown(PxArena *arena,
        const PxValue *input) {
    (void)input;
    const char *unknown_json = "{\"effectCertainty\":\"unknown\"}";
    const char *reconciled_json =
        "{\"effectCertainty\":\"unknown\",\"reconciled\":true,"
        "\"effectConfirmedAbsent\":true}";
    const char *committed_json = "{\"effectCertainty\":\"committed\"}";
    PxValue *unknown = NULL;
    PxValue *reconciled = NULL;
    PxValue *committed = NULL;
    const char *error = NULL;
    if (!px_correlation_authorize_retry(arena,
            px_parse(arena, unknown_json), &unknown, &error) ||
            !px_correlation_authorize_retry(arena,
                px_parse(arena, reconciled_json), &reconciled, &error) ||
            !px_correlation_authorize_retry(arena,
                px_parse(arena, committed_json), &committed, &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "unknown", unknown);
    px_obj_set(arena, out, "reconciled", reconciled);
    px_obj_set(arena, out, "committed", committed);
    return out;
}

static PxValue *scenario_otel_off(PxArena *arena, const PxValue *input) {
    (void)input;
    PxValue *headers = px_obj(arena);
    px_obj_set(arena, headers, "baggage", px_str(arena, "tenant=secret"));
    PxValue *decoded = NULL;
    const char *error = NULL;
    const char *missing = px_correlation_decode_observation(arena, headers,
        &decoded, &error) ? "ok" : error;
    PxValue *snap = root_run(arena, "run-1", NULL);
    snap = with_link(arena, snap, "observes", "kelivela", "receipt", "r-1");
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "missingTrace",
        px_str(arena, missing != NULL ? missing : PRAXO_CORRELATION_INVALID));
    PxValue *links = px_obj_get(snap, "causalLinks");
    px_obj_set(arena, out, "linkCount",
        px_num(arena, (double)(links != NULL ? links->as.array.len : 0)));
    px_obj_set(arena, out, "observationRequired", px_bool(arena, false));
    return out;
}

static PxValue *scenario_forged_identity(PxArena *arena,
        const PxValue *input) {
    (void)input;
    const char *unknown = capture_validate(arena,
        "{\"runId\":\"run-1\",\"tenantId\":\"forged\"}");
    PxValue *bad_headers = px_obj(arena);
    px_obj_set(arena, bad_headers, "traceparent",
        px_str(arena,
            "00-00000000000000000000000000000000-1111111111111111-01"));
    PxValue *decoded_bad = NULL;
    const char *error = NULL;
    const char *forged_trace = px_correlation_decode_observation(arena,
        bad_headers, &decoded_bad, &error) ? "ok" : error;
    PxValue *ref_json = px_parse(arena,
        "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"scope-1\","
        "\"verified\":true}");
    const char *allowed[1] = {"scope"};
    PxValue *ref = NULL;
    if (!px_correlation_validate_ref(arena, ref_json, allowed, 1, true, &ref,
            &error)) {
        return NULL;
    }
    PxValue *headers = px_obj(arena);
    px_obj_set(arena, headers, "traceparent", px_str(arena,
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
    px_obj_set(arena, headers, "baggage", px_str(arena, "tenant=forged"));
    PxValue *decoded = NULL;
    if (!px_correlation_decode_observation(arena, headers, &decoded,
            &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "unknownField",
        px_str(arena, unknown != NULL ? unknown : PRAXO_CORRELATION_INVALID));
    px_obj_set(arena, out, "forgedTrace", px_str(arena,
        forged_trace != NULL ? forged_trace : PRAXO_CORRELATION_INVALID));
    px_obj_set(arena, out, "verified",
        px_bool(arena, px_get_bool(ref, "verified", true)));
    px_obj_set(arena, out, "baggageDropped",
        px_bool(arena, px_obj_get(decoded, "baggage") == NULL));
    return out;
}

static PxValue *scenario_duplicate_events(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    snap = with_link(arena, snap, "observes", "kelivela", "receipt", "r-1");
    snap = with_link(arena, snap, "observes", "kelivela", "receipt", "r-1");
    snap = with_domain(arena, snap, "ontovela", "assertion", "a-1", NULL);
    snap = with_domain(arena, snap, "ontovela", "assertion", "a-1", NULL);
    if (snap == NULL) {
        return NULL;
    }
    PxValue *links = px_obj_get(snap, "causalLinks");
    PxValue *refs = px_obj_get(snap, "domainRefs");
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "duplicateLinks",
        px_num(arena, (double)links->as.array.len));
    px_obj_set(arena, out, "duplicateRefs",
        px_num(arena, (double)refs->as.array.len));
    snap = with_link(arena, snap, "observes", "ontovela", "assertion",
        "a-late");
    if (snap == NULL) {
        return NULL;
    }
    px_obj_set(arena, out, "afterLateLink", px_num(arena,
        (double)px_obj_get(snap, "causalLinks")->as.array.len));
    return out;
}

static PxValue *scenario_kelivela_cancel(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *record = px_parse(arena,
        "{\"effectId\":\"effect-1\",\"stateKind\":\"inferred\","
        "\"effectCertainty\":\"unknown\",\"evidenceRef\":{\"source\":"
        "\"kelivela\",\"type\":\"receipt\",\"id\":\"rcpt-1\"},"
        "\"cancelRequested\":true,\"cleanupConfirmed\":false}");
    PxValue *mapped = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ontovela_effect(arena, record, &mapped,
            &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "stateKind",
        px_str(arena, px_get_str(mapped, "stateKind")));
    px_obj_set(arena, out, "effectType",
        px_str(arena, px_get_str(px_obj_get(mapped, "effectRef"), "type")));
    px_obj_set(arena, out, "reportedStopped",
        px_bool(arena, px_get_bool(mapped, "cleanupConfirmed", false)));
    return out;
}

static PxValue *scenario_cross_language_model(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *first = px_parse(arena,
        "{\"runId\":\"run-1\",\"rootRunId\":\"run-1\",\"sessionId\":\"s-1\"}");
    PxValue *second = px_parse(arena,
        "{\"sessionId\":\"s-1\",\"rootRunId\":\"run-1\",\"runId\":\"run-1\"}");
    PxValue *v1 = NULL;
    PxValue *v2 = NULL;
    PxValue *p1 = NULL;
    PxValue *p2 = NULL;
    const char *error = NULL;
    if (!px_correlation_validate(arena, first, false, &v1, &error) ||
            !px_correlation_validate(arena, second, false, &v2, &error) ||
            !px_correlation_project(arena, first, false, false, &p1, &error) ||
            !px_correlation_project(arena, second, false, false, &p2,
                &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "canonicalStable",
        px_bool(arena, strcmp(px_stringify(arena, v1),
            px_stringify(arena, v2)) == 0));
    px_obj_set(arena, out, "projectionStable",
        px_bool(arena, px_equals(p1, p2)));
    px_obj_set(arena, out, "nativeParityClaimed", px_bool(arena, false));
    return out;
}

static PxValue *scenario_sampling_unknown(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *h0 = px_obj(arena);
    px_obj_set(arena, h0, "traceparent", px_str(arena,
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"));
    PxValue *h1 = px_obj(arena);
    px_obj_set(arena, h1, "traceparent", px_str(arena,
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
    PxValue *unsampled = NULL;
    PxValue *sampled = NULL;
    const char *error = NULL;
    if (!px_correlation_decode_observation(arena, h0, &unsampled, &error) ||
            !px_correlation_decode_observation(arena, h1, &sampled,
                &error)) {
        return NULL;
    }
    PxValue *retry = NULL;
    if (!px_correlation_authorize_retry(arena,
            px_parse(arena, "{\"effectCertainty\":\"unknown\"}"), &retry,
            &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "unsampledTraceValid", px_bool(arena,
        strcmp(px_get_str(unsampled, "traceId"),
            "0123456789abcdef0123456789abcdef") == 0));
    PxValue *sampled_arr = px_arr(arena);
    px_arr_push(arena, sampled_arr, px_bool(arena,
        px_get_bool(unsampled, "sampled", true)));
    px_arr_push(arena, sampled_arr,
        px_bool(arena, px_get_bool(sampled, "sampled", false)));
    px_obj_set(arena, out, "sampled", sampled_arr);
    px_obj_set(arena, out, "unknownRetryAllow",
        px_bool(arena, px_get_bool(retry, "allowRetry", true)));
    return out;
}

PxValue *correlation05_scenario_a(const char *scenario, const PxValue *input,
        PxArena *arena) {
    if (strcmp(scenario, "concurrent_runs") == 0) {
        return scenario_concurrent_runs(arena, input);
    }
    if (strcmp(scenario, "same_action") == 0) {
        return scenario_same_action(arena, input);
    }
    if (strcmp(scenario, "delegation_fan_in") == 0) {
        return scenario_delegation_fan_in(arena, input);
    }
    if (strcmp(scenario, "worker_retry_resume") == 0) {
        return scenario_worker_retry_resume(arena, input);
    }
    if (strcmp(scenario, "human_vs_policy") == 0) {
        return scenario_human_vs_policy(arena, input);
    }
    if (strcmp(scenario, "effect_unknown") == 0) {
        return scenario_effect_unknown(arena, input);
    }
    if (strcmp(scenario, "otel_off") == 0) {
        return scenario_otel_off(arena, input);
    }
    if (strcmp(scenario, "forged_identity") == 0) {
        return scenario_forged_identity(arena, input);
    }
    if (strcmp(scenario, "duplicate_events") == 0) {
        return scenario_duplicate_events(arena, input);
    }
    if (strcmp(scenario, "kelivela_cancel") == 0) {
        return scenario_kelivela_cancel(arena, input);
    }
    if (strcmp(scenario, "cross_language_model") == 0) {
        return scenario_cross_language_model(arena, input);
    }
    if (strcmp(scenario, "sampling_unknown") == 0) {
        return scenario_sampling_unknown(arena, input);
    }
    return NULL;
}
