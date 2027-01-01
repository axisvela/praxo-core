#pragma once

#include <cstdint>
#include <map>
#include <string>

#include "praxo/json.hpp"
#include "praxo/lifecycle.hpp"
#include "praxo/otel_lifecycle.hpp"

namespace praxo::detail {

bool otel_valid_context_ids(const std::string& trace_id,
                            const std::string& span_id);
std::string otel_format_tracestate(const std::string& value);
OtelSpanContext otel_parse_traceparent(const std::string& value);
std::string otel_format_traceparent(const OtelSpanContext& context);
std::string otel_bounded_body(const std::string& body);

Json otel_attribute(const std::string& key, const std::string& value);
Json otel_traces_payload(const std::string& service_name, const Json& span);
Json otel_run_metrics_payload(
    const std::string& service_name,
    const std::map<std::string, std::string>& labels,
    std::int64_t start_nanos, std::int64_t end_nanos, double seconds);
Json otel_attempt_metric_payload(
    const std::string& service_name,
    const std::map<std::string, std::string>& labels,
    std::int64_t stamp_ns);
std::string otel_bounded_error_code(const LifecycleEvent& event);
Json otel_status_for(const LifecycleEvent& event);

}  // namespace praxo::detail
