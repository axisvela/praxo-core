#include "correlation05_cor_scenarios.hpp"

#include <set>
#include <stdexcept>
#include <vector>

namespace c05::cor {

using namespace praxo::correlation;

Json startRun(const Json& runId, const std::optional<Json>& session = std::nullopt) {
    return StartRun(std::nullopt, runId, session, std::nullopt);
}

Json link(const char* type, const Json& target) {
    return object({{"type", type}, {"target", target}});
}

Json ref(std::initializer_list<std::pair<const char*, Json>> items) {
    return object(items);
}

Json scenarioConcurrentRuns(const Json& data) {
    std::vector<std::string> runIds, actionIds, attemptIds, sessions;
    std::set<std::string> runSet, attemptSet;
    for (const auto& row : data.at("runs").as_array()) {
        Json snap = startRun(row.at("id"), row.at("session"));
        Json action = StartAction(snap, row.at("action"));
        Json attempt = StartAttempt(action, row.at("attempt"));
        runIds.push_back(attempt.at("runId").as_string());
        actionIds.push_back(attempt.at("actionId").as_string());
        attemptIds.push_back(attempt.at("attemptId").as_string());
        sessions.push_back(attempt.at("sessionId").as_string());
        runSet.insert(attempt.at("runId").as_string());
        attemptSet.insert(attempt.at("attemptId").as_string());
    }
    return object({{"runIds", stringArray(runIds)},
                   {"actionIds", stringArray(actionIds)},
                   {"attemptIds", stringArray(attemptIds)},
                   {"sessions", stringArray(sessions)},
                   {"distinct", runSet.size() == runIds.size() &&
                                    attemptSet.size() == attemptIds.size()}});
}

Json scenarioSameAction(const Json&) {
    Json snap = startRun(Json("run-1"));
    Json action = StartAction(snap, Json("action-1"));
    Json first = StartAttempt(action, Json("att-1"));
    first = AddCausalLink(
        first, link("evaluated-by",
                    ref({{"source", "aegivela"},
                         {"type", "policyEvaluation"},
                         {"id", "eval-1"}})));
    Json second = StartAttempt(first, Json("att-2"));
    second = AddCausalLink(
        second, link("evaluated-by",
                     ref({{"source", "aegivela"},
                          {"type", "policyEvaluation"},
                          {"id", "eval-2"}})));
    std::vector<std::string> evalIds;
    for (const auto& item : second.at("causalLinks").as_array()) {
        evalIds.push_back(item.at("target").at("id").as_string());
    }
    return object({{"actionId", second.at("actionId")},
                   {"attemptIds", array({first.at("attemptId"),
                                         second.at("attemptId")})},
                   {"evaluationIds", stringArray(evalIds)}});
}

Json scenarioDelegationFanIn(const Json& data) {
    Json root = startRun(data.at("root"));
    std::vector<Json> children;
    for (const auto& childId : data.at("children").as_array()) {
        children.push_back(StartRun(root, childId));
    }
    Json joined = root;
    for (const auto& child : children) {
        joined = AddCausalLink(
            joined, link("links-run",
                         ref({{"source", "praxo-core"},
                              {"type", "run"},
                              {"id", child.at("runId")}})));
    }
    std::vector<std::string> parents, roots, targets;
    for (const auto& child : children) {
        parents.push_back(child.at("parentRunId").as_string());
        roots.push_back(child.at("rootRunId").as_string());
    }
    for (const auto& item : joined.at("causalLinks").as_array()) {
        targets.push_back(item.at("target").at("id").as_string());
    }
    return object({{"parentRunIds", stringArray(parents)},
                   {"rootRunIds", stringArray(roots)},
                   {"joinTargets", stringArray(targets)}});
}

Json scenarioWorkerRetryResume(const Json&) {
    Json parent = Validate(object(
        {{"runId", "run-parent"},
         {"rootRunId", "run-parent"},
         {"sessionId", "sess-1"},
         {"scopeRef", ref({{"source", "host"}, {"type", "scope"},
                           {"id", "scope-1"}, {"verified", true}})},
         {"attemptId", "attempt-old"}}));
    std::string encoded = EncodeWorker(parent);
    Json adopted = AdoptWorkerContext(Json(encoded), Json("run-worker"));
    Json attempt = StartAttempt(StartAction(adopted, Json("action-worker")),
                                Json("att-worker"));
    Json resumed = ResumeRun(
        attempt, Json("run-worker-resumed"),
        std::optional<Json>(ref({{"source", "store"},
                                 {"type", "checkpoint"},
                                 {"id", "ckpt-w"}})));
    std::vector<std::string> linkTypes, resumedTypes;
    for (const auto& item : adopted.at("causalLinks").as_array()) {
        linkTypes.push_back(item.at("type").as_string());
    }
    for (const auto& item : resumed.at("causalLinks").as_array()) {
        resumedTypes.push_back(item.at("type").as_string());
    }
    return object(
        {{"localRun", adopted.at("runId")},
         {"localRoot", adopted.at("rootRunId")},
         {"attemptIdPreserved", adopted.contains("attemptId")},
         {"linkTypes", stringArray(linkTypes)},
         {"resumedRun", resumed.at("runId")},
         {"resumedTypes", stringArray(resumedTypes)},
         {"oldAttemptVisible", resumed.contains("attemptId")}});
}

Json scenarioHumanVsPolicy(const Json&) {
    Json snap = startRun(Json("run-1"));
    snap = AddCausalLink(
        snap, link("authorized-by",
                   ref({{"source", "aegivela"}, {"type", "policyDecision"},
                        {"id", "dec-1"}})));
    snap = AddCausalLink(
        snap, link("approved-by",
                   ref({{"source", "symbivela"}, {"type", "approval"},
                        {"id", "appr-1"}})));
    snap = AddCausalLink(
        snap, link("human-decided-by",
                   ref({{"source", "symbivela"}, {"type", "humanDecision"},
                        {"id", "hd-1"}})));
    std::vector<std::string> linkTypes, targetTypes;
    for (const auto& item : snap.at("causalLinks").as_array()) {
        linkTypes.push_back(item.at("type").as_string());
        targetTypes.push_back(item.at("target").at("type").as_string());
    }
    return object({{"linkTypes", stringArray(linkTypes)},
                   {"targetTypes", stringArray(targetTypes)}});
}

Json scenarioEffectUnknown(const Json&) {
    Json unknown = AuthorizeRetry(object({{"effectCertainty", "unknown"}}));
    Json reconciled = AuthorizeRetry(object({{"effectCertainty", "unknown"},
                                             {"reconciled", true},
                                             {"effectConfirmedAbsent", true}}));
    Json committed = AuthorizeRetry(object({{"effectCertainty", "committed"}}));
    return object({{"unknown", unknown},
                   {"reconciled", reconciled},
                   {"committed", committed}});
}

Json scenarioOtelOff(const Json&) {
    std::string missing = errorCode(
        [] { DecodeObservation(object({{"baggage", "tenant=secret"}})); });
    Json snap = startRun(Json("run-1"));
    snap = AddCausalLink(
        snap, link("observes",
                   ref({{"source", "kelivela"}, {"type", "receipt"},
                        {"id", "r-1"}})));
    return object({{"missingTrace", missing},
                   {"linkCount", static_cast<int>(
                                     snap.at("causalLinks").as_array().size())},
                   {"observationRequired", false}});
}

Json scenarioForgedIdentity(const Json&) {
    std::string unknown = errorCode([] {
        Validate(object({{"runId", "run-1"}, {"tenantId", "forged"}}));
    });
    std::string forged = errorCode([] {
        std::string traceparent =
            "00-" + std::string(32, '0') + "-" + std::string(16, '1') + "-01";
        DecodeObservation(object({{"traceparent", traceparent}}));
    });
    Json checked = ValidateRef(
        ref({{"source", "host"}, {"type", "scope"}, {"id", "scope-1"},
             {"verified", true}}),
        std::nullopt, true);
    Json decoded = DecodeObservation(object(
        {{"traceparent", "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"},
         {"baggage", "tenant=forged"}}));
    return object({{"unknownField", unknown},
                   {"forgedTrace", forged},
                   {"verified", checked.at("verified")},
                   {"baggageDropped", !decoded.contains("baggage")}});
}

Json scenarioDuplicateEvents(const Json&) {
    Json snap = startRun(Json("run-1"));
    Json observationLink = link(
        "observes", ref({{"source", "kelivela"}, {"type", "receipt"},
                         {"id", "r-1"}}));
    Json domainRef =
        ref({{"source", "ontovela"}, {"type", "assertion"}, {"id", "a-1"}});
    snap = AddCausalLink(snap, observationLink);
    snap = AddCausalLink(snap, observationLink);
    snap = AddDomainRef(snap, domainRef);
    snap = AddDomainRef(snap, domainRef);
    int duplicateLinks =
        static_cast<int>(snap.at("causalLinks").as_array().size());
    int duplicateRefs =
        static_cast<int>(snap.at("domainRefs").as_array().size());
    snap = AddCausalLink(
        snap, link("observes",
                   ref({{"source", "ontovela"}, {"type", "assertion"},
                        {"id", "a-late"}})));
    return object(
        {{"duplicateLinks", duplicateLinks},
         {"duplicateRefs", duplicateRefs},
         {"afterLateLink",
          static_cast<int>(snap.at("causalLinks").as_array().size())}});
}

Json scenarioKelivelaCancel(const Json&) {
    Json mapped = MapOntovelaEffect(object(
        {{"effectId", "effect-1"},
         {"stateKind", "inferred"},
         {"effectCertainty", "unknown"},
         {"evidenceRef", ref({{"source", "kelivela"}, {"type", "receipt"},
                              {"id", "rcpt-1"}})},
         {"cancelRequested", true},
         {"cleanupConfirmed", false}}));
    bool reportedStopped = mapped.contains("cleanupConfirmed") &&
                           pyTruthy(mapped.at("cleanupConfirmed"));
    return object({{"stateKind", mapped.at("stateKind")},
                   {"effectType", mapped.at("effectRef").at("type")},
                   {"reportedStopped", reportedStopped}});
}

Json scenarioCrossLanguageModel(const Json&) {
    Json first =
        object({{"runId", "run-1"}, {"rootRunId", "run-1"}, {"sessionId", "s-1"}});
    Json second =
        object({{"sessionId", "s-1"}, {"rootRunId", "run-1"}, {"runId", "run-1"}});
    bool canonicalSame = Validate(first).dump() == Validate(second).dump();
    bool projectionSame = Project(first) == Project(second);
    return object({{"canonicalStable", canonicalSame},
                   {"projectionStable", projectionSame},
                   {"nativeParityClaimed", false}});
}

Json scenarioSamplingUnknown(const Json&) {
    Json unsampled = DecodeObservation(object(
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"}}));
    Json sampled = DecodeObservation(object(
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}}));
    Json retry = AuthorizeRetry(object({{"effectCertainty", "unknown"}}));
    bool valid = unsampled.at("traceId").as_string() ==
                 "0123456789abcdef0123456789abcdef";
    return object({{"unsampledTraceValid", valid},
                   {"sampled", array({unsampled.at("sampled"),
                                      sampled.at("sampled")})},
                   {"unknownRetryAllow", retry.at("allowRetry")}});
}

Json scenarioOtlpPayload(const Json&) {
    return object({{"status", "not-run-in-core-model"},
                   {"requires", "adapter lifecycle OTLP collector harness"}});
}

Json scenarioMissingContext(const Json&) {
    std::string observation =
        errorCode([] { DecodeObservation(Json::object()); });
    std::string worker = errorCode([] {
        DecodeWorker(Json(
            "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"));
    });
    return object({{"observation", observation}, {"worker", worker}});
}

Json scenarioIdentitySeparation(const Json&) {
    Json first = MapEidovelaContext(
        object({{"issuer", "https://idp-a.example"},
                {"namespace", "ns-a"},
                {"subjectRef", object({{"id", "agent-1"}})}}),
        Json("v3"));
    Json second = MapEidovelaContext(
        object({{"issuer", "https://idp-b.example"},
                {"namespace", "ns-b"},
                {"subjectRef", object({{"id", "agent-1"}})}}),
        Json("v3"));
    bool distinct = first.at("principalRef").at("id").as_string() !=
                    second.at("principalRef").at("id").as_string();
    return object({{"distinct", distinct},
                   {"issuers", array({first.at("issuer"), second.at("issuer")})}});
}

Json scenarioEpochChange(const Json&) {
    Json first = MapRef(
        Json("nomivela"), Json("registryAgent"),
        object({{"id", "agent-1"}, {"version", "epoch-1"}}));
    Json second = MapRef(
        Json("nomivela"), Json("registryAgent"),
        object({{"id", "agent-1"}, {"version", "epoch-2"}}));
    int distinct = refIdentity(first) != refIdentity(second) ? 1 : 0;
    Json snap = startRun(Json("run-1"));
    Json action = StartAction(snap, Json("action-1"));
    Json att1 = StartAttempt(action, Json("att-1"));
    Json again = StartAttempt(action, Json("att-1"));
    Json att2 = StartAttempt(again, Json("att-2"));
    return object(
        {{"distinctEpochRefs", distinct},
         {"attempts", array({att1.at("attemptId"), att2.at("attemptId")})}});
}

Json scenarioNomivelaEvidence(const Json&) {
    Json snap = startRun(Json("run-1"));
    Json one = MapNomivelaEvidence(
        object({{"source", "registry-a"}, {"correlationId", "c-1"}}));
    Json two = MapNomivelaEvidence(
        object({{"source", "registry-b"}, {"correlationId", "c-1"}}));
    snap = AddDomainRef(AddDomainRef(snap, one), two);
    int distinct = static_cast<int>(snap.at("domainRefs").as_array().size());
    snap = AddDomainRef(snap, one);
    int redelivery =
        static_cast<int>(snap.at("domainRefs").as_array().size()) - 1;
    return object({{"distinctFacts", distinct},
                   {"redeliveryCount", redelivery}});
}

Json scenarioEidovelaProfiles(const Json&) {
    Json v3 = MapEidovelaContext(
        object({{"issuer", "idp"},
                {"namespace", "ns-1"},
                {"subjectRef", object({{"id", "user-1"}})}}),
        Json("v3"));
    Json v2 = MapEidovelaContext(
        object({{"issuer", "idp"},
                {"subjectRef", object({{"id", "user-1"}})},
                {"tenant_id", "legacy"}}),
        Json("v2"));
    std::string rejected = errorCode([] {
        MapEidovelaContext(
            object({{"issuer", "idp"},
                    {"namespace", "ns-1"},
                    {"tenant_id", "legacy"},
                    {"subjectRef", object({{"id", "user-1"}})}}),
            Json("v3"));
    });
    return object({{"v3Namespace", v3.at("namespace")},
                   {"v2Namespace", v2.at("namespace")},
                   {"v2RawTenant", v2.at("rawTenantClaim")},
                   {"v3LegacyRejected", rejected}});
}

Json scenarioOntovelaTwinAgent(const Json&) {
    Json twin =
        MapRef(Json("ontovela"), Json("twin"), object({{"id", "agent-1"}}));
    Json agent = MapRef(Json("nomivela"), Json("registryAgent"),
                        object({{"id", "agent-1"}}));
    bool distinct = refIdentity(twin) != refIdentity(agent);
    std::string observed = errorCode([] {
        MapOntovelaAssertion(object(
            {{"id", "assert-1"},
             {"source", "unverified"},
             {"stateKind", "observed"},
             {"sourceVerified", false},
             {"sourceClass", "independent-observer"},
             {"evidenceRef", ref({{"source", "kelivela"},
                                  {"type", "receipt"},
                                  {"id", "r-1"}})}}));
    });
    return object(
        {{"refsDistinct", distinct}, {"unauthorizedObserved", observed}});
}

Json scenarioBitemporalVersions(const Json&) {
    Json snap = startRun(Json("run-1"));
    Json one = ref({{"source", "aegivela"},
                    {"type", "policyDecision"},
                    {"id", "dec-1"},
                    {"version", "1"}});
    Json two = ref({{"source", "aegivela"},
                    {"type", "policyDecision"},
                    {"id", "dec-1"},
                    {"version", "2"}});
    snap = AddDomainRef(AddDomainRef(snap, one), two);
    std::vector<std::string> versions;
    for (const auto& item : snap.at("domainRefs").as_array()) {
        versions.push_back(item.at("version").as_string());
    }
    return object(
        {{"distinctVersions",
          static_cast<int>(snap.at("domainRefs").as_array().size())},
         {"versions", stringArray(versions)}});
}

Json scenarioApprovalStateChange(const Json&) {
    Json snap = startRun(Json("run-1"));
    snap = AddCausalLink(
        snap, link("approved-by",
                   ref({{"source", "symbivela"}, {"type", "approval"},
                        {"id", "appr-1"}})));
    Json stale = MapOntovelaAssertion(object(
        {{"id", "assert-1"},
         {"source", "sensor"},
         {"stateKind", "observed"},
         {"basisStatus", "stale"},
         {"sourceVerified", true},
         {"sourceClass", "independent-observer"},
         {"evidenceRef", ref({{"source", "kelivela"},
                              {"type", "receipt"},
                              {"id", "r-1"}})}}));
    snap = AddCausalLink(
        snap, link("evaluated-by",
                   ref({{"source", "aegivela"},
                        {"type", "policyEvaluation"},
                        {"id", "eval-2"}})));
    std::vector<std::string> linkTypes;
    for (const auto& item : snap.at("causalLinks").as_array()) {
        linkTypes.push_back(item.at("type").as_string());
    }
    return object({{"basisStatus", stale.at("basisStatus")},
                   {"linkTypes", stringArray(linkTypes)}});
}

Json scenarioStateKindEffect(const Json&) {
    Json mapped = MapOntovelaEffect(object(
        {{"effectId", "effect-1"},
         {"stateKind", "simulated"},
         {"evidenceRef", ref({{"source", "kelivela"},
                              {"type", "receipt"},
                              {"id", "r-1"}})}}));
    Json retry = AuthorizeRetry(object({{"effectCertainty", "unknown"}}));
    return object({{"stateKind", mapped.at("stateKind")},
                   {"effectType", mapped.at("effectRef").at("type")},
                   {"unknownRetryAllow", retry.at("allowRetry")}});
}

Json scenarioWorldIngest(const Json&) {
    Json mapped = MapOntovelaEffect(object(
        {{"effectId", "effect-1"},
         {"stateKind", "reported"},
         {"evidenceRef", ref({{"source", "kelivela"},
                              {"type", "receipt"},
                              {"id", "r-1"}})}}));
    Json snap = startRun(Json("run-1"));
    snap = AddDomainRef(snap, mapped.at("effectRef"));
    snap = AddDomainRef(snap, mapped.at("effectRef"));
    int effects = static_cast<int>(snap.at("domainRefs").as_array().size());
    snap = AddDomainRef(
        snap, ref({{"source", "ontovela"},
                   {"type", "assertion"},
                   {"id", "effect:effect-1"}}));
    snap = AddDomainRef(
        snap, ref({{"source", "ontovela"},
                   {"type", "assertion"},
                   {"id", "effect:effect-1:alt"}}));
    int assertionCount =
        static_cast<int>(snap.at("domainRefs").as_array().size()) - effects;
    return object({{"sameEffectCount", effects},
                   {"assertionCount", assertionCount}});
}

Json scenarioTraceVsWorld(const Json&) {
    Json decoded = DecodeObservation(object(
        {{"traceparent",
          "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"}}));
    Json envelope = MapHarmovelaEnvelope(object(
        {{"id", "env-1"},
         {"source", "symbivela"},
         {"causation_id", "env-0"},
         {"correlation_id", "corr-1"}}));
    int traceLinks = decoded.contains("causalLinks")
                         ? static_cast<int>(
                               decoded.at("causalLinks").as_array().size())
                         : 0;
    const Json& links = envelope.at("causalLinks");
    return object(
        {{"traceLinks", traceLinks},
         {"causationLinks", static_cast<int>(links.as_array().size())},
         {"causationType", links.as_array()[0].at("type")}});
}

}  // namespace c05::cor
