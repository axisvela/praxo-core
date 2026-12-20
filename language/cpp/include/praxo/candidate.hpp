#pragma once

#include <exception>
#include <functional>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include "praxo/agent.hpp"
#include "praxo/errors.hpp"

namespace praxo::candidate {

inline constexpr const char* kTargetSpecVersion = "0.3.0";

using praxo::CallbackOutcomeLedger;
using praxo::DeadlineScope;
using praxo::EffectCertainty;
using praxo::MemoryOutcomeLedger;
using praxo::OutcomeLedger;
using praxo::OutcomeLedgerOption;
using praxo::OutcomeRecord;
using praxo::current_deadline;
using praxo::deadline_active;
using praxo::deadline_expired;
using praxo::deadline_owned;
using praxo::deadline_remaining;
using praxo::enter_deadline;
using praxo::remaining_time;
using praxo::validate_outcome_record;

class ExecutionFailure : public PraxoError {
public:
    ExecutionFailure(std::string code, std::string category, std::string operation,
                     std::exception_ptr cause = nullptr);

    const std::string& category() const noexcept { return category_; }
    const std::string& operation() const noexcept { return operation_; }
    std::exception_ptr cause() const noexcept { return cause_; }
    Json projection() const;

private:
    std::string category_;
    std::string operation_;
    std::exception_ptr cause_;
};

enum class ExecutionState { Succeeded, Failed, Cancelled };

struct ExecutionOutcome {
    ExecutionState state = ExecutionState::Failed;
    std::string code;
    std::string category;
    std::string operation;
    EffectCertainty effects = EffectCertainty::Unknown;
    bool evidence_verified = false;

    bool retry_authorized() const noexcept {
        return effects == EffectCertainty::NoEffect && evidence_verified;
    }
};

ExecutionOutcome outcome_of(const ExecutionFailure& failure);
ExecutionOutcome outcome_with_effects(const ExecutionFailure& failure,
                                      EffectCertainty effects,
                                      bool evidence_verified);

bool metric_label_allowed(const std::string& label);
Json metric_labels(const ExecutionFailure& failure);
Json bounded_metric_labels(const Json& labels);

enum class Boundary {
    RunValidate,
    RunExecute,
    PolicyAuthorize,
    ToolAuthorize,
    ApprovalDecide,
    ModelGenerate,
    ModelStream,
    ToolResolve,
    ToolValidate,
    ToolInvoke,
    ToolResult,
    ContextPrepare,
    MiddlewareInvoke,
    HookInvoke,
    SinkEmit,
    StreamDeliver,
    RunCleanup,
};

const char* boundary_name(Boundary boundary);
ExecutionFailure classify(std::exception_ptr error, Boundary boundary);

namespace detail {

template <typename Fn>
decltype(auto) call(Boundary boundary, Fn&& fn) {
    try {
        return std::forward<Fn>(fn)();
    } catch (const ExecutionFailure&) {
        throw;
    } catch (...) {
        throw classify(std::current_exception(), boundary);
    }
}

}

class StreamingModel : public Model {
public:
    virtual Response generate_stream(
        const Request& request,
        const std::function<void(const std::string&)>& on_delta) override = 0;
};

class ExecutionControls {
public:
    explicit ExecutionControls(
        std::optional<std::vector<std::string>> tool_scope = std::nullopt,
        bool allow_without_policy = false,
        bool allow_all_registered_tools = false);

    const std::optional<std::vector<std::string>>& tool_scope() const noexcept {
        return tool_scope_;
    }
    bool allow_without_policy() const noexcept { return allow_without_policy_; }
    bool allow_all_registered_tools() const noexcept {
        return allow_all_registered_tools_;
    }

private:
    std::optional<std::vector<std::string>> tool_scope_;
    bool allow_without_policy_ = false;
    bool allow_all_registered_tools_ = false;
};

class Runner {
public:
    Runner(AgentOptions options, ExecutionControls controls);

    RunResult run(const Session& session, const std::string& prompt);
    RunResult run_stream(const Session& session, const std::string& prompt,
                         std::function<void(const std::string&)> on_delta);

    AgentOptions& options() noexcept { return options_; }
    const AgentOptions& options() const noexcept { return options_; }
    const ExecutionControls& controls() const noexcept { return controls_; }
    const std::vector<std::string>& scope() const noexcept { return scope_; }

private:
    AgentOptions prepare(
        const std::function<void(const std::string&)>* on_delta_override);

    AgentOptions options_;
    ExecutionControls controls_;
    std::vector<std::string> scope_;
    std::vector<std::string> bound_names_;
    bool has_tools_ = false;
    std::shared_ptr<ToolRegistry> frozen_tools_;
};

}
