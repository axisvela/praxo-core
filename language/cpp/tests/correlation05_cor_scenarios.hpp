#pragma once

#include "correlation05_support.hpp"

namespace c05 {
namespace cor {

using Scenario = Json (*)(const Json&);

Json scenarioConcurrentRuns(const Json&);
Json scenarioSameAction(const Json&);
Json scenarioDelegationFanIn(const Json&);
Json scenarioWorkerRetryResume(const Json&);
Json scenarioHumanVsPolicy(const Json&);
Json scenarioEffectUnknown(const Json&);
Json scenarioOtelOff(const Json&);
Json scenarioForgedIdentity(const Json&);
Json scenarioDuplicateEvents(const Json&);
Json scenarioKelivelaCancel(const Json&);
Json scenarioCrossLanguageModel(const Json&);
Json scenarioSamplingUnknown(const Json&);
Json scenarioOtlpPayload(const Json&);
Json scenarioMissingContext(const Json&);
Json scenarioIdentitySeparation(const Json&);
Json scenarioEpochChange(const Json&);
Json scenarioNomivelaEvidence(const Json&);
Json scenarioEidovelaProfiles(const Json&);
Json scenarioOntovelaTwinAgent(const Json&);
Json scenarioBitemporalVersions(const Json&);
Json scenarioApprovalStateChange(const Json&);
Json scenarioStateKindEffect(const Json&);
Json scenarioWorldIngest(const Json&);
Json scenarioTraceVsWorld(const Json&);

}  // namespace cor
}  // namespace c05
