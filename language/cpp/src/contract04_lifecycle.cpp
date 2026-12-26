#include "contract04_assembly.hpp"
#include "praxo/contract04_governance.hpp"
#include "praxo/errors.hpp"
#include <future>
#include <thread>

namespace praxo::contract04::detail {
bool bounded_cleanup(std::function<bool()> fn, int timeout) {
    try {
        std::packaged_task<bool()> task([fn = std::move(fn)] {
            try { return fn(); } catch (...) { return false; }
        });
        auto result = task.get_future();
        std::thread thread(std::move(task));
        bool ready = result.wait_for(std::chrono::milliseconds(timeout)) == std::future_status::ready;
        if (!ready) { thread.detach(); return false; }
        thread.join();
        return result.get();
    } catch (...) { return false; }
}
void cleanup_state(const std::shared_ptr<ConfigAssemblyState>& s) {
    std::vector<std::function<bool()>> cleanup;
    {
        std::lock_guard lock(s->mutex);
        if (!s->closing || s->pins || s->cleaned) return;
        s->cleaned = true;
        cleanup.swap(s->cleanup);
    }
    std::vector<ConfigDiagnostic> errors;
    for (auto it = cleanup.rbegin(); it != cleanup.rend(); ++it)
        if (!bounded_cleanup(*it, s->cleanup_ms))
            errors.push_back({"cleanup", "CONFIG_CLEANUP_FAILED", "resources"});
    {
        std::lock_guard lock(s->mutex);
        s->cleanup_errors = std::move(errors);
    }
    s->changed.notify_all();
}
}

namespace praxo::contract04 {
ConfigAssembly::ConfigAssembly(std::shared_ptr<detail::ConfigAssemblyState> s) : state_(std::move(s)) {}
ConfigAssembly::~ConfigAssembly() { close(); }
const ConfigReport& ConfigAssembly::report() const { return state_->report; }
std::string ConfigAssembly::revision() const { return state_->report.revision; }
AgentOptions ConfigAssembly::options() const {
    std::lock_guard lock(state_->mutex);
    if (state_->closing) throw PraxoError("AGENT_INVALID_OPTIONS", "assembly released");
    std::vector<std::string> names;
    for (const auto& t : state_->options.tools->specs()) names.push_back(t.name);
    return governed_options(state_->options, names, !state_->options.require_policy);
}
RunResult ConfigAssembly::run(const Session& session, const std::string& prompt) const {
    auto s = state_;
    {
        std::lock_guard lock(s->mutex);
        if (s->closing) throw PraxoError("AGENT_INVALID_OPTIONS", "assembly released");
        ++s->pins;
    }
    auto unpin = [s] {
        { std::lock_guard lock(s->mutex); --s->pins; }
        detail::cleanup_state(s);
    };
    try {
        auto result = Agent(s->options).run(session, prompt);
        unpin();
        return result;
    } catch (...) { unpin(); throw; }
}
RunResult ConfigAssembly::run(const std::string& id, const std::string& prompt) const {
    return run(Session{id, {}}, prompt);
}
std::vector<ConfigDiagnostic> ConfigAssembly::release() {
    { std::lock_guard lock(state_->mutex); state_->closing = true; }
    detail::cleanup_state(state_);
    std::lock_guard lock(state_->mutex);
    return state_->cleanup_errors;
}
void ConfigAssembly::close() { (void)release(); }
bool ConfigAssembly::released() const {
    std::lock_guard lock(state_->mutex);
    return state_->closing;
}
}
