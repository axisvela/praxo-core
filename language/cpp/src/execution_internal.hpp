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

}  // namespace praxo::detail
