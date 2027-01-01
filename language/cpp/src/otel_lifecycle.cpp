#include "praxo/otel_lifecycle.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <random>
#include <utility>

#include "otel_lifecycle_internal.hpp"

namespace praxo {

namespace {

std::string derive_metrics_endpoint(const std::string& endpoint) {
    const std::string suffix = "/v1/traces";
    if (endpoint.size() > suffix.size() &&
        endpoint.compare(endpoint.size() - suffix.size(), suffix.size(),
                         suffix) == 0) {
        return endpoint.substr(0, endpoint.size() - suffix.size()) +
               "/v1/metrics";
    }
    return kOtelDefaultMetricsEndpoint;
}

std::string make_key(LifecycleKind kind, const std::string& run_id,
                     const std::string& action_id,
                     const std::string& attempt_id) {
    std::string key = lifecycle_kind_wire(kind);
    key.push_back('\x1f');
    key += run_id;
    key.push_back('\x1f');
    key += action_id;
    key.push_back('\x1f');
    key += attempt_id;
    return key;
}

}  // namespace

OtelLifecycle::OtelLifecycle(OtelLifecycleOptions options)
    : options_(std::move(options)) {
    const std::string mode = options_.mode.empty()
        ? std::string(kOtelLifecycleMode)
        : options_.mode;
    if (mode != kOtelLifecycleMode) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "otel: lifecycle mode must be lifecycle-v1");
    }
    options_.mode = mode;
    if (!options_.transport) {
        throw PraxoError("OTEL_TRANSPORT", "otel: transport is required");
    }
    if (options_.endpoint.empty()) {
        options_.endpoint = kOtelDefaultTracesEndpoint;
    }
    if (options_.metrics_endpoint.empty()) {
        options_.metrics_endpoint = kOtelDefaultMetricsEndpoint;
    }
    if (options_.service_name.empty()) {
        options_.service_name = "praxo-core";
    }
    if (options_.parent && !options_.parent->valid()) {
        throw PraxoError(kOtelInvalidTraceparentCode,
                         "correlation: invalid span context");
    }
    if (options_.parent && !options_.parent->trace_state.empty()) {
        options_.parent->trace_state =
            detail::otel_format_tracestate(options_.parent->trace_state);
    }
    if (!options_.parent_traceparent.empty()) {
        OtelSpanContext parsed =
            detail::otel_parse_traceparent(options_.parent_traceparent);
        if (!options_.parent) options_.parent = parsed;
    }
    if (options_.parent && options_.parent->flags.empty()) {
        options_.parent->flags = "01";
    }
    std::uint64_t seed =
        static_cast<std::uint64_t>(
            std::chrono::high_resolution_clock::now()
                .time_since_epoch()
                .count());
    seed ^= reinterpret_cast<std::uintptr_t>(this);
    try {
        std::random_device device;
        seed ^= (static_cast<std::uint64_t>(device()) << 32) ^ device();
    } catch (...) {
    }
    random_state_.store(seed == 0 ? 0x9e3779b97f4a7c15ULL : seed);
}

OtelLifecycle::OtelLifecycle(OtelTransport transport,
                             OtelLifecycleOptions options)
    : OtelLifecycle((options.transport = std::move(transport),
                     std::move(options))) {}

OtelLifecycle::OtelLifecycle(std::string endpoint, OtelTransport transport)
    : OtelLifecycle([&]() {
          OtelLifecycleOptions options;
          options.endpoint = endpoint;
          options.metrics_endpoint = derive_metrics_endpoint(endpoint);
          options.transport = std::move(transport);
          return options;
      }()) {}

OtelLifecycle::OtelLifecycle(std::string endpoint,
                             std::string metrics_endpoint,
                             OtelTransport transport)
    : OtelLifecycle([&]() {
          OtelLifecycleOptions options;
          options.endpoint = endpoint;
          options.metrics_endpoint = metrics_endpoint;
          options.transport = std::move(transport);
          return options;
      }()) {}

OtelLifecycle::OtelLifecycle(std::string endpoint,
                             std::string metrics_endpoint,
                             std::string service_name,
                             OtelTransport transport)
    : OtelLifecycle([&]() {
          OtelLifecycleOptions options;
          options.endpoint = endpoint;
          options.metrics_endpoint = metrics_endpoint;
          options.service_name = service_name;
          options.transport = std::move(transport);
          return options;
      }()) {}

OtelLifecycle::~OtelLifecycle() = default;

void OtelLifecycle::validate_metric_labels(
    const std::map<std::string, std::string>& labels) {
    for (const auto& [key, value] : labels) {
        if (key != "outcome" && key != "code" && key != "category" &&
            key != "operation" && key != "kind") {
            throw PraxoError(
                "AGENT_INVALID_OPTIONS",
                "execution: unbounded lifecycle metric label: " + key);
        }
        if (value.empty()) {
            throw PraxoError(
                "AGENT_INVALID_OPTIONS",
                "execution: invalid lifecycle metric label: " + key);
        }
    }
}

std::string OtelLifecycle::last_error() const {
    std::lock_guard<std::mutex> lock(error_mutex_);
    return errors_.empty() ? std::string() : errors_.back();
}

std::vector<std::string> OtelLifecycle::errors() const {
    std::lock_guard<std::mutex> lock(error_mutex_);
    return errors_;
}

std::size_t OtelLifecycle::active_count() const {
    std::lock_guard<std::mutex> lock(active_mutex_);
    return active_.size();
}

void OtelLifecycle::record_error(const std::string& message) {
    try {
        std::lock_guard<std::mutex> lock(error_mutex_);
        if (errors_.size() >= 64) errors_.erase(errors_.begin());
        errors_.push_back(message.substr(0, 256));
    } catch (...) {
    }
}

std::uint64_t OtelLifecycle::next_random() {
    const std::uint64_t value =
        random_state_.fetch_add(0x9e3779b97f4a7c15ULL,
                                std::memory_order_relaxed);
    std::uint64_t z = value;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

std::string OtelLifecycle::new_trace_id() {
    while (true) {
        const std::uint64_t high = next_random();
        const std::uint64_t low = next_random();
        if (high == 0 && low == 0) continue;
        char buffer[33];
        std::snprintf(buffer, sizeof(buffer), "%016llx%016llx",
                      static_cast<unsigned long long>(high),
                      static_cast<unsigned long long>(low));
        return buffer;
    }
}

std::string OtelLifecycle::new_span_id() {
    while (true) {
        const std::uint64_t value = next_random();
        if (value == 0) continue;
        char buffer[17];
        std::snprintf(buffer, sizeof(buffer), "%016llx",
                      static_cast<unsigned long long>(value));
        return buffer;
    }
}

std::chrono::system_clock::time_point OtelLifecycle::event_time(
    const LifecycleEvent& event) const {
    if (event.at.time_since_epoch().count() != 0) return event.at;
    if (options_.clock) {
        try {
            return options_.clock();
        } catch (...) {
        }
    }
    return std::chrono::system_clock::now();
}

std::string OtelLifecycle::span_key(const LifecycleEvent& event) const {
    std::string action_id = event.action_id;
    std::string attempt_id = event.attempt_id;
    if (event.kind == LifecycleKind::Run) {
        action_id.clear();
        attempt_id.clear();
    }
    if (event.kind == LifecycleKind::ModelAction ||
        event.kind == LifecycleKind::ToolAction) {
        attempt_id.clear();
    }
    return make_key(event.kind, event.run_id, action_id, attempt_id);
}

void OtelLifecycle::observe(const LifecycleEvent& event) noexcept {
    try {
        if (event.phase == LifecyclePhase::Start) {
            start(event);
        } else if (event.phase == LifecyclePhase::End) {
            end(event);
        }
    } catch (...) {
        record_error("otel: lifecycle observation failed");
    }
}

void OtelLifecycle::observe_lifecycle(const LifecycleEvent& event) noexcept {
    observe(event);
}

void OtelLifecycle::operator()(const LifecycleEvent& event) noexcept {
    observe(event);
}

void OtelLifecycle::start(const LifecycleEvent& event) {
    const auto at = event_time(event);
    const std::int64_t start_nanos =
        std::chrono::duration_cast<std::chrono::nanoseconds>(
            at.time_since_epoch())
            .count();
    std::vector<OtelSpanLink> links;
    if (options_.links) {
        try {
            std::vector<OtelSpanLink> requested = options_.links(event);
            for (const auto& link : requested) {
                if (!link.context.valid()) continue;
                OtelSpanLink normalized = link;
                if (!normalized.context.trace_state.empty()) {
                    try {
                        normalized.context.trace_state =
                            detail::otel_format_tracestate(
                                normalized.context.trace_state);
                    } catch (...) {
                        continue;
                    }
                }
                links.push_back(std::move(normalized));
            }
        } catch (...) {
            links.clear();
        }
    }
    const std::string key = span_key(event);
    std::lock_guard<std::mutex> lock(active_mutex_);
    std::string trace_id;
    std::string parent_span_id;
    std::string trace_state;
    auto apply_parent = [&](const OtelSpanContext& context) {
        if (!context.valid()) return;
        trace_id = context.trace_id;
        parent_span_id = context.span_id;
        trace_state = context.trace_state;
    };
    if (event.kind == LifecycleKind::Run) {
        if (options_.parent) apply_parent(*options_.parent);
    } else {
        std::vector<std::string> candidates;
        const std::string action_id = event.action_id;
        if (event.kind == LifecycleKind::ModelAttempt) {
            candidates.push_back(make_key(LifecycleKind::ModelAction,
                                          event.run_id, action_id, ""));
        } else if (event.kind == LifecycleKind::ToolAttempt) {
            candidates.push_back(make_key(LifecycleKind::ToolAction,
                                          event.run_id, action_id, ""));
        } else if (event.kind == LifecycleKind::Policy) {
            candidates.push_back(make_key(LifecycleKind::ModelAction,
                                          event.run_id, action_id, ""));
            candidates.push_back(make_key(LifecycleKind::ToolAction,
                                          event.run_id, action_id, ""));
            candidates.push_back(
                make_key(LifecycleKind::Run, event.run_id, "", ""));
        } else if (event.kind == LifecycleKind::ModelAction ||
                   event.kind == LifecycleKind::ToolAction) {
            candidates.push_back(
                make_key(LifecycleKind::Run, event.run_id, "", ""));
        }
        for (const auto& candidate : candidates) {
            const auto found = active_.find(candidate);
            if (found != active_.end()) {
                trace_id = found->second.trace_id;
                parent_span_id = found->second.span_id;
                trace_state = found->second.trace_state;
                break;
            }
        }
    }
    if (trace_id.empty()) trace_id = new_trace_id();
    const std::string span_id = new_span_id();
    ActiveSpan active;
    active.start_event = event;
    active.start_event.at = at;
    active.trace_id = trace_id;
    active.span_id = span_id;
    active.parent_span_id = parent_span_id;
    active.trace_state = trace_state;
    active.start_nanos = start_nanos;
    active.links = std::move(links);
    active_[key] = std::move(active);
}

void OtelLifecycle::end(const LifecycleEvent& event) {
    const std::string key = span_key(event);
    ActiveSpan active;
    {
        std::lock_guard<std::mutex> lock(active_mutex_);
        const auto found = active_.find(key);
        if (found == active_.end()) return;
        active = std::move(found->second);
        active_.erase(found);
    }
    const auto at = event_time(event);
    const std::int64_t end_nanos = std::max<std::int64_t>(
        active.start_nanos,
        static_cast<std::int64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
            at.time_since_epoch())
            .count()));
    const std::int64_t start_nanos = active.start_nanos;
    const double seconds =
        static_cast<double>(end_nanos - start_nanos) / 1000000000.0;

    Json attributes = Json::array();
    attributes.push_back(detail::otel_attribute(
        "praxo.lifecycle.kind", lifecycle_kind_wire(event.kind)));
    attributes.push_back(detail::otel_attribute("praxo.lifecycle.mode",
                                                kOtelLifecycleMode));
    if (options_.include_correlation_ids) {
        auto add = [&](const char* name, const std::string& value) {
            if (!value.empty()) {
                attributes.push_back(detail::otel_attribute(name, value));
            }
        };
        add("praxo.session.id",
            !event.session_id.empty() ? event.session_id
                                      : active.start_event.session_id);
        add("praxo.run.id",
            !event.run_id.empty() ? event.run_id
                                  : active.start_event.run_id);
        add("praxo.root_run.id",
            !event.root_run_id.empty() ? event.root_run_id
                                       : active.start_event.root_run_id);
        add("praxo.parent_run.id",
            !event.parent_run_id.empty() ? event.parent_run_id
                                         : active.start_event.parent_run_id);
        add("praxo.action.id",
            !event.action_id.empty() ? event.action_id
                                     : active.start_event.action_id);
        add("praxo.attempt.id",
            !event.attempt_id.empty() ? event.attempt_id
                                      : active.start_event.attempt_id);
    }
    attributes.push_back(detail::otel_attribute(
        "praxo.outcome", lifecycle_outcome_wire(event.outcome)));
    if (event.error) {
        attributes.push_back(detail::otel_attribute("praxo.error.code",
                                                    event.error->code));
        attributes.push_back(detail::otel_attribute("praxo.error.category",
                                                    event.error->category));
        attributes.push_back(detail::otel_attribute("praxo.error.operation",
                                                    event.error->operation));
    }

    Json span = Json::object();
    span["traceId"] = active.trace_id;
    span["spanId"] = active.span_id;
    if (!active.parent_span_id.empty()) {
        span["parentSpanId"] = active.parent_span_id;
    }
    if (!active.trace_state.empty()) {
        span["traceState"] = active.trace_state;
    }
    span["name"] = lifecycle_span_name(event.kind);
    span["kind"] = 1;
    span["startTimeUnixNano"] = std::to_string(start_nanos);
    span["endTimeUnixNano"] = std::to_string(end_nanos);
    span["attributes"] = attributes;
    if (!active.links.empty()) {
        Json links = Json::array();
        for (const auto& link : active.links) {
            Json item = Json::object();
            item["traceId"] = link.context.trace_id;
            item["spanId"] = link.context.span_id;
            if (!link.context.trace_state.empty()) {
                item["traceState"] = link.context.trace_state;
            }
            links.push_back(item);
        }
        span["links"] = links;
    }
    span["status"] = detail::otel_status_for(event);
    send(options_.endpoint,
         detail::otel_traces_payload(options_.service_name, span));

    if (!options_.emit_metrics) return;
    if (event.kind == LifecycleKind::Run) {
        std::map<std::string, std::string> labels;
        labels["outcome"] = lifecycle_outcome_wire(event.outcome);
        if (event.error) {
            if (!event.error->code.empty()) labels["code"] = event.error->code;
            if (!event.error->category.empty()) {
                labels["category"] = event.error->category;
            }
            if (!event.error->operation.empty()) {
                labels["operation"] = event.error->operation;
            }
        }
        validate_metric_labels(labels);
        send(options_.metrics_endpoint,
             detail::otel_run_metrics_payload(options_.service_name, labels,
                                              start_nanos, end_nanos,
                                              seconds));
    } else if (event.kind == LifecycleKind::ModelAttempt ||
               event.kind == LifecycleKind::ToolAttempt) {
        std::map<std::string, std::string> labels;
        labels["kind"] = lifecycle_kind_wire(event.kind);
        labels["outcome"] = lifecycle_outcome_wire(event.outcome);
        validate_metric_labels(labels);
        send(options_.metrics_endpoint,
             detail::otel_attempt_metric_payload(options_.service_name,
                                                 labels, end_nanos));
    }
}

void OtelLifecycle::send(const std::string& url, const Json& payload) noexcept {
    try {
        if (!options_.transport) {
            record_error("otel: transport is required");
            return;
        }
        const OtelHttpResponse response = options_.transport(OtelHttpRequest{
            "POST",
            url,
            {{"content-type", "application/json"}},
            payload.dump(),
        });
        if (response.status < 200 || response.status >= 300) {
            std::string message =
                "otel: HTTP " + std::to_string(response.status);
            const std::string body = detail::otel_bounded_body(response.body);
            if (!body.empty()) message += ": " + body;
            record_error(message);
        }
    } catch (...) {
        record_error("otel: lifecycle transport failed");
    }
}

void OtelLifecycle::emit(const Event& event) {
    const std::string run_id =
        event.run_id ? *event.run_id : std::string();
    const std::string key = event.session_id + "|" + run_id + "|" +
        event.type + "|" + event.data.dump();
    OtelSink* sink = nullptr;
    {
        std::lock_guard<std::mutex> lock(seen_mutex_);
        if (!seen_legacy_.insert(key).second) return;
        if (seen_legacy_.size() > 4096) {
            seen_legacy_.erase(seen_legacy_.begin());
        }
        if (options_.deduplicate_legacy_events &&
            (event.type == "run.started" || event.type == "run.completed" ||
             event.type == "run.failed" || event.type == "tool.call")) {
            return;
        }
        if (!legacy_sink_) {
            legacy_sink_ = std::make_unique<OtelSink>(
                options_.endpoint, options_.service_name, options_.transport);
            legacy_sink_->include_correlation_ids =
                options_.include_correlation_ids;
        }
        sink = legacy_sink_.get();
    }
    if (sink) sink->emit(event);
}

}  // namespace praxo
