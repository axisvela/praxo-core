#include "contract04_delegation_internal.hpp"
#include "contract04_internal.hpp"
#include "praxo/errors.hpp"
#include <algorithm>

namespace praxo::contract04 {
using namespace detail;
DelegationHandle::DelegationHandle(std::shared_ptr<DelegationState> s,
                                   std::shared_ptr<DelegationNodeState> n)
    : state_(std::move(s)), node_(std::move(n)) {}
int DelegationHandle::depth() const { return node_->depth; }
std::string DelegationHandle::id() const { return node_->id; }
bool DelegationHandle::cancelled() const {
    std::lock_guard lock(state_->mutex);
    return node_->cancelled;
}
DelegationManager::DelegationManager(const DelegationRootConfig& config, int workers,
                                     int capacity, std::function<void()> before_claim) {
    for (auto n : {config.limits.child_runs, config.limits.model_calls,
                   config.limits.tool_calls, config.limits.max_depth})
        if (n < 0 || n > kDelegationMaxInteger)
            throw PraxoError("AGENT_INVALID_OPTIONS", "invalid delegation limits");
    if (workers < 0 || workers > 64 || capacity < 1 || config.max_steps < 1
        || (config.model && !config.policy))
        throw PraxoError("AGENT_INVALID_OPTIONS", "invalid delegation queue");
    state_ = std::make_shared<DelegationState>();
    auto s = state_;
    s->config = config;
    s->capacity = capacity;
    s->before_claim = std::move(before_claim);
    auto n = std::make_shared<DelegationNodeState>();
    n->id = "root";
    n->status = "ready";
    n->policy_error = config.policy_error;
    n->denied = {config.denied_tools.begin(), config.denied_tools.end()};
    n->delegable = {config.delegable.begin(), config.delegable.end()};
    if (config.policy) n->policies.push_back(config.policy);
    for (const auto& name : config.tools) if (contains_string(config.ceiling, name)) {
        n->tools.insert(name);
        auto tool = config.tool_resolver ? config.tool_resolver(name)
            : config.tool_registry ? config.tool_registry->get(name) : nullptr;
        if (tool) {
            if (tool->name() != name) throw PraxoError("AGENT_INVALID_OPTIONS", "tool identity mismatch");
            s->tools[name] = tool;
        }
    }
    s->nodes["root"] = n;
    for (int i = 0; i < workers; ++i) {
        ++s->active_workers;
        s->workers.emplace_back([s] { worker(s); });
    }
}
DelegationManager::~DelegationManager() { close(); }
std::shared_ptr<DelegationHandle> DelegationManager::root() const {
    std::lock_guard lock(state_->mutex);
    return std::shared_ptr<DelegationHandle>(new DelegationHandle(state_, state_->nodes.at("root")));
}
bool DelegationManager::owns(const std::shared_ptr<DelegationHandle>& h) const {
    return h && h->state_ == state_;
}
DelegationLaunchResult DelegationManager::launch(
    const std::shared_ptr<DelegationHandle>& parent, const std::string& prompt,
    const std::vector<std::string>& tools, const std::vector<std::string>& denied,
    DelegationPolicy policy, const std::string& id) {
    auto s = state_;
    std::lock_guard lock(s->mutex);
    if (!owns(parent)) return {nullptr, "parent-denied"};
    auto p = parent->node_;
    if (p->cancelled || s->closing) return {nullptr, "cancelled"};
    auto name = id.empty() ? "$child-" + std::to_string(++s->sequence) : id;
    if (s->nodes.count(name)) return {nullptr, "identity-denied"};
    if (p->depth >= s->config.limits.max_depth) return {nullptr, "depth-denied"};
    for (const auto& t : tools)
        if (!p->tools.count(t) || !p->delegable.count(t)) return {nullptr, "scope-denied"};
    if (s->usage.child_runs >= s->config.limits.child_runs
        || s->queue.size() >= static_cast<std::size_t>(s->capacity))
        return {nullptr, "budget-denied"};
    auto n = std::make_shared<DelegationNodeState>(*p);
    n->id = name;
    n->parent = p->id;
    n->prompt = prompt;
    n->depth = p->depth + 1;
    n->tools = {tools.begin(), tools.end()};
    n->delegable = n->tools;
    n->denied.insert(denied.begin(), denied.end());
    if (policy) n->policies.push_back(std::move(policy));
    n->status = "queued";
    n->output.clear();
    n->error.clear();
    ++s->usage.child_runs;
    s->nodes[name] = n;
    s->queue.push_back(n);
    s->changed.notify_all();
    return {std::shared_ptr<DelegationHandle>(new DelegationHandle(s, n)), "admitted"};
}
DelegationLaunchResult DelegationManager::launch_json(
    const std::shared_ptr<DelegationHandle>& parent, const std::string& text) {
    auto parsed = parse_strict_json(text);
    if (!parsed.ok) return {nullptr, "reset-denied"};
    auto r = parsed.root;
    for (const char* k : {"depth","maxDepth","limits","ledger","allowNoPolicy","policy","parent"})
        if (r.contains(k)) return {nullptr, "reset-denied"};
    if (!only_keys(r, {"id","prompt","tools","deniedTools"}) || !r.at("tools").is_array())
        return {nullptr, "scope-denied"};
    for (const auto& t : r.at("tools").as_array())
        if (!t.is_string()) return {nullptr, "scope-denied"};
    return launch(parent, text_at(r,"prompt"), string_list(r.at("tools")),
                  string_list(r.at("deniedTools")), nullptr, text_at(r,"id"));
}
std::shared_ptr<DelegationHandle> DelegationManager::launch_or_throw(
    const std::shared_ptr<DelegationHandle>& p, const std::string& prompt,
    const std::vector<std::string>& tools, const std::vector<std::string>& denied,
    DelegationPolicy policy) {
    auto r = launch(p, prompt, tools, denied, std::move(policy));
    if (!r.ok()) throw PraxoError("AGENT_INVALID_OPTIONS", r.outcome);
    return r.handle;
}
std::string DelegationManager::authorize(const std::shared_ptr<DelegationHandle>& h,
                                         const std::string& unit, const std::string& tool,
                                         const Json& args) {
    std::lock_guard lock(state_->mutex);
    return authorize_locked(*state_, owns(h) ? h->node_ : nullptr, unit, tool, args);
}
DelegationReserveResult DelegationManager::reserve(const std::shared_ptr<DelegationHandle>& h,
    const std::string& unit, const std::string& tool, const Json& args, const std::string& key) {
    std::lock_guard lock(state_->mutex);
    auto [c, reason] = reserve_locked(state_, owns(h) ? h->node_ : nullptr, unit, tool, args, key);
    return {c ? std::shared_ptr<DelegationCall>(new DelegationCall(c)) : nullptr, reason};
}
std::string DelegationManager::dispatch(const std::shared_ptr<DelegationCall>& c) {
    return c && c->call_->owner == state_ ? c->dispatch() : "reservation-denied";
}
std::string DelegationManager::release(const std::shared_ptr<DelegationCall>& c) {
    return c && c->call_->owner == state_ ? c->release() : "reservation-denied";
}
DelegationUsage DelegationManager::usage() const {
    std::lock_guard lock(state_->mutex);
    return state_->usage;
}
std::string DelegationManager::cancel(const std::shared_ptr<DelegationHandle>& h) {
    auto s = state_;
    std::lock_guard lock(s->mutex);
    if (!owns(h)) return "parent-denied";
    std::set<std::string> ids{h->id()};
    bool more = true;
    while (more) {
        more = false;
        for (const auto& [id, n] : s->nodes)
            if (ids.count(n->parent) && ids.insert(id).second) more = true;
    }
    for (const auto& id : ids) {
        auto n = s->nodes.at(id);
        n->cancelled = true;
        if (n->status == "queued") n->status = "cancelled";
    }
    std::erase_if(s->queue, [&](const auto& n) { return ids.count(n->id) != 0; });
    for (auto it = s->reservations.begin(); it != s->reservations.end();) {
        if (ids.count(it->second->node->id)) {
            it->second->pending = false;
            it = s->reservations.erase(it);
        } else ++it;
    }
    s->changed.notify_all();
    return "cancelled";
}
std::string DelegationManager::wait(const std::shared_ptr<DelegationHandle>& h,
                                    int timeout, DelegationTaskInfo& out) {
    if (!owns(h)) return "parent-denied";
    auto s = state_;
    std::unique_lock lock(s->mutex);
    auto n = h->node_;
    if (!s->changed.wait_for(lock, std::chrono::milliseconds(timeout), [&] {
        return n->status == "completed" || n->status == "failed" || n->status == "cancelled";
    })) return "timeout";
    out = {n->id, n->status, n->output, n->error};
    return n->status;
}
bool DelegationManager::close(int timeout) {
    auto s = state_;
    std::unique_lock lock(s->mutex);
    if (!s->closing) {
        s->closing = true;
        cancel(root());
        s->changed.notify_all();
    }
    bool done = s->changed.wait_for(lock, std::chrono::milliseconds(timeout),
                                    [&] { return s->active_workers == 0; });
    for (auto& t : s->workers) if (t.joinable()) {
        if (done) t.join(); else t.detach();
    }
    s->reservations.clear();
    return done;
}
}
