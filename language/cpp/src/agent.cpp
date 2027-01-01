#include "praxo/agent.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <future>

#include "execution_internal.hpp"
#include "lifecycle_internal.hpp"
#include "praxo/errors.hpp"

namespace praxo {

namespace {

class ValueTool : public Tool {
public:
    explicit ValueTool(Json value) : value_(std::move(value)) {}
    std::string name() const override { return "interrupt.response"; }
    std::string description() const override { return "interrupt response"; }
    Json invoke(const Json& arguments) override {
        (void)arguments;
        return value_;
    }

private:
    Json value_;
};

struct ToolOutcome {
    ToolCall call;
    Json value = Json(nullptr);
    std::exception_ptr error;
};

}  // namespace

Agent::Agent(AgentOptions options) : options_(std::move(options)) {
    if (options_.require_policy && !options_.policy) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "agent: require policy: policy is required");
    }
    if (options_.require_tool_scope && options_.allowed_tools.empty()) {
        throw PraxoError("AGENT_INVALID_OPTIONS",
                         "agent: require tool scope: allowedTools must not be empty");
    }
}

void ToolRegistry::register_tool(std::shared_ptr<Tool> tool) {
    tools_[tool->name()] = std::move(tool);
}

std::shared_ptr<Tool> ToolRegistry::get(const std::string& name) const {
    auto it = tools_.find(name);
    if (it == tools_.end()) {
        throw PraxoError("TOOL_NOT_FOUND", "tool not found: " + name);
    }
    return it->second;
}

std::vector<ToolSpec> ToolRegistry::specs() const {
    std::vector<ToolSpec> out;
    for (const auto& [name, tool] : tools_) {
        (void)name;
        out.push_back(tool->spec());
    }
    std::sort(out.begin(), out.end(), [](const ToolSpec& left, const ToolSpec& right) {
        return left.name < right.name;
    });
    return out;
}

Response StaticModel::generate(const Request& request) {
    (void)request;
    Response response;
    response.message = assistant_message(content_);
    return response;
}

Response Agent::generate(const Request& request) {
    const auto current = detail::current_lifecycle();
    std::optional<detail::LifecycleContext> attempt_context;
    std::optional<detail::LifecycleScope> attempt_scope;
    if (current) {
        attempt_context = detail::lifecycle_next_attempt(*current, "model");
        attempt_scope.emplace(detail::install_lifecycle(attempt_context));
    }
    const auto& context = attempt_context ? attempt_context : current;
    detail::observe_lifecycle(
        options_.lifecycle,
        detail::make_lifecycle_event(context, LifecycleKind::ModelAttempt,
                                     LifecyclePhase::Start, {}));
    try {
        check_cancelled();
        ModelHandler handler = [this](const Request& value) -> Response {
            if (options_.on_delta) {
                auto delta = options_.on_delta;
                return options_.model->generate_stream(
                    value, [this, delta](const std::string& chunk) {
                        check_cancelled();
                        delta(chunk);
                        check_cancelled();
                    });
            }
            return options_.model->generate(value);
        };
        for (auto it = options_.model_middleware.rbegin();
             it != options_.model_middleware.rend(); ++it) {
            handler = (*it)(handler);
        }
        Response response = handler(request);
        check_cancelled();
        detail::observe_lifecycle(
            options_.lifecycle,
            detail::make_lifecycle_event(context, LifecycleKind::ModelAttempt,
                                         LifecyclePhase::End, {}));
        return response;
    } catch (...) {
        const auto error = std::current_exception();
        detail::observe_lifecycle(
            options_.lifecycle,
            detail::make_lifecycle_event(context, LifecycleKind::ModelAttempt,
                                         LifecyclePhase::End, error));
        throw;
    }
}

Message Agent::invoke_tool(const ToolCall& call, const std::string& run_id,
                           const std::string& session_id) {
    auto [tool, active] = prepare_tool(call, run_id, session_id);
    return execute_tool(tool, active);
}

void Agent::invoke_tools(const std::vector<ToolCall>& calls,
                         const std::string& run_id,
                         const std::string& session_id, int step,
                         std::vector<ToolCall>& effective_calls,
                         std::vector<Message>& tool_messages) {
    auto base_context = detail::current_lifecycle();
    if (!base_context) {
        detail::LifecycleContext fallback;
        fallback.run_id = run_id;
        fallback.root_run_id = run_id;
        fallback.session_id = session_id;
        base_context = fallback;
    }
    std::vector<std::pair<std::shared_ptr<Tool>, ToolCall>> prepared;
    std::vector<detail::LifecycleContext> action_contexts;
    prepared.reserve(calls.size());
    action_contexts.reserve(calls.size());
    for (std::size_t index = 0; index < calls.size(); ++index) {
        const std::string action_id = run_id + ":tool:" +
            std::to_string(step) + ":" + std::to_string(index);
        const auto action_context =
            detail::lifecycle_with_action(*base_context, action_id);
        auto action_scope = detail::install_lifecycle(action_context);
        prepared.push_back(
            prepare_tool(calls[index], run_id, session_id));
        action_contexts.push_back(action_context);
    }
    for (const auto& item : prepared) {
        Json data = Json::object();
        data["status"] = "start";
        data["name"] = item.second.name;
        data["arguments"] = item.second.arguments;
        emit_stream(run_id, session_id, "tasks", step, data);
    }
    for (const auto& context : action_contexts) {
        detail::observe_lifecycle(
            options_.lifecycle,
            detail::make_lifecycle_event(context, LifecycleKind::ToolAction,
                                         LifecyclePhase::Start, {}));
    }

    const auto lifecycle_observer = options_.lifecycle;
    std::vector<ToolOutcome> outcomes;
    outcomes.reserve(prepared.size());
    int limit = std::max(1, options_.max_parallel_tools);
    for (std::size_t start = 0; start < prepared.size();
         start += static_cast<std::size_t>(limit)) {
        try {
            check_cancelled();
        } catch (...) {
            std::exception_ptr cancelled = std::current_exception();
            for (std::size_t index = start; index < prepared.size(); ++index) {
                ToolOutcome outcome;
                outcome.call = prepared[index].second;
                outcome.error = cancelled;
                outcomes.push_back(std::move(outcome));
            }
            break;
        }
        std::size_t end =
            std::min(prepared.size(), start + static_cast<std::size_t>(limit));
        if (limit <= 1) {
            for (std::size_t index = start; index < end; ++index) {
                ToolOutcome outcome;
                outcome.call = prepared[index].second;
                const auto attempt_context = detail::lifecycle_next_attempt(
                    action_contexts[index], "tool");
                auto attempt_scope =
                    detail::install_lifecycle(attempt_context);
                detail::observe_lifecycle(
                    lifecycle_observer,
                    detail::make_lifecycle_event(
                        attempt_context, LifecycleKind::ToolAttempt,
                        LifecyclePhase::Start, {}));
                try {
                    check_cancelled();
                    outcome.value =
                        prepared[index].first->invoke(outcome.call.arguments);
                    check_cancelled();
                } catch (...) {
                    outcome.error = std::current_exception();
                }
                detail::observe_lifecycle(
                    lifecycle_observer,
                    detail::make_lifecycle_event(
                        attempt_context, LifecycleKind::ToolAttempt,
                        LifecyclePhase::End, outcome.error));
                outcomes.push_back(std::move(outcome));
            }
            continue;
        }
        std::vector<std::future<ToolOutcome>> futures;
        futures.reserve(end - start);
        const auto snapshot = detail::capture_deadline();
        const auto correlation = current_correlation();
        const auto cancellation = options_.cancellation;
        for (std::size_t index = start; index < end; ++index) {
            auto tool = prepared[index].first;
            auto call = prepared[index].second;
            auto action_context = action_contexts[index];
            futures.push_back(std::async(
                std::launch::async,
                [tool, call, snapshot, correlation, cancellation,
                 lifecycle_observer, action_context]() mutable {
                    auto scope = detail::install_deadline(snapshot);
                    (void)scope;
                    auto correlation_scope =
                        detail::install_correlation(correlation);
                    (void)correlation_scope;
                    const auto attempt_context =
                        detail::lifecycle_next_attempt(action_context, "tool");
                    auto attempt_scope =
                        detail::install_lifecycle(attempt_context);
                    detail::observe_lifecycle(
                        lifecycle_observer,
                        detail::make_lifecycle_event(
                            attempt_context, LifecycleKind::ToolAttempt,
                            LifecyclePhase::Start, {}));
                    ToolOutcome outcome;
                    outcome.call = call;
                    try {
                        if (deadline_expired()) {
                            throw PraxoError("AGENT_DEADLINE_EXCEEDED",
                                             "agent: execution deadline exceeded");
                        }
                        if (cancellation && cancellation()) {
                            throw PraxoError("AGENT_CANCELLED", "run cancelled");
                        }
                        outcome.value = tool->invoke(call.arguments);
                        if (deadline_expired()) {
                            throw PraxoError("AGENT_DEADLINE_EXCEEDED",
                                             "agent: execution deadline exceeded");
                        }
                        if (cancellation && cancellation()) {
                            throw PraxoError("AGENT_CANCELLED", "run cancelled");
                        }
                    } catch (...) {
                        outcome.error = std::current_exception();
                    }
                    detail::observe_lifecycle(
                        lifecycle_observer,
                        detail::make_lifecycle_event(
                            attempt_context, LifecycleKind::ToolAttempt,
                            LifecyclePhase::End, outcome.error));
                    return outcome;
                }));
        }
        for (auto& future : futures) outcomes.push_back(future.get());
    }

    for (const auto& item : prepared) effective_calls.push_back(item.second);

    std::exception_ptr first_error;
    std::vector<std::exception_ptr> observation_errors;
    for (std::size_t index = 0; index < outcomes.size(); ++index) {
        const auto& outcome = outcomes[index];
        if (index < action_contexts.size()) {
            detail::observe_lifecycle(
                lifecycle_observer,
                detail::make_lifecycle_event(
                    action_contexts[index], LifecycleKind::ToolAction,
                    LifecyclePhase::End, outcome.error));
        }
        Json data = Json::object();
        data["status"] = "end";
        data["name"] = outcome.call.name;
        if (outcome.error) {
            data["error"] = "failed";
        } else {
            data["result"] = outcome.value;
        }
        try {
            emit_stream(run_id, session_id, "tasks", step, data);
        } catch (...) {
            observation_errors.push_back(std::current_exception());
        }
        if (options_.on_tool_result) {
            try {
                options_.on_tool_result(outcome.call, outcome.value, outcome.error);
            } catch (...) {
                observation_errors.push_back(std::current_exception());
            }
        }
        if (outcome.error) {
            if (!first_error) {
                first_error = outcome.error;
            } else {
                first_error = attach_secondary(first_error, outcome.error);
            }
        }
    }
    if (first_error) {
        for (const auto& observation : observation_errors) {
            first_error = attach_secondary(first_error, observation);
        }
        std::rethrow_exception(first_error);
    }
    if (!observation_errors.empty()) {
        std::exception_ptr primary = observation_errors.front();
        for (size_t index = 1; index < observation_errors.size(); ++index) {
            primary = attach_secondary(primary, observation_errors[index]);
        }
        std::rethrow_exception(primary);
    }
    for (const auto& outcome : outcomes) {
        tool_messages.push_back(tool_message(outcome.value.dump(), outcome.call.id));
    }
}

std::pair<std::shared_ptr<Tool>, ToolCall> Agent::prepare_tool(
    const ToolCall& call, const std::string& run_id,
    const std::string& session_id) {
    check_cancelled();
    const std::string original_name = call.name;
    const Json original_arguments = call.arguments;
    if (!allowed(original_name)) {
        throw PraxoError("AGENT_TOOL_NOT_ALLOWED",
                         "agent: tool " + original_name + " is not allowed");
    }
    Action action;
    action.kind = "tool.invoke";
    action.session_id = session_id;
    action.tool_name = original_name;
    action.arguments = original_arguments;
    authorize(action);
    ToolCall active = call;
    for (const auto& middleware : options_.middleware) {
        if (middleware.before_tool) active = middleware.before_tool(active);
    }
    if (!allowed(active.name)) {
        throw PraxoError("AGENT_TOOL_NOT_ALLOWED",
                         "agent: tool " + active.name + " is not allowed");
    }
    if (auto value = apply_interrupt(active, run_id, session_id)) {
        return {std::make_shared<ValueTool>(*value), active};
    }
    if (active.name != original_name || active.arguments != original_arguments) {
        Action final_action;
        final_action.kind = "tool.invoke";
        final_action.session_id = session_id;
        final_action.tool_name = active.name;
        final_action.arguments = active.arguments;
        authorize(final_action);
    }
    if (!options_.tools) {
        throw PraxoError("TOOL_NOT_FOUND", "tool is not registered");
    }
    auto tool = options_.tools->get(active.name);
    Json data = Json::object();
    data["name"] = active.name;
    data["arguments"] = active.arguments;
    emit("tool.call", session_id, run_id, data);
    return {tool, active};
}

std::optional<Json> Agent::apply_interrupt(ToolCall& call,
                                           const std::string& run_id,
                                           const std::string& session_id) {
    if (std::find(options_.interrupt_on.begin(), options_.interrupt_on.end(),
                  call.name) == options_.interrupt_on.end()) {
        return std::nullopt;
    }
    if (!options_.on_interrupt_decision && !options_.on_interrupt) {
        throw PraxoError("AGENT_INTERRUPT_UNHANDLED",
                         "agent: approval handler not configured");
    }
    Json data = Json::object();
    data["name"] = call.name;
    data["arguments"] = call.arguments;
    emit("tool.interrupt", session_id, run_id, data);
    Interrupt interrupt{run_id, session_id, call};
    if (options_.on_interrupt_decision) {
        InterruptDecision decision = options_.on_interrupt_decision(interrupt);
        switch (decision.action) {
            case InterruptAction::Approve:
                return std::nullopt;
            case InterruptAction::Edit:
                if (decision.arguments.is_null()) {
                    throw PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                                     "agent: edit requires arguments");
                }
                call.arguments = decision.arguments;
                return std::nullopt;
            case InterruptAction::Reject:
                throw PraxoError("AGENT_APPROVAL_DENIED",
                                 "agent: tool call denied by approval: " +
                                     call.name + ": " + decision.reason);
            case InterruptAction::Respond:
                return decision.response;
        }
    }
    if (!options_.on_interrupt(interrupt)) {
        throw PraxoError("AGENT_APPROVAL_DENIED",
                         "agent: tool call denied by approval: " + call.name);
    }
    return std::nullopt;
}

Message Agent::execute_tool(const std::shared_ptr<Tool>& tool,
                            const ToolCall& call) {
    Json result = tool->invoke(call.arguments);
    return tool_message(result.dump(), call.id);
}

void Agent::check_cancelled() const {
    if (deadline_expired()) {
        throw PraxoError("AGENT_DEADLINE_EXCEEDED",
                         "agent: execution deadline exceeded");
    }
    if (options_.cancellation && options_.cancellation()) {
        throw PraxoError("AGENT_CANCELLED", "run cancelled");
    }
}

void Agent::record_outcome(const std::string& run_id,
                           const std::string& session_id,
                           const std::string& state,
                           const std::string& reason) const {
    if (!options_.outcome_ledger) return;
    OutcomeRecord record;
    record.run_id = run_id;
    record.session_id = session_id;
    record.state = state;
    record.reason = reason;
    record.effect_certainty = EffectCertainty::Unknown;
    record.retry_authorized = false;
    options_.outcome_ledger.record_outcome(record);
}

void Agent::emit_stream(const std::string& run_id,
                        const std::string& session_id, const std::string& kind,
                        int step, const Json& data) const {
    if (!options_.on_stream) return;
    StreamPart part;
    part.run_id = run_id;
    part.session_id = session_id;
    part.kind = kind;
    part.step = step;
    part.data = data;
    options_.on_stream(part);
}

bool Agent::allowed(const std::string& name) const {
    if (options_.allowed_tools.empty()) return true;
    for (const auto& item : options_.allowed_tools) {
        if (item == name) return true;
    }
    return false;
}

void Agent::before_run(const std::string& run_id, const std::string& prompt,
                       std::vector<size_t>& entered) {
    for (size_t index = 0; index < options_.middleware.size(); ++index) {
        entered.push_back(index);
        const auto& middleware = options_.middleware[index];
        if (middleware.before_run) middleware.before_run(run_id, prompt);
    }
}

std::vector<std::exception_ptr> Agent::after_run(
    const std::vector<size_t>& entered, const RunResult* result,
    const std::string* error) {
    std::vector<std::exception_ptr> errors;
    for (size_t index : entered) {
        if (index >= options_.middleware.size()) continue;
        const auto& middleware = options_.middleware[index];
        if (!middleware.after_run) continue;
        try {
            middleware.after_run(result, error);
        } catch (...) {
            errors.push_back(std::current_exception());
        }
    }
    return errors;
}

void Agent::authorize(const Action& action) const {
    if (!options_.policy) {
        check_cancelled();
        return;
    }
    const auto current = detail::current_lifecycle();
    std::optional<detail::LifecycleContext> policy_context;
    std::optional<detail::LifecycleScope> policy_scope;
    if (current) {
        policy_context = detail::lifecycle_next_attempt(*current, "policy");
        policy_scope.emplace(detail::install_lifecycle(policy_context));
    }
    const auto& context = policy_context ? policy_context : current;
    detail::observe_lifecycle(
        options_.lifecycle,
        detail::make_lifecycle_event(context, LifecycleKind::Policy,
                                     LifecyclePhase::Start, {}));
    try {
        check_cancelled();
        Decision decision;
        try {
            decision = options_.policy(action);
        } catch (const PraxoError&) {
            throw;
        } catch (const std::exception& error) {
            PraxoError failure("AGENT_POLICY_FAILED", error.what());
            failure.add_secondary(std::current_exception());
            throw failure;
        } catch (...) {
            throw PraxoError("AGENT_POLICY_FAILED", "policy backend failed");
        }
        check_cancelled();
        if (!decision.allowed) {
            throw PraxoError("AGENT_POLICY_DENIED", "policy denied the action");
        }
        detail::observe_lifecycle(
            options_.lifecycle,
            detail::make_lifecycle_event(context, LifecycleKind::Policy,
                                         LifecyclePhase::End, {}));
    } catch (...) {
        const auto error = std::current_exception();
        detail::observe_lifecycle(
            options_.lifecycle,
            detail::make_lifecycle_event(context, LifecycleKind::Policy,
                                         LifecyclePhase::End, error));
        throw;
    }
}

void Agent::emit(const std::string& type, const std::string& session_id,
                 const std::string& run_id, const Json& data) const {
    if (!options_.events) return;
    Event event;
    event.type = type;
    event.session_id = session_id;
    event.run_id = run_id;
    event.data = data;
    options_.events->emit(event);
}

RunResult run_agent(AgentOptions options, const Session& session, const std::string& prompt) {
    return Agent(std::move(options)).run(session, prompt);
}

}  // namespace praxo
