module spec05.cor;

import std.stdio : writeln;

import praxo.json : JSONType, JSONValue, equals, parse;
import praxo.correlation;
import spec05.support;

private JSONValue scenarioConcurrentRuns(JSONValue data) {
    string[] runIds;
    string[] actionIds;
    string[] attemptIds;
    string[] sessions;
    foreach (row; field(data, "runs").array) {
        auto snap = startRun(JSONValue(null), field(row, "id"), field(row, "session"),
            JSONValue(null));
        auto action = startAction(snap, field(row, "action"));
        auto attempt = startAttempt(action, field(row, "attempt"));
        runIds ~= field(attempt, "runId").str;
        actionIds ~= field(attempt, "actionId").str;
        attemptIds ~= field(attempt, "attemptId").str;
        sessions ~= field(attempt, "sessionId").str;
    }
    bool[string] uniqueRuns;
    bool[string] uniqueAttempts;
    foreach (value; runIds) uniqueRuns[value] = true;
    foreach (value; attemptIds) uniqueAttempts[value] = true;
    const bool distinct = uniqueRuns.length == runIds.length &&
        uniqueAttempts.length == attemptIds.length;
    JSONValue[string] result;
    result["runIds"] = stringArray(runIds);
    result["actionIds"] = stringArray(actionIds);
    result["attemptIds"] = stringArray(attemptIds);
    result["sessions"] = stringArray(sessions);
    result["distinct"] = JSONValue(distinct);
    return JSONValue(result);
}

private JSONValue scenarioSameAction(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto action = startAction(snap, JSONValue("action-1"));
    auto first = startAttempt(action, JSONValue("att-1"));
    first = addCausalLink(first, parse(
        `{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-1"}}`));
    auto second = startAttempt(first, JSONValue("att-2"));
    second = addCausalLink(second, parse(
        `{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-2"}}`));
    string[] evaluationIds;
    foreach (link; field(second, "causalLinks").array) {
        evaluationIds ~= field(field(link, "target"), "id").str;
    }
    JSONValue[string] result;
    result["actionId"] = field(second, "actionId");
    result["attemptIds"] = stringArray([field(first, "attemptId").str, field(second, "attemptId").str]);
    result["evaluationIds"] = stringArray(evaluationIds);
    return JSONValue(result);
}

private JSONValue scenarioDelegationFanIn(JSONValue data) {
    auto root = startRun(JSONValue(null), field(data, "root"));
    JSONValue[] children;
    foreach (child; field(data, "children").array) {
        children ~= startRun(root, child);
    }
    auto joined = root;
    foreach (child; children) {
        JSONValue[string] target;
        target["source"] = JSONValue("praxo-core");
        target["type"] = JSONValue("run");
        target["id"] = field(child, "runId");
        JSONValue[string] link;
        link["type"] = JSONValue("links-run");
        link["target"] = JSONValue(target);
        joined = addCausalLink(joined, JSONValue(link));
    }
    string[] parentRunIds;
    string[] rootRunIds;
    string[] joinTargets;
    foreach (child; children) {
        parentRunIds ~= field(child, "parentRunId").str;
        rootRunIds ~= field(child, "rootRunId").str;
    }
    foreach (link; field(joined, "causalLinks").array) {
        joinTargets ~= field(field(link, "target"), "id").str;
    }
    JSONValue[string] result;
    result["parentRunIds"] = stringArray(parentRunIds);
    result["rootRunIds"] = stringArray(rootRunIds);
    result["joinTargets"] = stringArray(joinTargets);
    return JSONValue(result);
}

private JSONValue scenarioWorkerRetryResume(JSONValue data) {
    auto parent = validate(parse(`{"runId":"run-parent","rootRunId":"run-parent","sessionId":"sess-1","scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},"attemptId":"attempt-old"}`));
    const string encoded = encodeWorker(parent);
    auto adopted = adoptWorkerContext(JSONValue(encoded), JSONValue("run-worker"));
    auto attempt = startAttempt(startAction(adopted, JSONValue("action-worker")),
        JSONValue("att-worker"));
    auto resumed = resumeRun(attempt, JSONValue("run-worker-resumed"),
        parse(`{"source":"store","type":"checkpoint","id":"ckpt-w"}`));
    string[] linkTypes;
    foreach (link; field(adopted, "causalLinks").array) {
        linkTypes ~= field(link, "type").str;
    }
    string[] resumedTypes;
    foreach (link; field(resumed, "causalLinks").array) {
        resumedTypes ~= field(link, "type").str;
    }
    JSONValue[string] result;
    result["localRun"] = field(adopted, "runId");
    result["localRoot"] = field(adopted, "rootRunId");
    result["attemptIdPreserved"] = JSONValue(hasField(adopted, "attemptId"));
    result["linkTypes"] = stringArray(linkTypes);
    result["resumedRun"] = field(resumed, "runId");
    result["resumedTypes"] = stringArray(resumedTypes);
    result["oldAttemptVisible"] = JSONValue(hasField(resumed, "attemptId"));
    return JSONValue(result);
}

private JSONValue scenarioHumanVsPolicy(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    JSONValue[] links = [
        parse(`{"type":"authorized-by","target":{"source":"aegivela","type":"policyDecision","id":"dec-1"}}`),
        parse(`{"type":"approved-by","target":{"source":"symbivela","type":"approval","id":"appr-1"}}`),
        parse(`{"type":"human-decided-by","target":{"source":"symbivela","type":"humanDecision","id":"hd-1"}}`),
    ];
    foreach (link; links) snap = addCausalLink(snap, link);
    string[] linkTypes;
    string[] targetTypes;
    foreach (link; field(snap, "causalLinks").array) {
        linkTypes ~= field(link, "type").str;
        targetTypes ~= field(field(link, "target"), "type").str;
    }
    JSONValue[string] result;
    result["linkTypes"] = stringArray(linkTypes);
    result["targetTypes"] = stringArray(targetTypes);
    return JSONValue(result);
}

private JSONValue scenarioEffectUnknown(JSONValue data) {
    auto unknown = authorizeRetry(parse(`{"effectCertainty":"unknown"}`));
    auto reconciled = authorizeRetry(parse(`{"effectCertainty":"unknown","reconciled":true,"effectConfirmedAbsent":true}`));
    auto committed = authorizeRetry(parse(`{"effectCertainty":"committed"}`));
    JSONValue[string] result;
    result["unknown"] = unknown;
    result["reconciled"] = reconciled;
    result["committed"] = committed;
    return JSONValue(result);
}

private JSONValue scenarioOtelOff(JSONValue data) {
    const string missing = jsonCode(() {
        decodeObservation(parse(`{"baggage":"tenant=secret"}`));
    });
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    snap = addCausalLink(snap, parse(
        `{"type":"observes","target":{"source":"kelivela","type":"receipt","id":"r-1"}}`));
    JSONValue[string] result;
    result["missingTrace"] = JSONValue(missing);
    result["linkCount"] = JSONValue(cast(long) field(snap, "causalLinks").array.length);
    result["observationRequired"] = JSONValue(false);
    return JSONValue(result);
}

private JSONValue scenarioForgedIdentity(JSONValue data) {
    const string unknown = jsonCode(() {
        validate(parse(`{"runId":"run-1","tenantId":"forged"}`));
    });
    const string missing = jsonCode(() {
        decodeObservation(parse(
            `{"traceparent":"00-00000000000000000000000000000000-1111111111111111-01"}`));
    });
    auto reference = validateRef(parse(
        `{"source":"host","type":"scope","id":"scope-1","verified":true}`), true);
    auto decoded = decodeObservation(parse(
        `{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01","baggage":"tenant=forged"}`));
    JSONValue[string] result;
    result["unknownField"] = JSONValue(unknown);
    result["forgedTrace"] = JSONValue(missing);
    result["verified"] = field(reference, "verified");
    result["baggageDropped"] = JSONValue(!hasField(decoded, "baggage"));
    return JSONValue(result);
}

private JSONValue scenarioDuplicateEvents(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto link = parse(`{"type":"observes","target":{"source":"kelivela","type":"receipt","id":"r-1"}}`);
    auto reference = parse(`{"source":"ontovela","type":"assertion","id":"a-1"}`);
    snap = addCausalLink(snap, link);
    snap = addCausalLink(snap, link);
    snap = addDomainRef(snap, reference);
    snap = addDomainRef(snap, reference);
    const long duplicateLinks = cast(long) field(snap, "causalLinks").array.length;
    const long duplicateRefs = cast(long) field(snap, "domainRefs").array.length;
    snap = addCausalLink(snap, parse(
        `{"type":"observes","target":{"source":"ontovela","type":"assertion","id":"a-late"}}`));
    JSONValue[string] result;
    result["duplicateLinks"] = JSONValue(duplicateLinks);
    result["duplicateRefs"] = JSONValue(duplicateRefs);
    result["afterLateLink"] = JSONValue(cast(long) field(snap, "causalLinks").array.length);
    return JSONValue(result);
}

private JSONValue scenarioKelivelaCancel(JSONValue data) {
    auto mapped = mapOntovelaEffect(parse(
        `{"effectId":"effect-1","stateKind":"inferred","effectCertainty":"unknown","evidenceRef":{"source":"kelivela","type":"receipt","id":"rcpt-1"},"cancelRequested":true,"cleanupConfirmed":false}`));
    auto reported = hasField(mapped, "cleanupConfirmed") &&
        field(mapped, "cleanupConfirmed").type == JSONType.true_;
    JSONValue[string] result;
    result["stateKind"] = field(mapped, "stateKind");
    result["effectType"] = field(field(mapped, "effectRef"), "type");
    result["reportedStopped"] = JSONValue(reported);
    return JSONValue(result);
}

private JSONValue scenarioCrossLanguageModel(JSONValue data) {
    auto first = parse(`{"runId":"run-1","rootRunId":"run-1","sessionId":"s-1"}`);
    auto second = parse(`{"sessionId":"s-1","rootRunId":"run-1","runId":"run-1"}`);
    const bool canonicalSame = canonicalJsonText(validate(first)) ==
        canonicalJsonText(validate(second));
    const bool projectionSame = equals(project(first), project(second));
    JSONValue[string] result;
    result["canonicalStable"] = JSONValue(canonicalSame);
    result["projectionStable"] = JSONValue(projectionSame);
    result["nativeParityClaimed"] = JSONValue(false);
    return JSONValue(result);
}

private JSONValue scenarioSamplingUnknown(JSONValue data) {
    auto unsampled = decodeObservation(parse(
        `{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"}`));
    auto sampled = decodeObservation(parse(
        `{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}`));
    auto retry = authorizeRetry(parse(`{"effectCertainty":"unknown"}`));
    bool[] sampledFlags = [
        field(unsampled, "sampled").type == JSONType.true_,
        field(sampled, "sampled").type == JSONType.true_,
    ];
    JSONValue[string] result;
    result["unsampledTraceValid"] = JSONValue(
        field(unsampled, "traceId").str == "0123456789abcdef0123456789abcdef");
    result["sampled"] = boolArray(sampledFlags);
    result["unknownRetryAllow"] = field(retry, "allowRetry");
    return JSONValue(result);
}

private JSONValue scenarioOtlpPayload(JSONValue data) {
    JSONValue[string] result;
    result["status"] = JSONValue("not-run-in-core-model");
    result["requires"] = JSONValue("adapter lifecycle OTLP collector harness");
    return JSONValue(result);
}

private JSONValue scenarioMissingContext(JSONValue data) {
    const string observation = jsonCode(() {
        decodeObservation(parse(`{}`));
    });
    const string worker = jsonCode(() {
        decodeWorker(JSONValue(
            `{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}`));
    });
    JSONValue[string] result;
    result["observation"] = JSONValue(observation);
    result["worker"] = JSONValue(worker);
    return JSONValue(result);
}

private JSONValue scenarioIdentitySeparation(JSONValue data) {
    auto first = mapEidovelaContext(parse(
        `{"issuer":"https://idp-a.example","namespace":"ns-a","subjectRef":{"id":"agent-1"}}`),
        JSONValue("v3"));
    auto second = mapEidovelaContext(parse(
        `{"issuer":"https://idp-b.example","namespace":"ns-b","subjectRef":{"id":"agent-1"}}`),
        JSONValue("v3"));
    JSONValue[string] result;
    result["distinct"] = JSONValue(
        field(field(first, "principalRef"), "id").str !=
        field(field(second, "principalRef"), "id").str);
    result["issuers"] = stringArray([field(first, "issuer").str, field(second, "issuer").str]);
    return JSONValue(result);
}

private JSONValue scenarioEpochChange(JSONValue data) {
    auto first = mapRef(JSONValue("nomivela"), JSONValue("registryAgent"),
        parse(`{"id":"agent-1","version":"epoch-1"}`));
    auto second = mapRef(JSONValue("nomivela"), JSONValue("registryAgent"),
        parse(`{"id":"agent-1","version":"epoch-2"}`));
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto action = startAction(snap, JSONValue("action-1"));
    auto firstAttempt = startAttempt(action, JSONValue("att-1"));
    auto secondAttempt = startAttempt(startAttempt(action, JSONValue("att-1")),
        JSONValue("att-2"));
    JSONValue[string] result;
    result["distinctEpochRefs"] = JSONValue(refKeysEqual(first, second) ? 0L : 1L);
    result["attempts"] = stringArray([
        field(firstAttempt, "attemptId").str,
        field(secondAttempt, "attemptId").str,
    ]);
    return JSONValue(result);
}

private JSONValue scenarioNomivelaEvidence(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto one = mapNomivelaEvidence(parse(`{"source":"registry-a","correlationId":"c-1"}`));
    auto two = mapNomivelaEvidence(parse(`{"source":"registry-b","correlationId":"c-1"}`));
    snap = addDomainRef(addDomainRef(snap, one), two);
    const long distinctFacts = cast(long) field(snap, "domainRefs").array.length;
    snap = addDomainRef(snap, one);
    JSONValue[string] result;
    result["distinctFacts"] = JSONValue(distinctFacts);
    result["redeliveryCount"] = JSONValue(cast(long) field(snap, "domainRefs").array.length - 1);
    return JSONValue(result);
}

private JSONValue scenarioEidovelaProfiles(JSONValue data) {
    auto v3 = mapEidovelaContext(parse(
        `{"issuer":"idp","namespace":"ns-1","subjectRef":{"id":"user-1"}}`),
        JSONValue("v3"));
    auto v2 = mapEidovelaContext(parse(
        `{"issuer":"idp","subjectRef":{"id":"user-1"},"tenant_id":"legacy"}`),
        JSONValue("v2"));
    const string rejected = jsonCode(() {
        mapEidovelaContext(parse(
            `{"issuer":"idp","namespace":"ns-1","tenant_id":"legacy","subjectRef":{"id":"user-1"}}`),
            JSONValue("v3"));
    });
    JSONValue[string] result;
    result["v3Namespace"] = field(v3, "namespace");
    result["v2Namespace"] = field(v2, "namespace");
    result["v2RawTenant"] = field(v2, "rawTenantClaim");
    result["v3LegacyRejected"] = JSONValue(rejected);
    return JSONValue(result);
}

private JSONValue scenarioOntovelaTwinAgent(JSONValue data) {
    auto twin = mapRef(JSONValue("ontovela"), JSONValue("twin"), parse(`{"id":"agent-1"}`));
    auto agent = mapRef(JSONValue("nomivela"), JSONValue("registryAgent"),
        parse(`{"id":"agent-1"}`));
    const string observed = jsonCode(() {
        mapOntovelaAssertion(parse(
            `{"id":"assert-1","source":"unverified","stateKind":"observed","sourceVerified":false,"sourceClass":"independent-observer","evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}`));
    });
    JSONValue[string] result;
    result["refsDistinct"] = JSONValue(!refKeysEqual(twin, agent));
    result["unauthorizedObserved"] = JSONValue(observed);
    return JSONValue(result);
}

private JSONValue scenarioBitemporalVersions(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto one = parse(`{"source":"aegivela","type":"policyDecision","id":"dec-1","version":"1"}`);
    auto two = parse(`{"source":"aegivela","type":"policyDecision","id":"dec-1","version":"2"}`);
    snap = addDomainRef(addDomainRef(snap, one), two);
    string[] versions;
    foreach (reference; field(snap, "domainRefs").array) {
        versions ~= field(reference, "version").str;
    }
    JSONValue[string] result;
    result["distinctVersions"] = JSONValue(cast(long) field(snap, "domainRefs").array.length);
    result["versions"] = stringArray(versions);
    return JSONValue(result);
}

private JSONValue scenarioApprovalStateChange(JSONValue data) {
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    snap = addCausalLink(snap, parse(
        `{"type":"approved-by","target":{"source":"symbivela","type":"approval","id":"appr-1"}}`));
    auto stale = mapOntovelaAssertion(parse(
        `{"id":"assert-1","source":"sensor","stateKind":"observed","basisStatus":"stale","sourceVerified":true,"sourceClass":"independent-observer","evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}`));
    snap = addCausalLink(snap, parse(
        `{"type":"evaluated-by","target":{"source":"aegivela","type":"policyEvaluation","id":"eval-2"}}`));
    string[] linkTypes;
    foreach (link; field(snap, "causalLinks").array) linkTypes ~= field(link, "type").str;
    JSONValue[string] result;
    result["basisStatus"] = field(stale, "basisStatus");
    result["linkTypes"] = stringArray(linkTypes);
    return JSONValue(result);
}

private JSONValue scenarioStateKindEffect(JSONValue data) {
    auto mapped = mapOntovelaEffect(parse(
        `{"effectId":"effect-1","stateKind":"simulated","evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}`));
    auto retry = authorizeRetry(parse(`{"effectCertainty":"unknown"}`));
    JSONValue[string] result;
    result["stateKind"] = field(mapped, "stateKind");
    result["effectType"] = field(field(mapped, "effectRef"), "type");
    result["unknownRetryAllow"] = field(retry, "allowRetry");
    return JSONValue(result);
}

private JSONValue scenarioWorldIngest(JSONValue data) {
    auto mapped = mapOntovelaEffect(parse(
        `{"effectId":"effect-1","stateKind":"reported","evidenceRef":{"source":"kelivela","type":"receipt","id":"r-1"}}`));
    auto snap = startRun(JSONValue(null), JSONValue("run-1"));
    auto effectRef = field(mapped, "effectRef");
    snap = addDomainRef(snap, effectRef);
    snap = addDomainRef(snap, effectRef);
    const long effects = cast(long) field(snap, "domainRefs").array.length;
    snap = addDomainRef(snap, parse(
        `{"source":"ontovela","type":"assertion","id":"effect:effect-1"}`));
    snap = addDomainRef(snap, parse(
        `{"source":"ontovela","type":"assertion","id":"effect:effect-1:alt"}`));
    JSONValue[string] result;
    result["sameEffectCount"] = JSONValue(effects);
    result["assertionCount"] = JSONValue(cast(long) field(snap, "domainRefs").array.length - effects);
    return JSONValue(result);
}

private JSONValue scenarioTraceVsWorld(JSONValue data) {
    auto decoded = decodeObservation(parse(
        `{"traceparent":"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}`));
    auto envelope = mapHarmovelaEnvelope(parse(
        `{"id":"env-1","source":"symbivela","causation_id":"env-0","correlation_id":"corr-1"}`));
    const long traceLinks = hasField(decoded, "causalLinks")
        ? cast(long) field(decoded, "causalLinks").array.length : 0;
    auto causalLinks = field(envelope, "causalLinks").array;
    JSONValue[string] result;
    result["traceLinks"] = JSONValue(traceLinks);
    result["causationLinks"] = JSONValue(cast(long) causalLinks.length);
    result["causationType"] = field(causalLinks[0], "type");
    return JSONValue(result);
}

JSONValue executeScenario(string scenario, JSONValue data) {
    switch (scenario) {
        case "concurrent_runs": return scenarioConcurrentRuns(data);
        case "same_action": return scenarioSameAction(data);
        case "delegation_fan_in": return scenarioDelegationFanIn(data);
        case "worker_retry_resume": return scenarioWorkerRetryResume(data);
        case "human_vs_policy": return scenarioHumanVsPolicy(data);
        case "effect_unknown": return scenarioEffectUnknown(data);
        case "otel_off": return scenarioOtelOff(data);
        case "forged_identity": return scenarioForgedIdentity(data);
        case "duplicate_events": return scenarioDuplicateEvents(data);
        case "kelivela_cancel": return scenarioKelivelaCancel(data);
        case "cross_language_model": return scenarioCrossLanguageModel(data);
        case "sampling_unknown": return scenarioSamplingUnknown(data);
        case "otlp_payload": return scenarioOtlpPayload(data);
        case "missing_context": return scenarioMissingContext(data);
        case "identity_separation": return scenarioIdentitySeparation(data);
        case "epoch_change": return scenarioEpochChange(data);
        case "nomivela_evidence": return scenarioNomivelaEvidence(data);
        case "eidovela_profiles": return scenarioEidovelaProfiles(data);
        case "ontovela_twin_agent": return scenarioOntovelaTwinAgent(data);
        case "bitemporal_versions": return scenarioBitemporalVersions(data);
        case "approval_state_change": return scenarioApprovalStateChange(data);
        case "state_kind_effect": return scenarioStateKindEffect(data);
        case "world_ingest": return scenarioWorldIngest(data);
        case "trace_vs_world": return scenarioTraceVsWorld(data);
        default: throw new Exception("unknown cor scenario: " ~ scenario);
    }
}

int runCorFixture(JSONValue fixture, string source, bool verbose = true) {
    check05(isObject(fixture) && field(fixture, "specVersion").type == JSONType.string &&
        field(fixture, "specVersion").str == "0.5.0", source ~ ": invalid cor fixture");
    auto cases = field(fixture, "cases");
    check05(isArray(cases) && cases.array.length > 0, source ~ ": cor cases must not be empty");
    string[] seen;
    int count = 0;
    foreach (testCase; cases.array) {
        check05(isObject(testCase), source ~ ": cor case must be an object");
        const string caseId = stringField(testCase, "id");
        check05(caseId.length > 0, source ~ ": missing cor case id");
        foreach (existing; seen) check05(existing != caseId, source ~ ": duplicate cor case id " ~ caseId);
        seen ~= caseId;
        const string scenario = stringField(testCase, "scenario");
        auto input = fieldOr(testCase, "input", emptyObject());
        if (isNull(input)) input = emptyObject();
        auto actual = executeScenario(scenario, input);
        auto expected = field(testCase, "expect");
        check05(isObject(expected), source ~ ": cor case " ~ caseId ~ " missing expect");
        if (!equals(actual, expected)) {
            throw new Exception("SPEC05 cor " ~ source ~ " case " ~ caseId ~
                " expected " ~ canonicalJsonText(expected) ~ " got " ~ canonicalJsonText(actual));
        }
        count++;
    }
    if (verbose) writeln("SPEC05 cor fixture ", source, " passed cases=", count);
    return count;
}
