#include "praxo/agent.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <future>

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
    ModelHandler handler = [this](const Request& value) -> Response {
        if (options_.on_delta) {
            return options_.model->generate_stream(value, options_.on_delta);
        }
        return options_.model->generate(value);
    };
    for (auto it = options_.model_middleware.rbegin();
         it != options_.model_middleware.rend(); ++it) {
        handler = (*it)(handler);
    }
    return handler(request);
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
    std::vector<std::pair<std::shared_ptr<Tool>, ToolCall>> prepared;
    prepared.reserve(calls.size());
    for (const auto& call : calls) {
        prepared.push_back(prepare_tool(call, run_id, session_id));
    }
    for (const auto& item : prepared) {
        Json data = Json::object();
        data["status"] = "start";
        data["name"] = item.second.name;
        data["arguments"] = item.second.arguments;
        emit_stream(run_id, session_id, "tasks", step, data);
    }

    std::vector<ToolOutcome> outcomes;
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
                try {
                    outcome.value =
                        prepared[index].first->invoke(outcome.call.arguments);
                } catch (...) {
                    outcome.error = std::current_exception();
                }
                outcomes.push_back(std::move(outcome));
            }
            continue;
        }
        std::vector<std::future<ToolOutcome>> futures;
        futures.reserve(end - start);
        for (std::size_t index = start; index < end; ++index) {
            auto tool = prepared[index].first;
            auto call = prepared[index].second;
            futures.push_back(std::async(
                std::launch::async, [tool, call]() mutable {
                    ToolOutcome outcome;
                    outcome.call = call;
                    try {
                        outcome.value = tool->invoke(call.arguments);
                    } catch (...) {
                        outcome.error = std::current_exception();
                    }
                    return outcome;
                }));
        }
        for (auto& future : futures) outcomes.push_back(future.get());
    }

    for (const auto& item : prepared) effective_calls.push_back(item.second);

    std::exception_ptr first_error;
    std::exception_ptr observation_error;
    for (const auto& outcome : outcomes) {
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
            if (!observation_error) observation_error = std::current_exception();
        }
        if (options_.on_tool_result) {
            try {
                options_.on_tool_result(outcome.call, outcome.value, outcome.error);
            } catch (...) {
                if (!observation_error) observation_error = std::current_exception();
            }
        }
        if (outcome.error && !first_error) first_error = outcome.error;
    }
    if (first_error) std::rethrow_exception(first_error);
    if (observation_error) std::rethrow_exception(observation_error);
    for (const auto& outcome : outcomes) {
        tool_messages.push_back(tool_message(outcome.value.dump(), outcome.call.id));
    }
}

std::pair<std::shared_ptr<Tool>, ToolCall> Agent::prepare_tool(
    const ToolCall& call, const std::string& run_id,
    const std::string& session_id) {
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
    if (options_.cancellation && options_.cancellation()) {
        throw PraxoError("AGENT_CANCELLED", "run cancelled");
    }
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

std::exception_ptr Agent::after_run(const std::vector<size_t>& entered,
                                    const RunResult* result,
                                    const std::string* error) {
    std::exception_ptr first;
    for (size_t index : entered) {
        if (index >= options_.middleware.size()) continue;
        const auto& middleware = options_.middleware[index];
        if (!middleware.after_run) continue;
        try {
            middleware.after_run(result, error);
        } catch (...) {
            if (!first) first = std::current_exception();
        }
    }
    return first;
}

void Agent::authorize(const Action& action) const {
    if (!options_.policy) return;
    Decision decision = options_.policy(action);
    if (!decision.allowed) {
        throw PraxoError("AGENT_POLICY_DENIED", "policy denied the action");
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

RunResult Agent::run(const Session& session, const std::string& prompt) {
    int max_steps = options_.max_steps > 0 ? options_.max_steps : 8;
    auto millis = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    static std::atomic<unsigned long long> run_sequence{0};
    std::string run_id = "run-" + std::to_string(millis) + "-" +
        std::to_string(run_sequence.fetch_add(1) + 1);
    std::vector<Message> messages = session.messages;
    if (!options_.system_prompt.empty()) {
        messages.insert(messages.begin(), text_message(SYSTEM, options_.system_prompt));
    }
    messages.push_back(text_message(USER, prompt));
    Usage usage;
    std::vector<size_t> entered;
    try {
        before_run(run_id, prompt, entered);
    } catch (const std::exception& error) {
        const std::string message = error.what();
        (void)after_run(entered, nullptr, &message);
        throw;
    }
    bool after_run_invoked = false;
    try {
        emit("run.started", session.id, run_id);
        emit_stream(run_id, session.id, "values", 0, Json(prompt));
        for (int step = 1; step <= max_steps; ++step) {
            check_cancelled();
            Action action;
            action.kind = "model.generate";
            action.session_id = session.id;
            authorize(action);
            if (options_.context) {
                auto [compacted, ok] = options_.context->compact(messages);
                if (!ok) throw PraxoError("AGENT_CONTEXT_BUDGET", "context budget");
                messages = std::move(compacted);
            }
            Request request;
            request.messages = messages;
            if (options_.tools) request.tools = options_.tools->specs();
            Response response = generate(request);
            check_cancelled();
            usage = usage.plus(response.usage);
            if (options_.max_tokens > 0 &&
                usage.input_tokens + usage.output_tokens > options_.max_tokens) {
                throw PraxoError("AGENT_MAX_TOKENS", "token budget");
            }
            messages.push_back(response.message);
            if (response.message.tool_calls.empty()) {
                RunResult result{run_id, response.message.content.value_or(""), step, usage};
                emit_stream(run_id, session.id, "messages", step,
                            Json(response.message.content.value_or("")));
                after_run_invoked = true;
                if (auto cleanup = after_run(entered, &result, nullptr)) {
                    std::rethrow_exception(cleanup);
                }
                check_cancelled();
                emit("run.completed", session.id, run_id);
                return result;
            }
            std::size_t assistant_index = messages.size() - 1;
            std::vector<ToolCall> effective_calls;
            std::vector<Message> tool_messages;
            invoke_tools(response.message.tool_calls, run_id, session.id, step,
                         effective_calls, tool_messages);
            messages[assistant_index].tool_calls = std::move(effective_calls);
            messages.insert(messages.end(), tool_messages.begin(),
                            tool_messages.end());
        }
        throw PraxoError("AGENT_MAX_STEPS", "maximum steps");
    } catch (const std::exception& error) {
        if (!after_run_invoked) {
            const std::string message = error.what();
            (void)after_run(entered, nullptr, &message);
        }
        const auto* praxo = dynamic_cast<const PraxoError*>(&error);
        if (praxo && praxo->code() == "AGENT_CANCELLED") {
            try {
                Json status = Json::object();
                status["status"] = "cancelled";
                status["reason"] = "AGENT_CANCELLED";
                emit_stream(run_id, session.id, "values", 0, status);
            } catch (...) {
            }
        }
        Json data = Json::object();
        data["error"] = error.what();
        try {
            emit("run.failed", session.id, run_id, data);
        } catch (...) {
            // event sinks must not mask the run error
        }
        throw;
    }
}

RunResult run_agent(AgentOptions options, const Session& session, const std::string& prompt) {
    return Agent(std::move(options)).run(session, prompt);
}

}  // namespace praxo
