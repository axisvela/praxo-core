#include "correlation_internal.hpp"

#include <initializer_list>
#include <string>
#include <vector>

namespace praxo::correlation {
namespace {

using namespace detail;

Json requireRecord(const Json& value, const std::string& label) {
    if (!value.is_object()) failInvalid(label + " must be an object");
    return value;
}

Json orField(const Json& record, std::initializer_list<const char*> keys) {
    std::vector<const char*> list(keys);
    for (std::size_t i = 0; i < list.size(); ++i) {
        Json value = record.contains(list[i]) ? record.at(list[i])
                                              : Json(nullptr);
        if (i + 1 == list.size() || pyTruthy(value)) return value;
    }
    return Json(nullptr);
}

bool pyEqualsZero(const Json& value) {
    return pyEquals(value, Json(0));
}

Json buildRefForRecords(const Json& product, const Json& kind,
                        const Json& record, bool trusted) {
    (void)trusted;
    return MapRef(product, kind, record, false);
}

}  // namespace

Json MapSymbivelaRecord(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "SYMBIVELA record");
    Json kind = record.contains("kind") ? record.at("kind") : Json(nullptr);
    Json sourceSystem = record.contains("source_system")
                            ? record.at("source_system")
                            : Json(nullptr);
    if (!sourceSystem.is_null() &&
        !isStringIn(sourceSystem, {"aegivela", "symbivela"})) {
        failInvalid("unknown SYMBIVELA source_system");
    }
    if (kind.is_string() && kind.as_string() == "approval") {
        std::string source = pyTruthy(sourceSystem)
                                 ? sourceSystem.as_string()
                                 : "symbivela";
        Json identifier;
        if (record.contains("approval_id") && pyTruthy(record.at("approval_id"))) {
            identifier = record.at("approval_id");
        } else {
            identifier = record.contains("id") ? record.at("id") : Json(nullptr);
        }
        if (source == "aegivela") {
            if (record.contains("source_ref") &&
                pyTruthy(record.at("source_ref"))) {
                identifier = record.at("source_ref");
            }
        } else if (record.contains("source_ref") &&
                   !record.at("source_ref").is_null()) {
            identifier = validateTextField(record, "source_ref",
                                           "SYMBIVELA source_ref");
        }
        Json payload = Json::object();
        payload["id"] = identifier;
        if (record.contains("version")) payload["version"] = record.at("version");
        return buildRefForRecords(Json(source), Json("approval"), payload, false);
    }
    if (kind.is_string() && kind.as_string() == "humanDecision") {
        Json identifier;
        if (record.contains("decision_id") &&
            pyTruthy(record.at("decision_id"))) {
            identifier = record.at("decision_id");
        } else {
            identifier = record.contains("id") ? record.at("id") : Json(nullptr);
        }
        Json payload = Json::object();
        payload["id"] = identifier;
        if (record.contains("version")) payload["version"] = record.at("version");
        Json ref = buildRefForRecords(Json("symbivela"), Json("humanDecision"),
                                      payload, false);
        if (record.contains("context_digest")) {
            Json result = Json::object();
            result["ref"] = ref;
            result["contextDigest"] =
                validateTextField(record, "context_digest",
                                  "SYMBIVELA context_digest");
            return result;
        }
        return ref;
    }
    failInvalid("unknown SYMBIVELA mapping kind");
}

Json MapRheovelaRecord(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "RHEOVELA record");
    Json kind = record.contains("kind") ? record.at("kind") : Json(nullptr);
    if (isStringIn(kind, {"process", "workItem", "work_item"})) {
        Json identifier = orField(record, {"stream_id", "work_item_id", "id"});
        Json payload = Json::object();
        payload["id"] = identifier;
        Json ref = buildRefForRecords(Json("rheovela"), Json("process"), payload,
                                      false);
        if (record.contains("wal_time")) {
            failInvalid("RHEOVELA wall_time typo");
        }
        Json lamport = record.contains("lamport")
                           ? record.at("lamport")
                           : (record.contains("lamport_clock")
                                  ? record.at("lamport_clock")
                                  : Json(nullptr));
        if (!lamport.is_null() && !isNonNegativeInt(lamport)) {
            failInvalid("RHEOVELA lamport must be a non-negative integer");
        }
        if (record.contains("lease") && !record.at("lease").is_null()) {
            Json lease = requireRecord(record.at("lease"), "RHEOVELA lease");
            for (const char* key : {"token", "fencingToken", "fencing_token"}) {
                if (lease.contains(key) && !lease.at(key).is_string()) {
                    failInvalid(std::string("RHEOVELA lease ") + key +
                                " must be string");
                }
            }
        }
        Json result = Json::object();
        result["ref"] = ref;
        result["orderingAuthority"] = "rheovela";
        std::string kindText = kind.as_string();
        if (kindText == "workItem" || kindText == "work_item") {
            result["workItemId"] =
                record.contains("work_item_id")
                    ? Json(validateTextField(record, "work_item_id",
                                             "RHEOVELA work_item_id"))
                    : Json(validateTextField(record, "id", "RHEOVELA id"));
        }
        return result;
    }
    if (kind.is_string() && kind.as_string() == "event") {
        Json payload = Json::object();
        payload["id"] = validateTextField(record, "id");
        Json ref = buildRefForRecords(Json("rheovela"), Json("event"), payload,
                                      false);
        Json result = Json::object();
        result["ref"] = ref;
        result["orderingAuthority"] = "rheovela";
        if (record.contains("stream_id")) {
            result["streamId"] = validateTextField(record, "stream_id",
                                                   "RHEOVELA stream_id");
        }
        if (record.contains("lamport_clock") || record.contains("lamport")) {
            Json lamport = record.contains("lamport_clock")
                               ? record.at("lamport_clock")
                               : record.at("lamport");
            if (!isNonNegativeInt(lamport)) {
                failInvalid(
                    "RHEOVELA lamport_clock must be a non-negative integer");
            }
            result["lamportClock"] = lamport;
        }
        if (record.contains("wall_time")) {
            result["wallTime"] = validateTextField(record, "wall_time",
                                                   "RHEOVELA wall_time");
        }
        return result;
    }
    failInvalid("unknown RHEOVELA mapping kind");
}

Json MapAegivelaRecord(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "AEGIVELA record");
    std::string kind = validateTextField(record, "kind");
    if (!isStringIn(Json(kind), {"policyEvaluation", "policyDecision",
                                 "approval", "grant", "evidence"})) {
        failInvalid("unknown AEGIVELA mapping kind");
    }
    const char* pairs[][2] = {{"trace_id", "traceId"},
                              {"evaluation_id", "evaluationId"}};
    for (const auto& pair : pairs) {
        if (record.contains(pair[0]) && record.contains(pair[1]) &&
            !pyEquals(record.at(pair[0]), record.at(pair[1]))) {
            failInvalid(std::string("conflicting AEGIVELA ") + pair[0] + "/" +
                        pair[1]);
        }
    }
    if (record.contains("trace_id")) {
        validateTextField(record, "trace_id", "AEGIVELA trace_id");
    }
    if (record.contains("traceId")) {
        validateTextField(record, "traceId", "AEGIVELA traceId");
    }
    Json identifier;
    if (kind == "policyEvaluation") {
        identifier = orField(record,
                             {"evaluationId", "evaluation_id", "id"});
    } else {
        identifier = orField(record, {"decisionId", "id"});
    }
    Json payload = Json::object();
    payload["id"] = identifier;
    if (record.contains("version")) payload["version"] = record.at("version");
    Json result = Json::object();
    result["ref"] = buildRefForRecords(Json("aegivela"), Json(kind), payload,
                                       false);
    Json evaluationId =
        orField(record, {"policyEvaluationId", "evaluationId", "evaluation_id"});
    if (kind == "policyDecision" && !evaluationId.is_null()) {
        Json evalPayload = Json::object();
        evalPayload["id"] = evaluationId;
        result["evaluationRef"] = buildRefForRecords(
            Json("aegivela"), Json("policyEvaluation"), evalPayload, false);
    }
    return result;
}

Json MapHarmovelaEnvelope(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "Harmovela envelope");
    std::string envelopeId = validateTextField(record, "id");
    validateTextField(record, "source");
    Json eventPayload = Json::object();
    eventPayload["id"] = envelopeId;
    Json eventRef = buildRefForRecords(Json("harmovela"), Json("event"),
                                       eventPayload, false);
    Json result = Json::object();
    result["eventRef"] = eventRef;
    result["causalLinks"] = Json::array();
    if (record.contains("correlation_id")) {
        Json ref = Json::object();
        ref["source"] = "harmovela";
        ref["type"] = "correlation";
        ref["id"] = validateTextField(record, "correlation_id");
        ref["verified"] = false;
        result["correlationRef"] = ref;
    }
    if (record.contains("causation_id")) {
        Json target = Json::object();
        target["source"] = "harmovela";
        target["type"] = "event";
        target["id"] = validateTextField(record, "causation_id");
        target["verified"] = false;
        Json link = Json::object();
        link["type"] = "triggered-by";
        link["target"] = target;
        result["causalLinks"].push_back(link);
    }
    for (const char* key : {"target", "topic", "session_id", "conversation_id",
                            "task_id", "parent_task_id"}) {
        if (record.contains(key)) {
            result[key] = validateTextField(record, key,
                                            std::string("Harmovela ") + key);
        }
    }
    if (record.contains("delivery")) {
        Json delivery = requireRecord(record.at("delivery"),
                                      "Harmovela delivery");
        if (delivery.contains("mode") &&
            !isStringIn(delivery.at("mode"),
                        {"best_effort", "at_least_once", "replayable"})) {
            failInvalid("Harmovela delivery.mode not in frozen enum");
        }
        if (delivery.contains("sequence") &&
            !isNonNegativeInt(delivery.at("sequence"))) {
            failInvalid(
                "Harmovela delivery.sequence must be non-negative integer");
        }
        if (delivery.contains("cursor")) {
            validateTextField(delivery, "cursor", "Harmovela delivery.cursor");
        }
        if (delivery.contains("ack") && !delivery.at("ack").is_bool()) {
            failInvalid("Harmovela delivery.ack must be boolean");
        }
    }
    if (record.contains("source_trust")) {
        if (!isStringIn(record.at("source_trust"),
                        {"verified", "attested", "unverified", "signed"})) {
            failInvalid("Harmovela source_trust not in frozen enum");
        }
        result["sourceTrust"] = record.at("source_trust");
    }
    if (record.contains("evidence_chain")) {
        Json chain = record.at("evidence_chain");
        if (!chain.is_array()) {
            failInvalid("Harmovela evidence_chain must be array");
        }
        Json normalized = Json::array();
        for (const auto& rawItem : chain.as_array()) {
            Json item = requireRecord(rawItem, "Harmovela evidence_chain item");
            Json entry = Json::object();
            entry["source"] =
                validateTextField(item, "source", "Harmovela evidence source");
            entry["id"] =
                validateTextField(item, "id", "Harmovela evidence id");
            normalized.push_back(entry);
        }
        result["evidenceChain"] = normalized;
    }
    return result;
}

Json MapKelivelaRecord(const Json& recordValue) {
    using namespace detail;
    Json record = requireRecord(recordValue, "Kelivela record");
    Json kind = record.contains("kind") ? record.at("kind") : Json(nullptr);
    Json ref;
    if (kind.is_string() && kind.as_string() == "sandbox") {
        Json payload = Json::object();
        payload["id"] = validateTextField(record, "id");
        ref = buildRefForRecords(Json("kelivela"), Json("sandbox"), payload,
                                 false);
    } else if (kind.is_string() && kind.as_string() == "operation") {
        Json payload = Json::object();
        payload["id"] = validateTextField(record, "id");
        ref = buildRefForRecords(Json("kelivela"), Json("operation"), payload,
                                 false);
    } else {
        failInvalid("unknown Kelivela mapping kind");
    }
    Json result = Json::object();
    result["ref"] = ref;
    if (!kind.is_string() || kind.as_string() != "operation") return result;
    Json state = record.contains("state") ? record.at("state") : Json(nullptr);
    if (!state.is_null()) {
        if (!isStringIn(state,
                        {"queued", "running", "cancel_requested",
                         "outcome_unknown", "succeeded", "failed", "canceled"})) {
            failInvalid("Kelivela operation state not in frozen enum");
        }
        result["state"] = state;
    }
    Json stopEvidence = record.contains("stopEvidence")
                            ? record.at("stopEvidence")
                            : (record.contains("stop_evidence")
                                   ? record.at("stop_evidence")
                                   : Json(nullptr));
    if (!stopEvidence.is_null()) {
        if (!stopEvidence.is_string() || stopEvidence.as_string().empty()) {
            failInvalid("Kelivela stopEvidence must be non-empty string");
        }
        result["stopEvidence"] = stopEvidence;
    }
    Json effect = record.contains("effectCertainty")
                      ? record.at("effectCertainty")
                      : (record.contains("effect_certainty")
                             ? record.at("effect_certainty")
                             : Json(nullptr));
    if (!effect.is_null()) {
        if (!isStringIn(effect, {"not-started", "proven-no-effect",
                                 "committed", "unknown"})) {
            failInvalid("Kelivela effectCertainty not in frozen enum");
        }
        result["effectCertainty"] = effect;
    }
    if (!state.is_null() || !stopEvidence.is_null() || !effect.is_null()) {
        if (!result.contains("effectCertainty")) {
            std::string derived = "unknown";
            if (isStringIn(state, {"queued"}) ||
                (isStringIn(state, {"canceled"}) &&
                 isStringIn(stopEvidence, {"not_started"}))) {
                derived = "not-started";
            } else if (isStringIn(state, {"outcome_unknown"})) {
                derived = "unknown";
            } else if (isStringIn(state, {"succeeded"})) {
                Json exitCode = record.contains("exitCode")
                                    ? record.at("exitCode")
                                    : (record.contains("exit_code")
                                           ? record.at("exit_code")
                                           : Json(nullptr));
                if (pyEqualsZero(exitCode)) derived = "committed";
            }
            result["effectCertainty"] = derived;
        }
        if (isStringIn(state, {"outcome_unknown"})) {
            if (!isStringIn(result.at("effectCertainty"), {"unknown"})) {
                failInvalid(
                    "Kelivela outcome_unknown requires unknown effect certainty");
            }
            result["outcomeUnknown"] = true;
            result["retryAuthorized"] = false;
        }
        if (isStringIn(result.at("effectCertainty"), {"unknown"})) {
            result["retryAuthorized"] = false;
        }
    }
    return result;
}

}  // namespace praxo::correlation
