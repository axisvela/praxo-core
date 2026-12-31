#pragma once

#include "praxo/errors.hpp"
#include "praxo/json.hpp"

#include <optional>
#include <string>
#include <vector>

namespace praxo::correlation {

inline constexpr const char* kSpecVersion = "0.5.0";
inline constexpr const char* kErrorInvalid = "AGENT_CORRELATION_INVALID";
inline constexpr const char* kErrorConflict = "AGENT_CORRELATION_CONFLICT";

class CorrelationError : public PraxoError {
public:
    CorrelationError(const std::string& code, const std::string& detail = "")
        : PraxoError(code, detail.empty() ? code : code + ": " + detail) {}
};

// Core snapshot validation and transitions. Inputs that may be absent accept
// either std::nullopt or an engaged Json null value.
Json Validate(const Json& value, bool untrusted = false);
Json ValidateRef(const Json& value,
                 std::optional<std::vector<std::string>> expected_types = std::nullopt,
                 bool untrusted = false);
Json ValidateLink(const Json& value, bool untrusted = false);
Json StartRun(const std::optional<Json>& parent, const Json& run_id,
              const std::optional<Json>& session_id = std::nullopt,
              const std::optional<Json>& host = std::nullopt);
Json StartAction(const Json& snapshot, const Json& action_id);
Json StartAttempt(const Json& snapshot, const Json& attempt_id);
Json AuthorizeRetry(const Json& data);
Json ResumeRun(const Json& previous, const Json& new_run_id,
               const std::optional<Json>& checkpoint_ref = std::nullopt,
               const std::optional<Json>& relation = std::nullopt,
               const std::optional<Json>& host_scope_ref = std::nullopt);
Json AddCausalLink(const Json& snapshot, const Json& link, bool untrusted = false);
Json AddDomainRef(const Json& snapshot, const Json& ref, bool untrusted = false);
Json ResolveContext(const std::optional<Json>& explicit_context,
                    const std::optional<Json>& ambient,
                    bool untrusted_explicit = false);
Json Project(const Json& snapshot, bool include_scope_ref = false,
             bool include_domain_refs = false);

// Observation propagation. Optional parameters accept std::nullopt or Json null
// where the specification treats null as absent; flags defaults to "01" when
// std::nullopt but a present JSON null is rejected.
Json ValidateTraceparent(const Json& value);
std::string FormatTraceparent(const Json& trace_id, const Json& span_id,
                              const std::optional<Json>& flags = std::nullopt);
Json ValidateTracestate(const Json& value);
Json EncodeObservation(const std::optional<Json>& trace_id = std::nullopt,
                       const std::optional<Json>& span_id = std::nullopt,
                       const std::optional<Json>& flags = std::nullopt,
                       const std::optional<Json>& tracestate = std::nullopt,
                       const std::optional<Json>& traceparent = std::nullopt);
Json DecodeObservation(const Json& headers);

// Cross-process envelope, worker payload and MCP _meta propagation.
Json EncodeEnvelope(const Json& snapshot);
Json DecodeEnvelope(const Json& value);
std::string EncodeWorker(const Json& snapshot);
Json DecodeWorker(const Json& payload);
Json EncodeMcpMeta(const Json& snapshot);
Json DecodeMcpMeta(const Json& meta);
Json AdoptContext(const Json& incoming, const Json& local_run_id,
                  const std::optional<Json>& session_id = std::nullopt,
                  const std::optional<Json>& host_scope_ref = std::nullopt);
Json AdoptWorkerContext(const Json& payload, const Json& local_run_id,
                        const std::optional<Json>& session_id = std::nullopt,
                        const std::optional<Json>& host_scope_ref = std::nullopt);
Json AdoptMcpContext(const Json& meta, const Json& local_run_id,
                     const std::optional<Json>& session_id = std::nullopt,
                     const std::optional<Json>& host_scope_ref = std::nullopt);

// Product record mappings. Product records are JSON objects; trusted defaults
// to false and forces verified flags false unless explicitly trusted.
Json MapRef(const Json& product, const Json& kind, const Json& record,
            bool trusted = false);
Json MapNomivelaEvidence(const Json& record);
Json MapEidovelaContext(const Json& record, const Json& profile);
Json MapSymbivelaRecord(const Json& record);
Json MapRheovelaRecord(const Json& record);
Json MapAegivelaRecord(const Json& record);
Json MapHarmovelaEnvelope(const Json& record);
Json MapOntovelaAssertion(const Json& record);
Json MapOntovelaEffect(const Json& record);
Json MapKelivelaRecord(const Json& record);

}  // namespace praxo::correlation
