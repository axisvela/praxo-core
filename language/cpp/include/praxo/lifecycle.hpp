#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>

namespace praxo {

inline constexpr const char* kLifecycleV1 = "lifecycle-v1";
inline constexpr const char* kLifecycleLegacyEventProjection =
    "legacy-event-projection";

enum class LifecycleKind {
    Run,
    Policy,
    ModelAction,
    ModelAttempt,
    ToolAction,
    ToolAttempt,
};

enum class LifecyclePhase { Start, End };

enum class LifecycleOutcome {
    Completed,
    PolicyDenied,
    Failed,
    Cancelled,
    Timeout,
    Unknown,
};

inline const char* lifecycle_kind_wire(LifecycleKind kind) noexcept {
    switch (kind) {
        case LifecycleKind::Run: return "run";
        case LifecycleKind::Policy: return "policy";
        case LifecycleKind::ModelAction: return "modelAction";
        case LifecycleKind::ModelAttempt: return "modelAttempt";
        case LifecycleKind::ToolAction: return "toolAction";
        case LifecycleKind::ToolAttempt: return "toolAttempt";
    }
    return "run";
}

inline const char* lifecycle_phase_wire(LifecyclePhase phase) noexcept {
    switch (phase) {
        case LifecyclePhase::Start: return "start";
        case LifecyclePhase::End: return "end";
    }
    return "start";
}

inline const char* lifecycle_outcome_wire(LifecycleOutcome outcome) noexcept {
    switch (outcome) {
        case LifecycleOutcome::Completed: return "completed";
        case LifecycleOutcome::PolicyDenied: return "policy-denied";
        case LifecycleOutcome::Failed: return "failed";
        case LifecycleOutcome::Cancelled: return "cancelled";
        case LifecycleOutcome::Timeout: return "timeout";
        case LifecycleOutcome::Unknown: return "unknown";
    }
    return "unknown";
}

inline const char* lifecycle_span_name(LifecycleKind kind) noexcept {
    switch (kind) {
        case LifecycleKind::Run: return "agent.run";
        case LifecycleKind::Policy: return "policy.evaluate";
        case LifecycleKind::ModelAction: return "model.generate";
        case LifecycleKind::ModelAttempt: return "model.attempt";
        case LifecycleKind::ToolAction: return "tool.invoke";
        case LifecycleKind::ToolAttempt: return "tool.attempt";
    }
    return "execution.unknown";
}

inline const char* lifecycle_operation(LifecycleKind kind) noexcept {
    switch (kind) {
        case LifecycleKind::Policy: return "policy.authorize";
        case LifecycleKind::ModelAction:
        case LifecycleKind::ModelAttempt: return "model.generate";
        case LifecycleKind::ToolAction:
        case LifecycleKind::ToolAttempt: return "tool.invoke";
        case LifecycleKind::Run: return "run.execute";
    }
    return "run.execute";
}

struct LifecycleError {
    std::string code;
    std::string category;
    std::string operation;

    bool operator==(const LifecycleError&) const = default;
};

struct LifecycleEvent {
    LifecycleKind kind = LifecycleKind::Run;
    LifecyclePhase phase = LifecyclePhase::Start;
    std::string run_id;
    std::string root_run_id;
    std::string parent_run_id;
    std::string action_id;
    std::string attempt_id;
    std::string session_id;
    std::chrono::system_clock::time_point at{};
    LifecycleOutcome outcome = LifecycleOutcome::Unknown;
    std::optional<LifecycleError> error;

    std::int64_t at_unix_nanos() const noexcept {
        return std::chrono::duration_cast<std::chrono::nanoseconds>(
                   at.time_since_epoch())
            .count();
    }
};

using LifecycleObserver = std::function<void(const LifecycleEvent&)>;
using LifecycleClock =
    std::function<std::chrono::system_clock::time_point()>;

}  // namespace praxo
