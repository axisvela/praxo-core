#include "contract04_delegation_internal.hpp"
#include "contract04_internal.hpp"
#include "praxo/errors.hpp"

namespace praxo::contract04::detail {
std::string authorize_locked(DelegationState& s, const std::shared_ptr<DelegationNodeState>& n,
                             const std::string& unit, const std::string& tool, const Json& args) {
    if (!n || !s.nodes.count(n->id) || s.nodes.at(n->id) != n) return "parent-denied";
    if (n->cancelled) return "cancelled";
    if (unit != "modelCalls" && unit != "toolCalls") return "unit-denied";
    if (unit == "toolCalls" && !n->tools.count(tool)) return "scope-denied";
    if (n->policy_error) return "policy-error";
    if (unit == "toolCalls" && n->denied.count(tool)) return "policy-denied";
    Action action;
    action.kind = unit == "modelCalls" ? "model.generate" : "tool.invoke";
    action.tool_name = tool;
    action.arguments = args;
    try {
        for (const auto& policy : n->policies)
            if (policy && !policy(action).allowed) return "policy-denied";
    } catch (...) { return "policy-error"; }
    if (n->cancelled) return "cancelled";
    return "authorized";
}
std::pair<std::shared_ptr<DelegationCallState>, std::string> reserve_locked(
    const std::shared_ptr<DelegationState>& s, const std::shared_ptr<DelegationNodeState>& n,
    const std::string& unit, const std::string& tool, const Json& args, const std::string& key) {
    auto auth = authorize_locked(*s, n, unit, tool, args);
    if (auth != "authorized") return {nullptr, auth};
    auto id = key.empty() ? "$call-" + std::to_string(++s->sequence) : key;
    if (s->used.count(id)) return {nullptr, "reservation-denied"};
    long long pending = 0;
    for (const auto& [k, r] : s->reservations) if (r->unit == unit) ++pending;
    auto consumed = unit == "modelCalls" ? s->usage.model_calls : s->usage.tool_calls;
    auto limit = unit == "modelCalls" ? s->config.limits.model_calls : s->config.limits.tool_calls;
    if (consumed + pending >= limit) return {nullptr, "budget-denied"};
    auto c = std::make_shared<DelegationCallState>();
    c->owner = s;
    c->node = n;
    c->unit = unit;
    c->tool = tool;
    c->arguments = args;
    c->key = id;
    s->used.insert(id);
    s->reservations[id] = c;
    return {c, "reserved"};
}
std::string dispatch_call(const std::shared_ptr<DelegationCallState>& c) {
    if (!c) return "reservation-denied";
    auto s = c->owner;
    std::lock_guard lock(s->mutex);
    if (!c->pending || !s->reservations.count(c->key)) return "reservation-denied";
    auto auth = authorize_locked(*s, c->node, c->unit, c->tool, c->arguments);
    if (!c->pending || !s->reservations.count(c->key)) return "reservation-denied";
    s->reservations.erase(c->key);
    c->pending = false;
    if (auth != "authorized") return auth;
    if (c->unit == "modelCalls") ++s->usage.model_calls;
    else { ++s->usage.tool_calls; ++s->usage.effects; }
    return "dispatched";
}
std::string release_call(const std::shared_ptr<DelegationCallState>& c) {
    if (!c) return "reservation-denied";
    auto s = c->owner;
    std::lock_guard lock(s->mutex);
    if (!c->pending || !s->reservations.erase(c->key)) return "reservation-denied";
    c->pending = false;
    return "released";
}
}

namespace praxo::contract04 {
DelegationCall::DelegationCall(std::shared_ptr<detail::DelegationCallState> c) : call_(std::move(c)) {}
DelegationCall::~DelegationCall() { release(); }
std::string DelegationCall::dispatch() { return detail::dispatch_call(call_); }
std::string DelegationCall::release() { return detail::release_call(call_); }
bool DelegationCall::pending() const {
    std::lock_guard lock(call_->owner->mutex);
    return call_->pending;
}
bool delegation_limits_from_root(const Json& r, DelegationLimits& out) {
    const auto& l = r.at("limits");
    if (!detail::only_keys(l, {"childRuns","modelCalls","toolCalls"}) || l.size() != 3)
        return false;
    DelegationLimits n;
    if (!detail::int_range(l.at("childRuns"), 0, kDelegationMaxInteger, n.child_runs)
        || !detail::int_range(l.at("modelCalls"), 0, kDelegationMaxInteger, n.model_calls)
        || !detail::int_range(l.at("toolCalls"), 0, kDelegationMaxInteger, n.tool_calls)
        || !detail::int_range(r.at("maxDepth"), 0, kDelegationMaxInteger, n.max_depth))
        return false;
    out = n;
    return true;
}
bool parse_delegation_limits(const std::string& text, DelegationLimits& out) {
    auto r = detail::parse_strict_json(text);
    return r.ok && delegation_limits_from_root(r.root, out);
}
std::string delegation_wire_code(const std::string& reason) {
    if (reason == "cancelled") return "AGENT_CANCELLED";
    if (reason == "scope-denied") return "AGENT_TOOL_NOT_ALLOWED";
    if (reason == "policy-denied") return "AGENT_POLICY_DENIED";
    if (reason == "policy-error") return "AGENT_POLICY_FAILED";
    return "AGENT_INVALID_OPTIONS";
}
}
