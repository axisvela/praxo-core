#include "correlation05_cor_support.h"

#include <string.h>
static PxValue *scenario_otlp_payload(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "status",
        px_str(arena, "not-run-in-core-model"));
    px_obj_set(arena, out, "requires",
        px_str(arena, "adapter lifecycle OTLP collector harness"));
    return out;
}

static PxValue *scenario_missing_context(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *empty = px_obj(arena);
    PxValue *tmp = NULL;
    const char *error = NULL;
    const char *observation = px_correlation_decode_observation(arena, empty,
        &tmp, &error) ? "ok" : error;
    const char *payload_text =
        "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\","
        "\"runId\":\"run-1\"}";
    PxValue *payload = px_str(arena, payload_text);
    const char *worker_error = NULL;
    PxValue *worker_out = NULL;
    const char *worker = px_correlation_decode_worker(arena, payload,
        &worker_out, &worker_error) ? "ok" : worker_error;
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "observation", px_str(arena,
        observation != NULL ? observation : PRAXO_CORRELATION_INVALID));
    px_obj_set(arena, out, "worker", px_str(arena,
        worker != NULL ? worker : PRAXO_CORRELATION_INVALID));
    return out;
}

static PxValue *scenario_identity_separation(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *r1 = px_parse(arena,
        "{\"issuer\":\"https://idp-a.example\",\"namespace\":\"ns-a\","
        "\"subjectRef\":{\"id\":\"agent-1\"}}");
    PxValue *r2 = px_parse(arena,
        "{\"issuer\":\"https://idp-b.example\",\"namespace\":\"ns-b\","
        "\"subjectRef\":{\"id\":\"agent-1\"}}");
    PxValue *m1 = NULL;
    PxValue *m2 = NULL;
    const char *error = NULL;
    if (!px_correlation_map_eidovela_context(arena, r1, "v3", &m1, &error) ||
            !px_correlation_map_eidovela_context(arena, r2, "v3", &m2,
                &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "distinct", px_bool(arena,
        strcmp(px_get_str(px_obj_get(m1, "principalRef"), "id"),
            px_get_str(px_obj_get(m2, "principalRef"), "id")) != 0));
    PxValue *issuers = px_arr(arena);
    px_arr_push(arena, issuers, px_str(arena, px_get_str(m1, "issuer")));
    px_arr_push(arena, issuers, px_str(arena, px_get_str(m2, "issuer")));
    px_obj_set(arena, out, "issuers", issuers);
    return out;
}

static PxValue *scenario_epoch_change(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *r1 = px_parse(arena,
        "{\"id\":\"agent-1\",\"version\":\"epoch-1\"}");
    PxValue *r2 = px_parse(arena,
        "{\"id\":\"agent-1\",\"version\":\"epoch-2\"}");
    PxValue *first = NULL;
    PxValue *second = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ref(arena, "nomivela", "registryAgent", r1,
            false, &first, &error) ||
            !px_correlation_map_ref(arena, "nomivela", "registryAgent", r2,
                false, &second, &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    bool distinct = strcmp(px_get_str(first, "version"),
        px_get_str(second, "version")) != 0;
    px_obj_set(arena, out, "distinctEpochRefs",
        px_num(arena, distinct ? 1 : 0));
    PxValue *snap = root_run(arena, "run-1", NULL);
    PxValue *action = start_action(arena, snap, "action-1");
    PxValue *one = start_attempt(arena, action, "att-1");
    PxValue *again = start_attempt(arena, action, "att-1");
    PxValue *two = start_attempt(arena, again, "att-2");
    if (two == NULL) {
        return NULL;
    }
    PxValue *attempts = px_arr(arena);
    px_arr_push(arena, attempts, px_str(arena, px_get_str(one, "attemptId")));
    px_arr_push(arena, attempts, px_str(arena, px_get_str(two, "attemptId")));
    px_obj_set(arena, out, "attempts", attempts);
    return out;
}

static PxValue *scenario_nomivela_evidence(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    PxValue *one = NULL;
    PxValue *two = NULL;
    const char *error = NULL;
    if (!px_correlation_map_nomivela_evidence(arena, px_parse(arena,
            "{\"source\":\"registry-a\",\"correlationId\":\"c-1\"}"), &one,
            &error) ||
            !px_correlation_map_nomivela_evidence(arena, px_parse(arena,
                "{\"source\":\"registry-b\",\"correlationId\":\"c-1\"}"),
                &two, &error)) {
        return NULL;
    }
    if (!px_correlation_add_domain_ref(arena, snap, one, false, &snap,
            &error) ||
            !px_correlation_add_domain_ref(arena, snap, two, false, &snap,
                &error)) {
        return NULL;
    }
    PxValue *refs = px_obj_get(snap, "domainRefs");
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "distinctFacts",
        px_num(arena, (double)refs->as.array.len));
    if (!px_correlation_add_domain_ref(arena, snap, one, false, &snap,
            &error)) {
        return NULL;
    }
    px_obj_set(arena, out, "redeliveryCount", px_num(arena,
        (double)(px_obj_get(snap, "domainRefs")->as.array.len - 1)));
    return out;
}

static PxValue *scenario_eidovela_profiles(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *v3 = NULL;
    PxValue *v2 = NULL;
    const char *error = NULL;
    if (!px_correlation_map_eidovela_context(arena, px_parse(arena,
            "{\"issuer\":\"idp\",\"namespace\":\"ns-1\","
            "\"subjectRef\":{\"id\":\"user-1\"}}"), "v3", &v3, &error) ||
            !px_correlation_map_eidovela_context(arena, px_parse(arena,
                "{\"issuer\":\"idp\",\"subjectRef\":{\"id\":\"user-1\"},"
                "\"tenant_id\":\"legacy\"}"), "v2", &v2, &error)) {
        return NULL;
    }
    PxValue *bad = NULL;
    const char *rejected = px_correlation_map_eidovela_context(arena,
        px_parse(arena,
            "{\"issuer\":\"idp\",\"namespace\":\"ns-1\","
            "\"tenant_id\":\"legacy\",\"subjectRef\":{\"id\":\"user-1\"}}"),
        "v3", &bad, &error) ? "ok" : error;
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "v3Namespace",
        px_str(arena, px_get_str(v3, "namespace")));
    px_obj_set(arena, out, "v2Namespace", px_obj_get(v2, "namespace"));
    px_obj_set(arena, out, "v2RawTenant",
        px_str(arena, px_get_str(v2, "rawTenantClaim")));
    px_obj_set(arena, out, "v3LegacyRejected", px_str(arena,
        rejected != NULL ? rejected : PRAXO_CORRELATION_INVALID));
    return out;
}

static PxValue *scenario_ontovela_twin_agent(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *twin = NULL;
    PxValue *agent = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ref(arena, "ontovela", "twin", px_parse(arena,
            "{\"id\":\"agent-1\"}"), false, &twin, &error) ||
            !px_correlation_map_ref(arena, "nomivela", "registryAgent",
                px_parse(arena, "{\"id\":\"agent-1\"}"), false, &agent,
                &error)) {
        return NULL;
    }
    PxValue *observed = NULL;
    const char *observed_code = px_correlation_map_ontovela_assertion(arena,
        px_parse(arena,
            "{\"id\":\"assert-1\",\"source\":\"unverified\","
            "\"stateKind\":\"observed\",\"sourceVerified\":false,"
            "\"sourceClass\":\"independent-observer\",\"evidenceRef\":{"
            "\"source\":\"kelivela\",\"type\":\"receipt\",\"id\":\"r-1\"}}"),
        &observed, &error) ? "ok" : error;
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "refsDistinct", px_bool(arena,
        strcmp(px_get_str(twin, "source"), px_get_str(agent, "source")) != 0 ||
        strcmp(px_get_str(twin, "type"), px_get_str(agent, "type")) != 0));
    px_obj_set(arena, out, "unauthorizedObserved", px_str(arena,
        observed_code != NULL ? observed_code : PRAXO_CORRELATION_INVALID));
    return out;
}

static PxValue *scenario_bitemporal_versions(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    snap = with_domain(arena, snap, "aegivela", "policyDecision", "dec-1",
        "1");
    snap = with_domain(arena, snap, "aegivela", "policyDecision", "dec-1",
        "2");
    if (snap == NULL) {
        return NULL;
    }
    PxValue *refs = px_obj_get(snap, "domainRefs");
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "distinctVersions",
        px_num(arena, (double)refs->as.array.len));
    PxValue *versions = px_arr(arena);
    for (size_t index = 0; index < refs->as.array.len; index++) {
        px_arr_push(arena, versions, px_str(arena,
            px_get_str(refs->as.array.items[index], "version")));
    }
    px_obj_set(arena, out, "versions", versions);
    return out;
}

static PxValue *scenario_approval_state_change(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *snap = root_run(arena, "run-1", NULL);
    snap = with_link(arena, snap, "approved-by", "symbivela", "approval",
        "appr-1");
    PxValue *stale = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ontovela_assertion(arena, px_parse(arena,
            "{\"id\":\"assert-1\",\"source\":\"sensor\","
            "\"stateKind\":\"observed\",\"basisStatus\":\"stale\","
            "\"sourceVerified\":true,\"sourceClass\":"
            "\"independent-observer\",\"evidenceRef\":{\"source\":"
            "\"kelivela\",\"type\":\"receipt\",\"id\":\"r-1\"}}"),
            &stale, &error)) {
        return NULL;
    }
    snap = with_link(arena, snap, "evaluated-by", "aegivela",
        "policyEvaluation", "eval-2");
    if (snap == NULL) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "basisStatus",
        px_str(arena, px_get_str(stale, "basisStatus")));
    px_obj_set(arena, out, "linkTypes",
        array_of_field(arena, px_obj_get(snap, "causalLinks"), "type"));
    return out;
}

static PxValue *scenario_state_kind_effect(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *mapped = NULL;
    PxValue *retry = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ontovela_effect(arena, px_parse(arena,
            "{\"effectId\":\"effect-1\",\"stateKind\":\"simulated\","
            "\"evidenceRef\":{\"source\":\"kelivela\",\"type\":\"receipt\","
            "\"id\":\"r-1\"}}"), &mapped, &error) ||
            !px_correlation_authorize_retry(arena, px_parse(arena,
                "{\"effectCertainty\":\"unknown\"}"), &retry, &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "stateKind",
        px_str(arena, px_get_str(mapped, "stateKind")));
    px_obj_set(arena, out, "effectType",
        px_str(arena, px_get_str(px_obj_get(mapped, "effectRef"), "type")));
    px_obj_set(arena, out, "unknownRetryAllow",
        px_bool(arena, px_get_bool(retry, "allowRetry", true)));
    return out;
}

static PxValue *scenario_world_ingest(PxArena *arena, const PxValue *input) {
    (void)input;
    PxValue *mapped = NULL;
    const char *error = NULL;
    if (!px_correlation_map_ontovela_effect(arena, px_parse(arena,
            "{\"effectId\":\"effect-1\",\"stateKind\":\"reported\","
            "\"evidenceRef\":{\"source\":\"kelivela\",\"type\":\"receipt\","
            "\"id\":\"r-1\"}}"), &mapped, &error)) {
        return NULL;
    }
    PxValue *snap = root_run(arena, "run-1", NULL);
    PxValue *effect = px_obj_get(mapped, "effectRef");
    if (!px_correlation_add_domain_ref(arena, snap, effect, false, &snap,
            &error) ||
            !px_correlation_add_domain_ref(arena, snap, effect, false, &snap,
                &error)) {
        return NULL;
    }
    size_t effects = px_obj_get(snap, "domainRefs")->as.array.len;
    PxValue *assert1 = px_parse(arena,
        "{\"source\":\"ontovela\",\"type\":\"assertion\","
        "\"id\":\"effect:effect-1\"}");
    PxValue *assert2 = px_parse(arena,
        "{\"source\":\"ontovela\",\"type\":\"assertion\","
        "\"id\":\"effect:effect-1:alt\"}");
    if (!px_correlation_add_domain_ref(arena, snap, assert1, false, &snap,
            &error) ||
            !px_correlation_add_domain_ref(arena, snap, assert2, false, &snap,
                &error)) {
        return NULL;
    }
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "sameEffectCount", px_num(arena, (double)effects));
    px_obj_set(arena, out, "assertionCount", px_num(arena,
        (double)(px_obj_get(snap, "domainRefs")->as.array.len - effects)));
    return out;
}

static PxValue *scenario_trace_vs_world(PxArena *arena,
        const PxValue *input) {
    (void)input;
    PxValue *headers = px_obj(arena);
    px_obj_set(arena, headers, "traceparent", px_str(arena,
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
    PxValue *decoded = NULL;
    PxValue *envelope = NULL;
    const char *error = NULL;
    if (!px_correlation_decode_observation(arena, headers, &decoded,
            &error) ||
            !px_correlation_map_harmovela_envelope(arena, px_parse(arena,
                "{\"id\":\"env-1\",\"source\":\"symbivela\","
                "\"causation_id\":\"env-0\",\"correlation_id\":\"corr-1\"}"),
                &envelope, &error)) {
        return NULL;
    }
    PxValue *trace_links = px_obj_get(decoded, "causalLinks");
    PxValue *links = px_obj_get(envelope, "causalLinks");
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "traceLinks", px_num(arena,
        trace_links != NULL && trace_links->type == PX_ARR ?
        (double)trace_links->as.array.len : 0));
    px_obj_set(arena, out, "causationLinks", px_num(arena,
        (double)links->as.array.len));
    px_obj_set(arena, out, "causationType", px_str(arena,
        px_get_str(links->as.array.items[0], "type")));
    return out;
}
PxValue *correlation05_scenario_b(const char *scenario, const PxValue *input,
        PxArena *arena) {
    if (strcmp(scenario, "otlp_payload") == 0) {
        return scenario_otlp_payload(arena, input);
    }
    if (strcmp(scenario, "missing_context") == 0) {
        return scenario_missing_context(arena, input);
    }
    if (strcmp(scenario, "identity_separation") == 0) {
        return scenario_identity_separation(arena, input);
    }
    if (strcmp(scenario, "epoch_change") == 0) {
        return scenario_epoch_change(arena, input);
    }
    if (strcmp(scenario, "nomivela_evidence") == 0) {
        return scenario_nomivela_evidence(arena, input);
    }
    if (strcmp(scenario, "eidovela_profiles") == 0) {
        return scenario_eidovela_profiles(arena, input);
    }
    if (strcmp(scenario, "ontovela_twin_agent") == 0) {
        return scenario_ontovela_twin_agent(arena, input);
    }
    if (strcmp(scenario, "bitemporal_versions") == 0) {
        return scenario_bitemporal_versions(arena, input);
    }
    if (strcmp(scenario, "approval_state_change") == 0) {
        return scenario_approval_state_change(arena, input);
    }
    if (strcmp(scenario, "state_kind_effect") == 0) {
        return scenario_state_kind_effect(arena, input);
    }
    if (strcmp(scenario, "world_ingest") == 0) {
        return scenario_world_ingest(arena, input);
    }
    if (strcmp(scenario, "trace_vs_world") == 0) {
        return scenario_trace_vs_world(arena, input);
    }
    return NULL;
}
