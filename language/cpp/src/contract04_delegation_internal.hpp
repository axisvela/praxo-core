#pragma once
#include "praxo/contract04_delegation.hpp"
#include <condition_variable>
#include <deque>
#include <mutex>
#include <set>
#include <thread>

namespace praxo::contract04::detail {
struct DelegationNodeState {
    std::string id, parent, prompt, status = "queued", output, error;
    int depth = 0;
    bool cancelled = false;
    bool policy_error = false;
    std::set<std::string> tools, delegable, denied;
    std::vector<DelegationPolicy> policies;
};
struct DelegationCallState {
    std::shared_ptr<DelegationState> owner;
    std::shared_ptr<DelegationNodeState> node;
    std::string key, unit, tool;
    Json arguments;
    bool pending = true;
};
struct DelegationState {
    std::recursive_mutex mutex;
    std::condition_variable_any changed;
    DelegationRootConfig config;
    DelegationUsage usage;
    std::map<std::string, std::shared_ptr<DelegationNodeState>> nodes;
    std::map<std::string, std::shared_ptr<DelegationCallState>> reservations;
    std::set<std::string> used;
    std::map<std::string, std::shared_ptr<Tool>> tools;
    std::deque<std::shared_ptr<DelegationNodeState>> queue;
    std::vector<std::thread> workers;
    bool closing = false;
    int capacity = 64, active_workers = 0;
    unsigned long long sequence = 0;
    std::function<void()> before_claim;
};
std::string authorize_locked(DelegationState& s, const std::shared_ptr<DelegationNodeState>& n,
                             const std::string& unit, const std::string& tool, const Json& args);
std::pair<std::shared_ptr<DelegationCallState>, std::string> reserve_locked(
    const std::shared_ptr<DelegationState>& s, const std::shared_ptr<DelegationNodeState>& n,
    const std::string& unit, const std::string& tool, const Json& args, const std::string& key);
std::string dispatch_call(const std::shared_ptr<DelegationCallState>& call);
std::string release_call(const std::shared_ptr<DelegationCallState>& call);
RunResult run_node(const std::shared_ptr<DelegationState>& s,
                   const std::shared_ptr<DelegationNodeState>& n, const std::string& prompt);
void worker(const std::shared_ptr<DelegationState>& s);
}
