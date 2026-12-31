#pragma once

#include <atomic>
#include <exception>
#include <memory>
#include <optional>
#include <string>

#include "praxo/execution.hpp"
#include "praxo/lifecycle.hpp"

namespace praxo::detail {

struct LifecycleContext {
    std::string run_id;
    std::string root_run_id;
    std::string parent_run_id;
    std::string session_id;
    std::string action_id;
    std::string attempt_id;
    std::shared_ptr<std::atomic<unsigned long long>> sequence;

    LifecycleContext()
        : sequence(
              std::make_shared<std::atomic<unsigned long long>>(0)) {}
};

class LifecycleScope {
public:
    explicit LifecycleScope(std::optional<LifecycleContext> previous);
    LifecycleScope(LifecycleScope&& other) noexcept;
    LifecycleScope& operator=(LifecycleScope&& other) noexcept;
    LifecycleScope(const LifecycleScope&) = delete;
    LifecycleScope& operator=(const LifecycleScope&) = delete;
    ~LifecycleScope();

private:
    std::optional<LifecycleContext> previous_;
    bool active_ = true;
};

LifecycleScope install_lifecycle(std::optional<LifecycleContext> context);
std::optional<LifecycleContext> current_lifecycle();
LifecycleContext lifecycle_from_correlation(
    const ExecutionCorrelation& correlation);
LifecycleContext lifecycle_with_action(const LifecycleContext& context,
                                       const std::string& action_id);
LifecycleContext lifecycle_next_attempt(const LifecycleContext& context,
                                        const std::string& attempt_kind);
LifecycleEvent make_lifecycle_event(
    const std::optional<LifecycleContext>& context, LifecycleKind kind,
    LifecyclePhase phase, const std::exception_ptr& error);
void observe_lifecycle(const LifecycleObserver& observer,
                       LifecycleEvent event) noexcept;

}  // namespace praxo::detail
