#pragma once

#include <chrono>
#include <optional>

#include "praxo/execution.hpp"

namespace praxo::detail {

struct DeadlineSnapshot {
    bool active = false;
    std::optional<std::chrono::steady_clock::time_point> deadline;
    bool owned = false;
};

DeadlineSnapshot capture_deadline() noexcept;
DeadlineScope install_deadline(const DeadlineSnapshot& snapshot);

class CorrelationScope {
public:
    explicit CorrelationScope(std::optional<ExecutionCorrelation> previous);
    CorrelationScope(CorrelationScope&& other) noexcept;
    CorrelationScope& operator=(CorrelationScope&& other) noexcept;
    CorrelationScope(const CorrelationScope&) = delete;
    CorrelationScope& operator=(const CorrelationScope&) = delete;
    ~CorrelationScope();

private:
    std::optional<ExecutionCorrelation> previous_;
    bool active_ = true;
};

CorrelationScope enter_correlation(const std::string& run_id,
                                   const std::string& session_id);
CorrelationScope install_correlation(
    const std::optional<ExecutionCorrelation>& correlation);

}  // namespace praxo::detail
