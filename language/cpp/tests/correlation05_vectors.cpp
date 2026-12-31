#include "correlation05_support.hpp"

#include <set>
#include <stdexcept>

namespace c05 {
namespace {

using namespace praxo::correlation;

[[noreturn]] void invalidInput() {
    throw CorrelationError(kErrorInvalid, "vector input must be an object");
}

Json responseOk(const Json& result) {
    return object({{"ok", true}, {"result", result}});
}

Json responseError(const std::string& code) {
    return object({{"ok", false}, {"code", code}});
}

std::optional<Json> fieldOrNull(const Json& data, const char* key) {
    return optField(data, key);
}

Json executeCase(const Json& item) {
    const std::string op = item.at("op").as_string();
    const Json& data = item.at("input");
    try {
        if (op == "validate_traceparent" || op == "validate_tracestate") {
            if (op == "validate_traceparent") {
                return responseOk(ValidateTraceparent(data));
            }
            return responseOk(ValidateTracestate(data));
        }
        if (op == "format_traceparent") {
            if (!data.is_object()) invalidInput();
            return responseOk(FormatTraceparent(
                data.contains("trace_id") ? data.at("trace_id") : Json(nullptr),
                data.contains("span_id") ? data.at("span_id") : Json(nullptr),
                fieldOrNull(data, "flags")));
        }
        if (op == "encode_observation") {
            if (!data.is_object()) invalidInput();
            return responseOk(EncodeObservation(
                fieldOrNull(data, "trace_id"), fieldOrNull(data, "span_id"),
                fieldOrNull(data, "flags"), fieldOrNull(data, "tracestate"),
                fieldOrNull(data, "traceparent")));
        }
        if (op == "decode_observation") {
            return responseOk(DecodeObservation(data));
        }
        if (op == "encode_envelope" || op == "encode_worker" ||
            op == "encode_mcp_meta" || op == "adopt_worker_context" ||
            op == "adopt_mcp_context") {
            if (!data.is_object()) invalidInput();
        }
        if (op == "encode_envelope") {
            return responseOk(
                EncodeEnvelope(data.contains("snapshot") ? data.at("snapshot")
                                                         : Json(nullptr)));
        }
        if (op == "decode_envelope") return responseOk(DecodeEnvelope(data));
        if (op == "encode_worker") {
            return responseOk(Json(EncodeWorker(
                data.contains("snapshot") ? data.at("snapshot")
                                          : Json(nullptr))));
        }
        if (op == "decode_worker") {
            return responseOk(DecodeWorker(
                data.contains("payload") ? data.at("payload") : Json(nullptr)));
        }
        if (op == "encode_mcp_meta") {
            return responseOk(
                EncodeMcpMeta(data.contains("snapshot") ? data.at("snapshot")
                                                        : Json(nullptr)));
        }
        if (op == "decode_mcp_meta") return responseOk(DecodeMcpMeta(data));
        if (op == "adopt_worker_context") {
            return responseOk(AdoptWorkerContext(
                data.contains("payload") ? data.at("payload") : Json(nullptr),
                data.contains("local_run_id") ? data.at("local_run_id")
                                              : Json(nullptr),
                fieldOrNull(data, "session_id"),
                fieldOrNull(data, "host_scope_ref")));
        }
        if (op == "adopt_mcp_context") {
            return responseOk(AdoptMcpContext(
                data.contains("meta") ? data.at("meta") : Json(nullptr),
                data.contains("local_run_id") ? data.at("local_run_id")
                                              : Json(nullptr),
                fieldOrNull(data, "session_id"),
                fieldOrNull(data, "host_scope_ref")));
        }
        static const std::set<std::string> mappingOps = {
            "map_ref", "map_nomivela_evidence", "map_eidovela_context",
            "map_symbivela_record", "map_rheovela_record",
            "map_aegivela_record", "map_harmovela_envelope",
            "map_ontovela_assertion", "map_ontovela_effect",
            "map_kelivela_record"};
        if (mappingOps.count(op)) {
            if (!data.is_object()) invalidInput();
            if (op == "map_ref") {
                return responseOk(MapRef(
                    data.contains("product") ? data.at("product") : Json(nullptr),
                    data.contains("kind") ? data.at("kind") : Json(nullptr),
                    data.contains("record") ? data.at("record") : Json(nullptr),
                    boolField(data, "trusted")));
            }
            if (op == "map_nomivela_evidence") {
                return responseOk(MapNomivelaEvidence(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_eidovela_context") {
                return responseOk(MapEidovelaContext(
                    data.contains("record") ? data.at("record") : Json(nullptr),
                    data.contains("profile") ? data.at("profile") : Json(nullptr)));
            }
            if (op == "map_symbivela_record") {
                return responseOk(MapSymbivelaRecord(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_rheovela_record") {
                return responseOk(MapRheovelaRecord(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_aegivela_record") {
                return responseOk(MapAegivelaRecord(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_harmovela_envelope") {
                return responseOk(MapHarmovelaEnvelope(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_ontovela_assertion") {
                return responseOk(MapOntovelaAssertion(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            if (op == "map_ontovela_effect") {
                return responseOk(MapOntovelaEffect(
                    data.contains("record") ? data.at("record") : Json(nullptr)));
            }
            return responseOk(MapKelivelaRecord(
                data.contains("record") ? data.at("record") : Json(nullptr)));
        }
        if (!data.is_object()) invalidInput();
        if (op == "validate") {
            return responseOk(Validate(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                boolField(data, "untrusted")));
        }
        if (op == "start_run") {
            return responseOk(StartRun(
                fieldOrNull(data, "parent"),
                data.contains("run_id") ? data.at("run_id") : Json(nullptr),
                fieldOrNull(data, "session_id"),
                fieldOrNull(data, "host")));
        }
        if (op == "start_action") {
            return responseOk(StartAction(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                data.contains("action_id") ? data.at("action_id")
                                           : Json(nullptr)));
        }
        if (op == "start_attempt") {
            return responseOk(StartAttempt(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                data.contains("attempt_id") ? data.at("attempt_id")
                                            : Json(nullptr)));
        }
        if (op == "authorize_retry") return responseOk(AuthorizeRetry(data));
        if (op == "resume_run") {
            return responseOk(ResumeRun(
                data.contains("previous") ? data.at("previous") : Json(nullptr),
                data.contains("new_run_id") ? data.at("new_run_id")
                                            : Json(nullptr),
                fieldOrNull(data, "checkpoint_ref"),
                fieldOrNull(data, "relation"),
                fieldOrNull(data, "host_scope_ref")));
        }
        if (op == "add_causal_link") {
            return responseOk(AddCausalLink(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                data.contains("link") ? data.at("link") : Json(nullptr),
                boolField(data, "untrusted")));
        }
        if (op == "add_domain_ref") {
            return responseOk(AddDomainRef(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                data.contains("ref") ? data.at("ref") : Json(nullptr),
                boolField(data, "untrusted")));
        }
        if (op == "resolve_context") {
            return responseOk(ResolveContext(
                fieldOrNull(data, "explicit"), fieldOrNull(data, "ambient"),
                boolField(data, "untrusted_explicit")));
        }
        if (op == "project") {
            return responseOk(Project(
                data.contains("snapshot") ? data.at("snapshot") : Json(nullptr),
                boolField(data, "include_scope_ref"),
                boolField(data, "include_domain_refs")));
        }
        throw std::runtime_error("unknown vector op: " + op);
    } catch (const CorrelationError& error) {
        return responseError(error.code());
    }
}

int runFixture(const Json& fixture, const std::string& name) {
    if (!fixture.is_object() || !fixture.contains("specVersion") ||
        !fixture.at("specVersion").is_string() ||
        fixture.at("specVersion").as_string() != kSpecVersion) {
        throw std::runtime_error(name + ": specVersion mismatch");
    }
    const Json& cases = fixture.at("cases");
    if (!cases.is_array() || cases.as_array().empty()) {
        throw std::runtime_error(name + ": cases must not be empty");
    }
    std::set<std::string> seen;
    int count = 0;
    for (const auto& item : cases.as_array()) {
        if (!item.is_object() || !item.contains("id") ||
            !item.at("id").is_string()) {
            throw std::runtime_error(name + ": case missing id");
        }
        const std::string id = item.at("id").as_string();
        if (!seen.insert(id).second) {
            throw std::runtime_error(name + ": duplicate case id " + id);
        }
        const Json& expected = item.at("expect");
        if (!expected.is_object() || !expected.contains("ok") ||
            !expected.at("ok").is_bool()) {
            throw std::runtime_error(name + ": case " + id + " bad expect.ok");
        }
        Json actual = executeCase(item);
        if (!(actual == expected)) {
            throw std::runtime_error(name + ": case " + id + " expected " +
                                     expected.dump() + ", got " + actual.dump());
        }
        ++count;
    }
    return count;
}

}  // namespace

void runVectorSuite() {
    const auto dir = specRoot() / "contract-0.5.0";
    int total = 0;
    for (const char* name : {"correlation.json", "propagation.json",
                             "mapping.json"}) {
        Json fixture = Json::parse(readFile(dir / name));
        total += runFixture(fixture, name);
    }
    check(total == 56, "expected 56 correlation vectors, got " +
                           std::to_string(total));
    std::cout << "correlation05 vectors=" << total << std::endl;
}

}  // namespace c05
