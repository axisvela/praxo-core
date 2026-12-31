#include "correlation05_cor_scenarios.hpp"

#include <map>
#include <set>
#include <stdexcept>

namespace c05 {

Json runCorScenario(const std::string& name, const Json& data) {
    using cor::Scenario;
    static const std::map<std::string, Scenario> table = {
        {"concurrent_runs", cor::scenarioConcurrentRuns},
        {"same_action", cor::scenarioSameAction},
        {"delegation_fan_in", cor::scenarioDelegationFanIn},
        {"worker_retry_resume", cor::scenarioWorkerRetryResume},
        {"human_vs_policy", cor::scenarioHumanVsPolicy},
        {"effect_unknown", cor::scenarioEffectUnknown},
        {"otel_off", cor::scenarioOtelOff},
        {"forged_identity", cor::scenarioForgedIdentity},
        {"duplicate_events", cor::scenarioDuplicateEvents},
        {"kelivela_cancel", cor::scenarioKelivelaCancel},
        {"cross_language_model", cor::scenarioCrossLanguageModel},
        {"sampling_unknown", cor::scenarioSamplingUnknown},
        {"otlp_payload", cor::scenarioOtlpPayload},
        {"missing_context", cor::scenarioMissingContext},
        {"identity_separation", cor::scenarioIdentitySeparation},
        {"epoch_change", cor::scenarioEpochChange},
        {"nomivela_evidence", cor::scenarioNomivelaEvidence},
        {"eidovela_profiles", cor::scenarioEidovelaProfiles},
        {"ontovela_twin_agent", cor::scenarioOntovelaTwinAgent},
        {"bitemporal_versions", cor::scenarioBitemporalVersions},
        {"approval_state_change", cor::scenarioApprovalStateChange},
        {"state_kind_effect", cor::scenarioStateKindEffect},
        {"world_ingest", cor::scenarioWorldIngest},
        {"trace_vs_world", cor::scenarioTraceVsWorld},
    };
    auto found = table.find(name);
    check(found != table.end(), "unknown cor scenario " + name);
    return found->second(data);
}

void runCorSuite() {
    Json fixture = Json::parse(
        readFile(specRoot() / "contract-0.5.0" / "cor.json"));
    check(fixture.is_object() && fixture.at("specVersion").as_string() ==
                                    praxo::correlation::kSpecVersion,
          "invalid cor fixture");
    const Json& cases = fixture.at("cases");
    check(cases.is_array() && !cases.as_array().empty(),
          "cor cases must not be empty");
    std::set<std::string> seen;
    int total = 0;
    for (const auto& item : cases.as_array()) {
        check(item.is_object() && item.contains("id") &&
                  item.at("id").is_string(),
              "cor case missing id");
        const std::string id = item.at("id").as_string();
        check(seen.insert(id).second, "duplicate cor case id " + id);
        check(item.contains("scenario") && item.at("scenario").is_string(),
              "cor scenario missing");
        Json data = item.contains("input") && item.at("input").is_object()
                        ? item.at("input")
                        : Json::object();
        Json actual = runCorScenario(item.at("scenario").as_string(), data);
        const Json& expected = item.at("expect");
        check(actual == expected,
              "cor case " + id + " expected " + expected.dump() + ", got " +
                  actual.dump());
        ++total;
    }
    check(total == 24, "expected 24 cor scenarios, got " +
                           std::to_string(total));
    std::cout << "correlation05 cor=" << total << std::endl;
}

}  // namespace c05
