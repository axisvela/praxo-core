#include "otel_lifecycle_internal.hpp"

#include <algorithm>
#include <map>
#include <string>

namespace praxo::detail {

std::string otel_bounded_body(const std::string& body) {
    std::string out;
    out.reserve(std::min<std::size_t>(body.size(), 128));
    for (unsigned char c : body) {
        if (out.size() >= 128) break;
        if (c < 32 || c == 127) {
            out.push_back(' ');
        } else {
            out.push_back(static_cast<char>(c));
        }
    }
    return out;
}

Json otel_attribute(const std::string& key, const std::string& value) {
    Json object = Json::object();
    object["key"] = key;
    Json wrapped = Json::object();
    wrapped["stringValue"] = value;
    object["value"] = wrapped;
    return object;
}

namespace {

Json label_attributes(const std::map<std::string, std::string>& labels) {
    Json attributes = Json::array();
    for (const auto& [key, value] : labels) {
        attributes.push_back(otel_attribute(key, value));
    }
    return attributes;
}

Json metrics_payload(const std::string& service_name, const Json& metrics) {
    Json scope = Json::object();
    scope["name"] = "praxo-core";
    Json scope_metric = Json::object();
    scope_metric["scope"] = scope;
    scope_metric["metrics"] = metrics;
    Json scope_metrics = Json::array();
    scope_metrics.push_back(scope_metric);
    Json resource_attributes = Json::array();
    resource_attributes.push_back(
        otel_attribute("service.name", service_name));
    Json resource = Json::object();
    resource["attributes"] = resource_attributes;
    Json resource_metric = Json::object();
    resource_metric["resource"] = resource;
    resource_metric["scopeMetrics"] = scope_metrics;
    Json resource_metrics = Json::array();
    resource_metrics.push_back(resource_metric);
    Json payload = Json::object();
    payload["resourceMetrics"] = resource_metrics;
    return payload;
}

}  // namespace

Json otel_traces_payload(const std::string& service_name, const Json& span) {
    Json spans = Json::array();
    spans.push_back(span);
    Json scope = Json::object();
    scope["name"] = "praxo-core";
    Json scope_span = Json::object();
    scope_span["scope"] = scope;
    scope_span["spans"] = spans;
    Json scope_spans = Json::array();
    scope_spans.push_back(scope_span);
    Json resource_attributes = Json::array();
    resource_attributes.push_back(
        otel_attribute("service.name", service_name));
    Json resource = Json::object();
    resource["attributes"] = resource_attributes;
    Json resource_span = Json::object();
    resource_span["resource"] = resource;
    resource_span["scopeSpans"] = scope_spans;
    Json resource_spans = Json::array();
    resource_spans.push_back(resource_span);
    Json payload = Json::object();
    payload["resourceSpans"] = resource_spans;
    return payload;
}

Json otel_run_metrics_payload(
    const std::string& service_name,
    const std::map<std::string, std::string>& labels,
    std::int64_t start_nanos, std::int64_t end_nanos, double seconds) {
    const std::string start_stamp = std::to_string(start_nanos);
    const std::string end_stamp = std::to_string(end_nanos);
    Json labels_json = label_attributes(labels);

    Json run_point = Json::object();
    run_point["attributes"] = labels_json;
    run_point["startTimeUnixNano"] = end_stamp;
    run_point["timeUnixNano"] = end_stamp;
    run_point["asInt"] = "1";
    Json run_points = Json::array();
    run_points.push_back(run_point);
    Json run_sum = Json::object();
    run_sum["dataPoints"] = run_points;
    run_sum["aggregationTemporality"] = 2;
    run_sum["isMonotonic"] = true;
    Json runs_metric = Json::object();
    runs_metric["name"] = "praxo.execution.runs";
    runs_metric["description"] =
        "Execution runs with bounded lifecycle outcome labels";
    runs_metric["unit"] = "{run}";
    runs_metric["sum"] = run_sum;

    Json duration_point = Json::object();
    duration_point["attributes"] = labels_json;
    duration_point["startTimeUnixNano"] = start_stamp;
    duration_point["timeUnixNano"] = end_stamp;
    duration_point["count"] = "1";
    duration_point["sum"] = seconds;
    duration_point["min"] = seconds;
    duration_point["max"] = seconds;
    Json bucket_counts = Json::array();
    bucket_counts.push_back(Json("1"));
    duration_point["bucketCounts"] = bucket_counts;
    duration_point["explicitBounds"] = Json::array();
    Json duration_points = Json::array();
    duration_points.push_back(duration_point);
    Json duration_histogram = Json::object();
    duration_histogram["dataPoints"] = duration_points;
    duration_histogram["aggregationTemporality"] = 2;
    Json duration_metric = Json::object();
    duration_metric["name"] = "praxo.execution.run.duration";
    duration_metric["description"] =
        "Execution run duration with bounded lifecycle outcome labels";
    duration_metric["unit"] = "s";
    duration_metric["histogram"] = duration_histogram;

    Json metrics = Json::array();
    metrics.push_back(runs_metric);
    metrics.push_back(duration_metric);
    return metrics_payload(service_name, metrics);
}

Json otel_attempt_metric_payload(
    const std::string& service_name,
    const std::map<std::string, std::string>& labels, std::int64_t stamp_ns) {
    const std::string stamp = std::to_string(stamp_ns);
    Json point = Json::object();
    point["attributes"] = label_attributes(labels);
    point["startTimeUnixNano"] = stamp;
    point["timeUnixNano"] = stamp;
    point["asInt"] = "1";
    Json points = Json::array();
    points.push_back(point);
    Json sum = Json::object();
    sum["dataPoints"] = points;
    sum["aggregationTemporality"] = 2;
    sum["isMonotonic"] = true;
    Json metric = Json::object();
    metric["name"] = "praxo.execution.attempts";
    metric["description"] =
        "Execution model and tool attempts with bounded labels";
    metric["unit"] = "{attempt}";
    metric["sum"] = sum;
    Json metrics = Json::array();
    metrics.push_back(metric);
    return metrics_payload(service_name, metrics);
}

std::string otel_bounded_error_code(const LifecycleEvent& event) {
    if (event.outcome == LifecycleOutcome::Cancelled) {
        return "AGENT_CANCELLED";
    }
    if (event.error && !event.error->code.empty()) {
        return event.error->code;
    }
    if (event.outcome == LifecycleOutcome::Timeout) {
        return "AGENT_DEADLINE_EXCEEDED";
    }
    return "EXECUTION_FAILED";
}

Json otel_status_for(const LifecycleEvent& event) {
    Json status = Json::object();
    switch (event.outcome) {
        case LifecycleOutcome::Completed:
            status["code"] = 1;
            break;
        case LifecycleOutcome::Failed:
        case LifecycleOutcome::Timeout:
        case LifecycleOutcome::Cancelled:
            status["code"] = 2;
            status["message"] = otel_bounded_error_code(event);
            break;
        default:
            status["code"] = 0;
            break;
    }
    return status;
}

}  // namespace praxo::detail
