#include "correlation_internal.hpp"

#include <map>
#include <optional>
#include <string>

namespace praxo::correlation {
namespace {

using namespace detail;

Json requireRecord(const Json& value, const std::string& label) {
    if (!value.is_object()) failInvalid(label + " must be an object");
    return value;
}

bool requireBoolField(const Json& record, const std::string& key) {
    if (!record.contains(key) || !record.at(key).is_bool()) {
        failInvalid(key + " must be boolean");
    }
    return record.at(key).as_bool();
}

Json requireIntField(const Json& record, const std::string& key,
                     double minimum = 1) {
    if (!record.contains(key) || !isExactInt(record.at(key)) ||
        record.at(key).as_number() < minimum) {
        failInvalid(key + " must be an integer >= " +
                    std::to_string(static_cast<long long>(minimum)));
    }
    return record.at(key);
}

Json buildRef(const Json& product, const Json& kind, const Json& record,
              bool trusted) {
    const std::string& productName = product.as_string();
    static const std::map<std::string, std::map<std::string, std::string>>
        productTypes = {
            {"nomivela", {{"registryAgent", "registryAgent"},
                          {"namespace", "namespace"},
                          {"instance", "instance"},
                          {"evidence", "external"}}},
            {"eidovela", {{"verifiedContext", "principal"}}},
            {"symbivela", {{"approval", "approval"},
                           {"humanDecision", "humanDecision"}}},
            {"rheovela", {{"process", "process"}, {"event", "event"}}},
            {"aegivela", {{"policyEvaluation", "policyEvaluation"},
                          {"policyDecision", "policyDecision"},
                          {"approval", "approval"},
                          {"grant", "grant"},
                          {"evidence", "external"}}},
            {"harmovela", {{"envelope", "correlation"}, {"event", "event"}}},
            {"kelivela", {{"sandbox", "sandbox"},
                          {"operation", "operation"}}},
            {"ontovela", {{"twin", "twin"},
                          {"assertion", "assertion"},
                          {"snapshot", "snapshot"},
                          {"effect", "effect"},
                          {"receipt", "receipt"}}},
        };
    auto productIt = productTypes.find(productName);
    if (productIt == productTypes.end()) {
        failInvalid("unknown product: " + productName);
    }
    if (!kind.is_string()) failInvalid("unknown " + productName +
                                       " mapping kind");
    auto kindIt = productIt->second.find(kind.as_string());
    if (kindIt == productIt->second.end()) {
        failInvalid("unknown " + productName + " mapping kind: " +
                    kind.as_string());
    }
    const std::string& coreType = kindIt->second;
    if (!record.is_object()) failInvalid("product record must be an object");
    Json ref = Json::object();
    ref["source"] = product;
    ref["type"] = coreType;
    ref["id"] = validateTextField(record, "id");
    if (record.contains("version")) {
        ref["version"] = validateTextField(record, "version");
    }
    if (record.contains("verified") && !record.at("verified").is_bool()) {
        failInvalid("verified must be boolean");
    }
    ref["verified"] = trusted && record.contains("verified") &&
                      record.at("verified").as_bool();
    return validateRefImpl(ref, expectedSingle(coreType.c_str()), !trusted);
}

Json validateObserved(const Json& record, const std::string& label) {
    Json sourceVerified = record.contains("sourceVerified")
                              ? record.at("sourceVerified")
                              : (record.contains("source_verified")
                                     ? record.at("source_verified")
                                     : Json(nullptr));
    if (!sourceVerified.is_bool() || !sourceVerified.as_bool()) {
        failInvalid(label + ": observed state requires sourceVerified");
    }
    Json sourceClass = record.contains("sourceClass")
                           ? record.at("sourceClass")
                           : (record.contains("source_class")
                                  ? record.at("source_class")
                                  : Json(nullptr));
    if (!sourceClass.is_string() ||
        sourceClass.as_string() != "independent-observer") {
        failInvalid(label + ": observed state requires independent-observer");
    }
    Json evidence = record.contains("evidenceRef")
                        ? record.at("evidenceRef")
                        : (record.contains("evidence_ref")
                               ? record.at("evidence_ref")
                               : Json(nullptr));
    if (!evidence.is_object() || evidence.as_object().empty()) {
        failInvalid(label + ": observed state requires evidenceRef");
    }
    validateRefImpl(evidence, std::nullopt, false);
    return Json(nullptr);
}

Json validateEidovelaInstance(const Json& value) {
    Json instance = requireRecord(value, "EIDOVELA instance");
    Json result = Json::object();
    for (const char* key : {"instanceId", "agentId"}) {
        result[key] = validateTextField(instance, key,
                                        std::string("EIDOVELA instance ") + key);
    }
    result["state"] = validateTextField(instance, "state",
                                        "EIDOVELA instance state");
    if (!isStringIn(result.at("state"), {"pending", "active", "quarantined",
                                         "terminated", "expired"})) {
        failInvalid("EIDOVELA instance state not in frozen enum");
    }
    result["generation"] = requireIntField(instance, "generation");
    result["tokenable"] = requireBoolField(instance, "tokenable");
    for (const char* key : {"namespace", "workloadRegistrationId", "workloadId",
                            "artifactDigest", "attestationRef", "leaseExpiresAt"}) {
        if (instance.contains(key)) {
            result[key] = validateTextField(
                instance, key, std::string("EIDOVELA instance ") + key);
        }
    }
    return result;
}

}  // namespace

Json MapRef(const Json& product, const Json& kind, const Json& record,
            bool trusted) {
    using namespace detail;
    if (!product.is_string()) failInvalid("unknown product");
    if (!record.is_object()) failInvalid("product record must be an object");
    return buildRef(product, kind, record, trusted);
}

Json MapNomivelaEvidence(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "NOMIVELA evidence");
    std::string source = validateTextField(record, "source", "evidence source");
    std::string correlationId =
        validateTextField(record, "correlationId", "evidence correlationId");
    Json evidenceId = Json(nullptr);
    if (record.contains("id") && pyTruthy(record.at("id"))) {
        evidenceId = record.at("id");
    } else {
        evidenceId = source + ":" + correlationId;
    }
    if (!evidenceId.is_string()) {
        failInvalid("NOMIVELA evidence id must be a string");
    }
    Json payload = Json::object();
    payload["id"] = evidenceId;
    if (record.contains("version")) payload["version"] = record.at("version");
    return buildRef(Json("nomivela"), Json("evidence"), payload, false);
}

Json MapEidovelaContext(const Json& recordValue, const Json& profileValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "EIDOVELA verified context");
    if (!isStringIn(profileValue, {"v2", "v3"})) {
        failInvalid("EIDOVELA profile must be v2 or v3");
    }
    std::string profile = profileValue.as_string();
    std::string issuer = validateTextField(record, "issuer", "EIDOVELA issuer");
    Json identityType = record.contains("identityType")
                            ? record.at("identityType")
                            : Json("");
    if (!isStringIn(identityType, {"interactive", "autonomous",
                                   "digitalEmployee", ""})) {
        failInvalid("EIDOVELA identityType not in frozen enum");
    }
    Json subject = record.contains("subjectRef") ? record.at("subjectRef")
                                                 : Json(nullptr);
    std::optional<std::string> subjectId;
    if (subject.is_object()) {
        subjectId = validateTextField(subject, "id", "EIDOVELA subjectRef.id");
    } else if (subject.is_string()) {
        subjectId = validateTextField(record, "subjectRef",
                                      "EIDOVELA subjectRef");
    } else if (!subject.is_null()) {
        failInvalid("EIDOVELA subjectRef must be a string or object");
    }
    std::optional<std::string> namespaceValue;
    if (profile == "v3") {
        if (record.contains("tenant_id")) {
            failInvalid("EIDOVELA v3 uses namespace, not legacy tenant_id");
        }
        namespaceValue = validateTextField(record, "namespace",
                                           "EIDOVELA v3 namespace");
    }
    if (!subjectId.has_value()) {
        if (profile != "v3" || identityType.as_string() != "autonomous" ||
            !record.contains("agentId") || !record.at("agentId").is_string()) {
            failInvalid(
                "EIDOVELA verified context requires subjectRef unless autonomous v3");
        }
    }
    Json result = Json::object();
    result["profile"] = profile;
    result["issuer"] = issuer;
    result["namespace"] = namespaceValue.has_value()
                              ? Json(*namespaceValue)
                              : Json(nullptr);
    if (subjectId.has_value()) {
        std::string composite = issuer + ":" +
                                (namespaceValue.has_value() ? *namespaceValue
                                                            : "-") +
                                ":" + *subjectId;
        Json payload = Json::object();
        payload["id"] = composite;
        payload["version"] = profile;
        payload["verified"] = record.contains("verified")
                                  ? record.at("verified")
                                  : Json(false);
        result["principalRef"] = buildRef(Json("eidovela"),
                                          Json("verifiedContext"), payload,
                                          false);
    }
    for (const char* key : {"agentRef", "agentId", "registryClass",
                            "authorityRootRef", "sponsorRef"}) {
        if (record.contains(key)) {
            result[key] = validateTextField(
                record, key, std::string("EIDOVELA ") + key);
        }
    }
    if (record.contains("agentClass")) {
        std::string text =
            validateTextField(record, "agentClass", "EIDOVELA agentClass");
        if (text != "twin" && text != "service" && text != "ephemeral") {
            failInvalid("EIDOVELA agentClass not in frozen enum");
        }
        result["agentClass"] = text;
    }
    if (record.contains("identityType")) {
        result["identityType"] = identityType;
        if (identityType.as_string() == "autonomous" &&
            record.contains("subjectRef")) {
            failInvalid("EIDOVELA autonomous identity must not carry subjectRef");
        }
    }
    if (record.contains("agentState")) {
        std::string text =
            validateTextField(record, "agentState", "EIDOVELA agentState");
        if (!isStringIn(Json(text), {"draft", "registered", "approved",
                                     "active", "suspended", "retired"})) {
            failInvalid("EIDOVELA agentState not in frozen enum");
        }
        result["agentState"] = text;
    }
    if (record.contains("identityState")) {
        std::string text = validateTextField(record, "identityState",
                                             "EIDOVELA identityState");
        if (!isStringIn(Json(text), {"allocated", "bound", "active",
                                     "suspended", "revoked"})) {
            failInvalid("EIDOVELA identityState not in frozen enum");
        }
        result["identityState"] = text;
    }
    for (const char* key : {"agentEpoch", "identityEpoch"}) {
        if (record.contains(key)) result[key] = requireIntField(record, key);
    }
    if (record.contains("tokenable")) {
        result["tokenable"] = requireBoolField(record, "tokenable");
    }
    if (record.contains("instance")) {
        result["instance"] = validateEidovelaInstance(record.at("instance"));
    }
    if (profile == "v2" && record.contains("tenant_id")) {
        Json raw = record.at("tenant_id");
        if (!raw.is_string() || pyStrip(raw.as_string()).empty()) {
            failInvalid("EIDOVELA raw tenant_id invalid");
        }
        result["rawTenantClaim"] = raw;
    }
    return result;
}

Json MapOntovelaAssertion(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "ONTOVELA StateAssertion");
    if (!record.contains("id") || !record.at("id").is_string()) {
        failInvalid("ONTOVELA id required");
    }
    std::string assertionId = validateTextField(record, "id");
    validateTextField(record, "source");
    std::string kindKey;
    Json stateKind = snakeCamel(record, "state_kind", "stateKind", kindKey);
    if (!stateKind.is_string()) failInvalid("ONTOVELA stateKind required");
    stateKind = validateTextField(record, kindKey);
    if (!isStringIn(stateKind, {"observed", "reported", "derived", "inferred",
                                "predicted", "simulated"})) {
        failInvalid("ONTOVELA stateKind not in frozen enum");
    }
    std::string basisKey;
    Json basisStatus = snakeCamel(record, "basis_status", "basisStatus",
                                  basisKey);
    if (basisStatus.is_null()) basisStatus = Json("ready");
    if (!isStringIn(basisStatus, {"ready", "stale", "unknown", "conflicted"})) {
        failInvalid("ONTOVELA basisStatus not in frozen enum");
    }
    if (basisStatus.as_string() == "ready" &&
        !isStringIn(stateKind, {"observed", "reported", "derived"})) {
        failInvalid(
            "ONTOVELA ready basis requires observed, reported or derived state");
    }
    if (stateKind.as_string() == "observed") {
        validateObserved(record, "ONTOVELA assertion");
    }
    Json payload = Json::object();
    payload["id"] = assertionId;
    Json result = Json::object();
    result["assertionRef"] =
        buildRef(Json("ontovela"), Json("assertion"), payload, false);
    result["stateKind"] = stateKind;
    result["basisStatus"] = basisStatus;
    std::string evidenceKey;
    Json evidence = snakeCamel(record, "evidence_ref", "evidenceRef",
                               evidenceKey);
    if (!evidence.is_null()) {
        result["evidenceRef"] = validateRefImpl(evidence, std::nullopt, true);
    }
    const char* times[][3] = {{"event_time", "eventTime", "eventTime"},
                              {"system_time", "systemTime", "systemTime"},
                              {"as_of", "asOf", "asOf"},
                              {"as_known", "asKnown", "asKnown"}};
    for (const auto& spec : times) {
        std::string key;
        Json value = snakeCamel(record, spec[0], spec[1], key);
        if (!value.is_null()) {
            if (!value.is_string()) {
                failInvalid(std::string("ONTOVELA ") + spec[2] +
                            " must be string");
            }
            result[spec[2]] = value;
        }
    }
    return result;
}

Json MapOntovelaEffect(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "ONTOVELA effect");
    Json effectId = record.contains("effectId")
                        ? record.at("effectId")
                        : (record.contains("effect_id") ? record.at("effect_id")
                                                        : Json(nullptr));
    if (!effectId.is_string()) failInvalid("ONTOVELA effectId must be string");
    std::string effectKey = record.contains("effectId") ? "effectId"
                                                        : "effect_id";
    std::string effectIdText = validateTextField(record, effectKey);
    std::string kindKey;
    Json stateKind = snakeCamel(record, "state_kind", "stateKind", kindKey);
    if (!stateKind.is_string()) {
        failInvalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum");
    }
    stateKind = validateTextField(record, kindKey);
    if (!isStringIn(stateKind, {"observed", "reported", "derived", "inferred",
                                "predicted", "simulated"})) {
        failInvalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum");
    }
    if (stateKind.as_string() == "observed") {
        validateObserved(record, "ONTOVELA effect");
    }
    std::string evidenceKey;
    Json evidence = snakeCamel(record, "evidence_ref", "evidenceRef",
                               evidenceKey);
    if (!evidence.is_object()) {
        failInvalid("ONTOVELA effect requires evidenceRef");
    }
    Json effectPayload = Json::object();
    effectPayload["id"] = effectIdText;
    Json effectRef = buildRef(Json("ontovela"), Json("effect"), effectPayload,
                              false);
    Json assertionRaw = Json(nullptr);
    if (record.contains("assertionId") && pyTruthy(record.at("assertionId"))) {
        assertionRaw = record.at("assertionId");
    } else if (record.contains("assertion_id") &&
               pyTruthy(record.at("assertion_id"))) {
        assertionRaw = record.at("assertion_id");
    } else {
        assertionRaw = "effect:" + effectIdText;
    }
    if (!assertionRaw.is_string()) {
        failInvalid("ONTOVELA assertionId must be a string");
    }
    Json assertionPayload = Json::object();
    assertionPayload["id"] = assertionRaw;
    Json assertionRef = buildRef(Json("ontovela"), Json("assertion"),
                                 assertionPayload, false);
    Json result = Json::object();
    result["effectRef"] = effectRef;
    result["assertionRef"] = assertionRef;
    result["stateKind"] = stateKind;
    result["evidenceRef"] = validateRefImpl(record.at(evidenceKey),
                                            std::nullopt, true);
    const char* times[][3] = {{"event_time", "eventTime", "eventTime"},
                              {"system_time", "systemTime", "systemTime"}};
    for (const auto& spec : times) {
        std::string key;
        Json value = snakeCamel(record, spec[0], spec[1], key);
        if (!value.is_null()) {
            if (!value.is_string()) {
                failInvalid(std::string("ONTOVELA ") + spec[2] +
                            " must be string");
            }
            result[spec[2]] = value;
        }
    }
    return result;
}

}  // namespace praxo::correlation
