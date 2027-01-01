#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "praxo/errors.hpp"
#include "praxo/lifecycle.hpp"
#include "praxo/models.hpp"
#include "praxo/otel.hpp"
#include "praxo/runtime.hpp"

namespace praxo {

inline constexpr const char* kOtelLifecycleMode = "lifecycle-v1";
inline constexpr const char* kOtelDefaultTracesEndpoint =
    "http://127.0.0.1:4318/v1/traces";
inline constexpr const char* kOtelDefaultMetricsEndpoint =
    "http://127.0.0.1:4318/v1/metrics";
inline constexpr const char* kOtelInvalidTraceparentCode =
    "AGENT_CORRELATION_INVALID";

struct OtelSpanContext {
    std::string trace_id;
    std::string span_id;
    std::string flags = "01";
    std::string trace_state;

    OtelSpanContext() = default;
    OtelSpanContext(std::string trace, std::string span,
                    std::string trace_flags = "01",
                    std::string state = "")
        : trace_id(std::move(trace)),
          span_id(std::move(span)),
          flags(std::move(trace_flags)),
          trace_state(std::move(state)) {}

    bool valid() const;
    bool sampled() const;
};

struct OtelSpanLink {
    OtelSpanContext context;

    OtelSpanLink() = default;
    OtelSpanLink(OtelSpanContext value) : context(std::move(value)) {}
    OtelSpanLink(std::string trace, std::string span,
                 std::string state = "")
        : context(std::move(trace), std::move(span), "01",
                  std::move(state)) {}
};

struct OtelLifecycleOptions {
    std::string mode = kOtelLifecycleMode;
    std::string endpoint = kOtelDefaultTracesEndpoint;
    std::string metrics_endpoint = kOtelDefaultMetricsEndpoint;
    std::string service_name = "praxo-core";
    OtelTransport transport;
    bool include_correlation_ids = false;
    bool emit_metrics = true;
    bool deduplicate_legacy_events = true;
    LifecycleClock clock;
    std::function<std::vector<OtelSpanLink>(const LifecycleEvent&)> links;
    std::optional<OtelSpanContext> parent;
    std::string parent_traceparent;
};

class W3cPropagator {
public:
    std::map<std::string, std::string> inject(
        const OtelSpanContext& context) const;
    std::optional<OtelSpanContext> extract(
        const std::map<std::string, std::string>& headers) const;
};

using W3CPropagator = W3cPropagator;
using Propagator = W3cPropagator;

class OtelLifecycle : public EventSink {
public:
    explicit OtelLifecycle(OtelLifecycleOptions options = {});
    explicit OtelLifecycle(OtelTransport transport,
                           OtelLifecycleOptions options = {});
    OtelLifecycle(std::string endpoint, OtelTransport transport);
    OtelLifecycle(std::string endpoint, std::string metrics_endpoint,
                  OtelTransport transport);
    OtelLifecycle(std::string endpoint, std::string metrics_endpoint,
                  std::string service_name, OtelTransport transport);
    ~OtelLifecycle() override;

    OtelLifecycle(const OtelLifecycle&) = delete;
    OtelLifecycle& operator=(const OtelLifecycle&) = delete;

    void observe(const LifecycleEvent& event) noexcept;
    void observe_lifecycle(const LifecycleEvent& event) noexcept;
    void ObserveLifecycle(const LifecycleEvent& event) noexcept {
        observe(event);
    }
    void operator()(const LifecycleEvent& event) noexcept;
    void emit(const Event& event) override;

    static void validate_metric_labels(
        const std::map<std::string, std::string>& labels);
    static void validate_labels(
        const std::map<std::string, std::string>& labels) {
        validate_metric_labels(labels);
    }

    const OtelLifecycleOptions& options() const noexcept { return options_; }
    std::string last_error() const;
    std::vector<std::string> errors() const;
    std::size_t active_count() const;

private:
    struct ActiveSpan {
        LifecycleEvent start_event;
        std::string trace_id;
        std::string span_id;
        std::string parent_span_id;
        std::string trace_state;
        std::int64_t start_nanos = 0;
        std::vector<OtelSpanLink> links;
    };

    std::string span_key(const LifecycleEvent& event) const;
    void start(const LifecycleEvent& event);
    void end(const LifecycleEvent& event);
    void send(const std::string& url, const Json& payload) noexcept;
    void record_error(const std::string& message);
    std::uint64_t next_random();
    std::string new_trace_id();
    std::string new_span_id();
    std::chrono::system_clock::time_point event_time(
        const LifecycleEvent& event) const;

    OtelLifecycleOptions options_;
    mutable std::mutex active_mutex_;
    std::map<std::string, ActiveSpan> active_;
    mutable std::mutex seen_mutex_;
    std::set<std::string> seen_legacy_;
    std::unique_ptr<OtelSink> legacy_sink_;
    mutable std::mutex error_mutex_;
    std::vector<std::string> errors_;
    std::atomic<std::uint64_t> random_state_{0};
};

}  // namespace praxo
