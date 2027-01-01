function ref_key_dict(ref)
    return (String(ref["source"]), String(ref["type"]), String(ref["id"]),
            haskey(ref, "version") ? String(ref["version"]) : nothing)
end

function scenario_concurrent_runs(data)
    runs = String[]; actions = String[]; attempts = String[]; sessions = String[]
    for row in data["runs"]
        snap = COR.start_run(nothing, row["id"], row["session"])
        action = COR.start_action(snap, row["action"])
        attempt = COR.start_attempt(action, row["attempt"])
        push!(runs, attempt["runId"])
        push!(actions, attempt["actionId"])
        push!(attempts, attempt["attemptId"])
        push!(sessions, attempt["sessionId"])
    end
    distinct = length(unique(runs)) == length(runs) &&
               length(unique(attempts)) == length(attempts)
    return Dict{String,Any}("runIds" => runs, "actionIds" => actions,
                            "attemptIds" => attempts, "sessions" => sessions,
                            "distinct" => distinct)
end

function scenario_same_action(_)
    snap = COR.start_run(nothing, "run-1")
    action = COR.start_action(snap, "action-1")
    first = COR.start_attempt(action, "att-1")
    first = COR.add_causal_link(first, Dict{String,Any}(
        "type" => "evaluated-by",
        "target" => Dict{String,Any}("source" => "aegivela",
                                     "type" => "policyEvaluation", "id" => "eval-1")))
    second = COR.start_attempt(first, "att-2")
    second = COR.add_causal_link(second, Dict{String,Any}(
        "type" => "evaluated-by",
        "target" => Dict{String,Any}("source" => "aegivela",
                                     "type" => "policyEvaluation", "id" => "eval-2")))
    return Dict{String,Any}("actionId" => second["actionId"],
                            "attemptIds" => [first["attemptId"], second["attemptId"]],
                            "evaluationIds" => [link["target"]["id"] for link in second["causalLinks"]])
end

function scenario_delegation_fan_in(data)
    root = COR.start_run(nothing, data["root"])
    children = [COR.start_run(root, child) for child in data["children"]]
    joined = root
    for child in children
        joined = COR.add_causal_link(joined, Dict{String,Any}(
            "type" => "links-run",
            "target" => Dict{String,Any}("source" => "praxo-core",
                                         "type" => "run", "id" => child["runId"])))
    end
    return Dict{String,Any}(
        "parentRunIds" => [child["parentRunId"] for child in children],
        "rootRunIds" => [child["rootRunId"] for child in children],
        "joinTargets" => [link["target"]["id"] for link in joined["causalLinks"]])
end

function scenario_worker_retry_resume(_)
    parent = COR.validate(Dict{String,Any}(
        "runId" => "run-parent", "rootRunId" => "run-parent", "sessionId" => "sess-1",
        "scopeRef" => Dict{String,Any}("source" => "host", "type" => "scope",
                                       "id" => "scope-1", "verified" => true),
        "attemptId" => "attempt-old"))
    encoded = COR.encode_worker(parent)
    adopted = COR.adopt_worker_context(encoded, "run-worker")
    attempt = COR.start_attempt(COR.start_action(adopted, "action-worker"), "att-worker")
    resumed = COR.resume_run(attempt, "run-worker-resumed", Dict{String,Any}(
        "source" => "store", "type" => "checkpoint", "id" => "ckpt-w"))
    return Dict{String,Any}(
        "localRun" => adopted["runId"], "localRoot" => adopted["rootRunId"],
        "attemptIdPreserved" => haskey(adopted, "attemptId"),
        "linkTypes" => [link["type"] for link in adopted["causalLinks"]],
        "resumedRun" => resumed["runId"],
        "resumedTypes" => [link["type"] for link in resumed["causalLinks"]],
        "oldAttemptVisible" => haskey(resumed, "attemptId"))
end

function scenario_human_vs_policy(_)
    snap = COR.start_run(nothing, "run-1")
    for link in (
        Dict{String,Any}("type" => "authorized-by", "target" => Dict{String,Any}(
            "source" => "aegivela", "type" => "policyDecision", "id" => "dec-1")),
        Dict{String,Any}("type" => "approved-by", "target" => Dict{String,Any}(
            "source" => "symbivela", "type" => "approval", "id" => "appr-1")),
        Dict{String,Any}("type" => "human-decided-by", "target" => Dict{String,Any}(
            "source" => "symbivela", "type" => "humanDecision", "id" => "hd-1")),
    )
        snap = COR.add_causal_link(snap, link)
    end
    return Dict{String,Any}(
        "linkTypes" => [link["type"] for link in snap["causalLinks"]],
        "targetTypes" => [link["target"]["type"] for link in snap["causalLinks"]])
end

function scenario_effect_unknown(_)
    return Dict{String,Any}(
        "unknown" => COR.authorize_retry(Dict{String,Any}("effectCertainty" => "unknown")),
        "reconciled" => COR.authorize_retry(Dict{String,Any}(
            "effectCertainty" => "unknown", "reconciled" => true,
            "effectConfirmedAbsent" => true)),
        "committed" => COR.authorize_retry(Dict{String,Any}("effectCertainty" => "committed")))
end

function scenario_otel_off(_)
    missing = spec05_code(() -> COR.decode_observation(Dict{String,Any}("baggage" => "tenant=secret")))
    snap = COR.start_run(nothing, "run-1")
    snap = COR.add_causal_link(snap, Dict{String,Any}(
        "type" => "observes",
        "target" => Dict{String,Any}("source" => "kelivela", "type" => "receipt", "id" => "r-1")))
    return Dict{String,Any}("missingTrace" => missing,
                            "linkCount" => length(snap["causalLinks"]),
                            "observationRequired" => false)
end

function scenario_forged_identity(_)
    unknown = spec05_code(() -> COR.validate(Dict{String,Any}(
        "runId" => "run-1", "tenantId" => "forged")))
    missing = spec05_code(() -> COR.decode_observation(Dict{String,Any}(
        "traceparent" => "00-" * repeat("0", 32) * "-" * repeat("1", 16) * "-01")))
    ref = COR.validate_ref(Dict{String,Any}(
        "source" => "host", "type" => "scope", "id" => "scope-1", "verified" => true),
        nothing, true)
    decoded = COR.decode_observation(Dict{String,Any}(
        "traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        "baggage" => "tenant=forged"))
    return Dict{String,Any}("unknownField" => unknown, "forgedTrace" => missing,
                            "verified" => ref["verified"],
                            "baggageDropped" => !haskey(decoded, "baggage"))
end

function scenario_duplicate_events(_)
    snap = COR.start_run(nothing, "run-1")
    link = Dict{String,Any}("type" => "observes",
                            "target" => Dict{String,Any}("source" => "kelivela",
                                                         "type" => "receipt", "id" => "r-1"))
    ref = Dict{String,Any}("source" => "ontovela", "type" => "assertion", "id" => "a-1")
    snap = COR.add_causal_link(snap, link)
    snap = COR.add_causal_link(snap, link)
    snap = COR.add_domain_ref(snap, ref)
    snap = COR.add_domain_ref(snap, ref)
    duplicate_links = length(snap["causalLinks"])
    duplicate_refs = length(snap["domainRefs"])
    snap = COR.add_causal_link(snap, Dict{String,Any}(
        "type" => "observes",
        "target" => Dict{String,Any}("source" => "ontovela", "type" => "assertion", "id" => "a-late")))
    return Dict{String,Any}("duplicateLinks" => duplicate_links,
                            "duplicateRefs" => duplicate_refs,
                            "afterLateLink" => length(snap["causalLinks"]))
end

function scenario_kelivela_cancel(_)
    mapped = COR.map_ontovela_effect(Dict{String,Any}(
        "effectId" => "effect-1", "stateKind" => "inferred",
        "effectCertainty" => "unknown",
        "evidenceRef" => Dict{String,Any}("source" => "kelivela",
                                          "type" => "receipt", "id" => "rcpt-1"),
        "cancelRequested" => true, "cleanupConfirmed" => false))
    return Dict{String,Any}("stateKind" => mapped["stateKind"],
                            "effectType" => mapped["effectRef"]["type"],
                            "reportedStopped" => COR._py_truthy(get(mapped, "cleanupConfirmed", false)))
end

function scenario_cross_language_model(_)
    first = Dict{String,Any}("runId" => "run-1", "rootRunId" => "run-1", "sessionId" => "s-1")
    second = Dict{String,Any}("sessionId" => "s-1", "rootRunId" => "run-1", "runId" => "run-1")
    canonical_same = COR.canonical_json(COR.validate(first)) == COR.canonical_json(COR.validate(second))
    projection_same = Json.equals(COR.project(first), COR.project(second))
    return Dict{String,Any}("canonicalStable" => canonical_same,
                            "projectionStable" => projection_same,
                            "nativeParityClaimed" => false)
end

function scenario_sampling_unknown(_)
    unsampled = COR.decode_observation(Dict{String,Any}(
        "traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"))
    sampled = COR.decode_observation(Dict{String,Any}(
        "traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"))
    retry = COR.authorize_retry(Dict{String,Any}("effectCertainty" => "unknown"))
    return Dict{String,Any}(
        "unsampledTraceValid" => unsampled["traceId"] == "0123456789abcdef0123456789abcdef",
        "sampled" => Any[unsampled["sampled"], sampled["sampled"]],
        "unknownRetryAllow" => retry["allowRetry"])
end

function scenario_otlp_payload(_)
    return Dict{String,Any}("status" => "not-run-in-core-model",
                            "requires" => "adapter lifecycle OTLP collector harness")
end

function scenario_missing_context(_)
    observation = spec05_code(() -> COR.decode_observation(Dict{String,Any}()))
    worker = spec05_code(() -> COR.decode_worker(
        "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))
    return Dict{String,Any}("observation" => observation, "worker" => worker)
end

function scenario_identity_separation(_)
    first = COR.map_eidovela_context(Dict{String,Any}(
        "issuer" => "https://idp-a.example", "namespace" => "ns-a",
        "subjectRef" => Dict{String,Any}("id" => "agent-1")), "v3")
    second = COR.map_eidovela_context(Dict{String,Any}(
        "issuer" => "https://idp-b.example", "namespace" => "ns-b",
        "subjectRef" => Dict{String,Any}("id" => "agent-1")), "v3")
    return Dict{String,Any}(
        "distinct" => first["principalRef"]["id"] != second["principalRef"]["id"],
        "issuers" => Any[first["issuer"], second["issuer"]])
end

function scenario_epoch_change(_)
    first = COR.map_ref("nomivela", "registryAgent",
                        Dict{String,Any}("id" => "agent-1", "version" => "epoch-1"))
    second = COR.map_ref("nomivela", "registryAgent",
                         Dict{String,Any}("id" => "agent-1", "version" => "epoch-2"))
    snap = COR.start_run(nothing, "run-1")
    action = COR.start_action(snap, "action-1")
    first_attempt = COR.start_attempt(action, "att-1")
    second_attempt = COR.start_attempt(first_attempt, "att-2")
    attempts = Any[first_attempt["attemptId"], second_attempt["attemptId"]]
    return Dict{String,Any}(
        "distinctEpochRefs" => ref_key_dict(first) != ref_key_dict(second) ? 1 : 0,
        "attempts" => attempts)
end

function scenario_nomivela_evidence(_)
    snap = COR.start_run(nothing, "run-1")
    one = COR.map_nomivela_evidence(Dict{String,Any}(
        "source" => "registry-a", "correlationId" => "c-1"))
    two = COR.map_nomivela_evidence(Dict{String,Any}(
        "source" => "registry-b", "correlationId" => "c-1"))
    snap = COR.add_domain_ref(COR.add_domain_ref(snap, one), two)
    distinct = length(snap["domainRefs"])
    snap = COR.add_domain_ref(snap, one)
    return Dict{String,Any}("distinctFacts" => distinct,
                            "redeliveryCount" => length(snap["domainRefs"]) - 1)
end

function scenario_eidovela_profiles(_)
    v3 = COR.map_eidovela_context(Dict{String,Any}(
        "issuer" => "idp", "namespace" => "ns-1",
        "subjectRef" => Dict{String,Any}("id" => "user-1")), "v3")
    v2 = COR.map_eidovela_context(Dict{String,Any}(
        "issuer" => "idp", "subjectRef" => Dict{String,Any}("id" => "user-1"),
        "tenant_id" => "legacy"), "v2")
    rejected = spec05_code(() -> COR.map_eidovela_context(Dict{String,Any}(
        "issuer" => "idp", "namespace" => "ns-1", "tenant_id" => "legacy",
        "subjectRef" => Dict{String,Any}("id" => "user-1")), "v3"))
    return Dict{String,Any}("v3Namespace" => v3["namespace"],
                            "v2Namespace" => v2["namespace"],
                            "v2RawTenant" => v2["rawTenantClaim"],
                            "v3LegacyRejected" => rejected)
end

function scenario_ontovela_twin_agent(_)
    twin = COR.map_ref("ontovela", "twin", Dict{String,Any}("id" => "agent-1"))
    agent = COR.map_ref("nomivela", "registryAgent", Dict{String,Any}("id" => "agent-1"))
    observed = spec05_code(() -> COR.map_ontovela_assertion(Dict{String,Any}(
        "id" => "assert-1", "source" => "unverified", "stateKind" => "observed",
        "sourceVerified" => false, "sourceClass" => "independent-observer",
        "evidenceRef" => Dict{String,Any}("source" => "kelivela",
                                          "type" => "receipt", "id" => "r-1"))))
    return Dict{String,Any}("refsDistinct" => ref_key_dict(twin) != ref_key_dict(agent),
                            "unauthorizedObserved" => observed)
end

function scenario_bitemporal_versions(_)
    snap = COR.start_run(nothing, "run-1")
    one = Dict{String,Any}("source" => "aegivela", "type" => "policyDecision",
                           "id" => "dec-1", "version" => "1")
    two = Dict{String,Any}("source" => "aegivela", "type" => "policyDecision",
                           "id" => "dec-1", "version" => "2")
    snap = COR.add_domain_ref(COR.add_domain_ref(snap, one), two)
    return Dict{String,Any}(
        "distinctVersions" => length(snap["domainRefs"]),
        "versions" => Any[ref["version"] for ref in snap["domainRefs"]])
end

function scenario_approval_state_change(_)
    snap = COR.start_run(nothing, "run-1")
    snap = COR.add_causal_link(snap, Dict{String,Any}(
        "type" => "approved-by",
        "target" => Dict{String,Any}("source" => "symbivela",
                                     "type" => "approval", "id" => "appr-1")))
    stale = COR.map_ontovela_assertion(Dict{String,Any}(
        "id" => "assert-1", "source" => "sensor", "stateKind" => "observed",
        "basisStatus" => "stale", "sourceVerified" => true,
        "sourceClass" => "independent-observer",
        "evidenceRef" => Dict{String,Any}("source" => "kelivela",
                                          "type" => "receipt", "id" => "r-1")))
    snap = COR.add_causal_link(snap, Dict{String,Any}(
        "type" => "evaluated-by",
        "target" => Dict{String,Any}("source" => "aegivela",
                                     "type" => "policyEvaluation", "id" => "eval-2")))
    return Dict{String,Any}("basisStatus" => stale["basisStatus"],
                            "linkTypes" => Any[link["type"] for link in snap["causalLinks"]])
end

function scenario_state_kind_effect(_)
    mapped = COR.map_ontovela_effect(Dict{String,Any}(
        "effectId" => "effect-1", "stateKind" => "simulated",
        "evidenceRef" => Dict{String,Any}("source" => "kelivela",
                                          "type" => "receipt", "id" => "r-1")))
    retry = COR.authorize_retry(Dict{String,Any}("effectCertainty" => "unknown"))
    return Dict{String,Any}("stateKind" => mapped["stateKind"],
                            "effectType" => mapped["effectRef"]["type"],
                            "unknownRetryAllow" => retry["allowRetry"])
end

function scenario_world_ingest(_)
    mapped = COR.map_ontovela_effect(Dict{String,Any}(
        "effectId" => "effect-1", "stateKind" => "reported",
        "evidenceRef" => Dict{String,Any}("source" => "kelivela",
                                          "type" => "receipt", "id" => "r-1")))
    snap = COR.start_run(nothing, "run-1")
    snap = COR.add_domain_ref(snap, mapped["effectRef"])
    snap = COR.add_domain_ref(snap, mapped["effectRef"])
    effects = length(snap["domainRefs"])
    snap = COR.add_domain_ref(snap, Dict{String,Any}(
        "source" => "ontovela", "type" => "assertion", "id" => "effect:effect-1"))
    snap = COR.add_domain_ref(snap, Dict{String,Any}(
        "source" => "ontovela", "type" => "assertion", "id" => "effect:effect-1:alt"))
    return Dict{String,Any}("sameEffectCount" => effects,
                            "assertionCount" => length(snap["domainRefs"]) - effects)
end

function scenario_trace_vs_world(_)
    decoded = COR.decode_observation(Dict{String,Any}(
        "traceparent" => "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"))
    envelope = COR.map_harmovela_envelope(Dict{String,Any}(
        "id" => "env-1", "source" => "symbivela",
        "causation_id" => "env-0", "correlation_id" => "corr-1"))
    return Dict{String,Any}(
        "traceLinks" => length(get(decoded, "causalLinks", Any[])),
        "causationLinks" => length(envelope["causalLinks"]),
        "causationType" => envelope["causalLinks"][1]["type"])
end

const SPEC05_SCENARIOS = Dict{String,Function}(
    "concurrent_runs" => scenario_concurrent_runs,
    "same_action" => scenario_same_action,
    "delegation_fan_in" => scenario_delegation_fan_in,
    "worker_retry_resume" => scenario_worker_retry_resume,
    "human_vs_policy" => scenario_human_vs_policy,
    "effect_unknown" => scenario_effect_unknown,
    "otel_off" => scenario_otel_off,
    "forged_identity" => scenario_forged_identity,
    "duplicate_events" => scenario_duplicate_events,
    "kelivela_cancel" => scenario_kelivela_cancel,
    "cross_language_model" => scenario_cross_language_model,
    "sampling_unknown" => scenario_sampling_unknown,
    "otlp_payload" => scenario_otlp_payload,
    "missing_context" => scenario_missing_context,
    "identity_separation" => scenario_identity_separation,
    "epoch_change" => scenario_epoch_change,
    "nomivela_evidence" => scenario_nomivela_evidence,
    "eidovela_profiles" => scenario_eidovela_profiles,
    "ontovela_twin_agent" => scenario_ontovela_twin_agent,
    "bitemporal_versions" => scenario_bitemporal_versions,
    "approval_state_change" => scenario_approval_state_change,
    "state_kind_effect" => scenario_state_kind_effect,
    "world_ingest" => scenario_world_ingest,
    "trace_vs_world" => scenario_trace_vs_world,
)

function spec05_run_cor()
    fixture = spec05_read("cor.json")
    count = 0
    for case in fixture["cases"]
        scenario = get(SPEC05_SCENARIOS, case["scenario"], nothing)
        scenario === nothing && error("unknown cor scenario $(case["scenario"])")
        actual = scenario(get(case, "input", Dict{String,Any}()))
        Json.equals(actual, case["expect"]) ||
            error("$(case["id"]) $(case["scenario"]): expected $(case["expect"]), got $(actual)")
        count += 1
    end
    @test count == 24
end

