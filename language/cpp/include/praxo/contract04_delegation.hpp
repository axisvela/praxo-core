#pragma once

#include <memory>
#include <string>
#include <vector>
#include <functional>

#include "praxo/agent.hpp"

namespace praxo::contract04 {

inline constexpr long long kDelegationMaxInteger = 2147483647LL;

struct DelegationLimits {
    long long child_runs = -1;
    long long model_calls = -1;
    long long tool_calls = -1;
    long long max_depth = -1;
};

using DelegationPolicy = std::function<Decision(const Action&)>;

struct DelegationRootConfig {
    DelegationLimits limits;
    std::vector<std::string> tools;
    std::vector<std::string> delegable;
    std::vector<std::string> ceiling;
    std::vector<std::string> denied_tools;
    bool policy_error = false;
    int max_steps = 8;
    std::shared_ptr<Model> model;
    std::shared_ptr<ToolRegistry> tool_registry;
    std::function<std::shared_ptr<Tool>(const std::string&)> tool_resolver;
    DelegationPolicy policy;
    std::vector<Middleware> middleware;
    std::vector<std::string> interrupt_on;
    std::function<InterruptDecision(const Interrupt&)> on_interrupt_decision;
};

struct DelegationTaskInfo {
    std::string id;
    std::string status;
    std::string output;
    std::string error;
};

struct DelegationUsage {
    long long child_runs = 0;
    long long model_calls = 0;
    long long tool_calls = 0;
    long long effects = 0;
};

namespace detail {
struct DelegationState;
struct DelegationNodeState;
struct DelegationCallState;
}

class DelegationHandle {
public:
    int depth() const;
    bool cancelled() const;
    std::string id() const;

private:
    friend class DelegationManager;
    DelegationHandle(std::shared_ptr<detail::DelegationState> state,
                     std::shared_ptr<detail::DelegationNodeState> node);
    std::shared_ptr<detail::DelegationState> state_;
    std::shared_ptr<detail::DelegationNodeState> node_;
};

class DelegationCall {
public:
    ~DelegationCall();
    DelegationCall(const DelegationCall&) = delete;
    DelegationCall& operator=(const DelegationCall&) = delete;

    std::string dispatch();
    std::string release();
    bool pending() const;

private:
    friend class DelegationManager;
    explicit DelegationCall(std::shared_ptr<detail::DelegationCallState> call);
    std::shared_ptr<detail::DelegationCallState> call_;
};

struct DelegationLaunchResult {
    std::shared_ptr<DelegationHandle> handle;
    std::string outcome;

    bool ok() const noexcept { return handle != nullptr; }
};

struct DelegationReserveResult {
    std::shared_ptr<DelegationCall> call;
    std::string outcome;

    bool ok() const noexcept { return call != nullptr; }
};

class DelegationManager {
public:
    DelegationManager(const DelegationRootConfig& config, int workers = 4,
                      int capacity = 64,
                      std::function<void()> before_claim = nullptr);
    ~DelegationManager();
    DelegationManager(const DelegationManager&) = delete;
    DelegationManager& operator=(const DelegationManager&) = delete;

    std::shared_ptr<DelegationHandle> root() const;
    bool owns(const std::shared_ptr<DelegationHandle>& handle) const;
    DelegationLaunchResult launch(
        const std::shared_ptr<DelegationHandle>& parent,
        const std::string& prompt, const std::vector<std::string>& tools,
        const std::vector<std::string>& denied_tools = {},
        DelegationPolicy additional_policy = nullptr,
        const std::string& id = "");
    DelegationLaunchResult launch_json(
        const std::shared_ptr<DelegationHandle>& parent,
        const std::string& json_text);
    std::shared_ptr<DelegationHandle> launch_or_throw(
        const std::shared_ptr<DelegationHandle>& parent,
        const std::string& prompt, const std::vector<std::string>& tools,
        const std::vector<std::string>& denied_tools = {},
        DelegationPolicy additional_policy = nullptr);

    std::string cancel(const std::shared_ptr<DelegationHandle>& node);
    std::string wait(const std::shared_ptr<DelegationHandle>& node,
                     int timeout_ms, DelegationTaskInfo& out);
    bool close(int timeout_ms = 5000);

    std::string authorize(const std::shared_ptr<DelegationHandle>& node,
                          const std::string& unit_or_kind,
                          const std::string& tool = "",
                          const Json& arguments = Json::object());
    DelegationReserveResult reserve(
        const std::shared_ptr<DelegationHandle>& node,
        const std::string& unit, const std::string& tool = "",
        const Json& arguments = Json::object(),
        const std::string& reservation_key = "");
    std::string dispatch(const std::shared_ptr<DelegationCall>& call);
    std::string release(const std::shared_ptr<DelegationCall>& call);

    DelegationUsage usage() const;
private:
    std::shared_ptr<detail::DelegationState> state_;
};

bool parse_delegation_limits(const std::string& json_text,
                             DelegationLimits& out);
bool delegation_limits_from_root(const Json& root, DelegationLimits& out);
std::string delegation_wire_code(const std::string& reason);

}
