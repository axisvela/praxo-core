#pragma once
#include "contract04_internal.hpp"
#include <condition_variable>
#include <mutex>
#include <functional>

namespace praxo::contract04::detail {
struct ConfigAssemblyState {
    explicit ConfigAssemblyState(AgentOptions o) : options(std::move(o)) {}
    AgentOptions options;
    ConfigReport report;
    std::mutex mutex;
    std::condition_variable changed;
    bool closing = false;
    bool cleaned = false;
    std::size_t pins = 0;
    int cleanup_ms = 1000;
    std::vector<std::function<bool()>> cleanup;
    std::vector<ConfigDiagnostic> cleanup_errors;
};
bool bounded_cleanup(std::function<bool()> fn, int timeout);
void cleanup_state(const std::shared_ptr<ConfigAssemblyState>& state);
}
