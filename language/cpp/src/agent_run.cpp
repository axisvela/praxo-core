#include "praxo/agent.hpp"

#include <atomic>
#include <chrono>

#include "praxo/errors.hpp"
#include "execution_internal.hpp"

namespace praxo {

namespace {

std::string exception_message(const std::exception_ptr& error) {
    if (!error) return "";
    try {
        std::rethrow_exception(error);
    } catch (const std::exception& failure) {
        return failure.what();
    } catch (...) {
        return "<unknown>";
    }
}

std::string exception_code(const std::exception_ptr& error) {
    if (!error) return "";
    try {
        std::rethrow_exception(error);
    } catch (const PraxoError& failure) {
        return failure.code();
    } catch (...) {
        return "";
    }
}

bool cancellation_code(const std::string& code) {
    return code == "AGENT_CANCELLED" || code == "AGENT_ABORTED";
}

std::exception_ptr deadline_error() {
    return std::make_exception_ptr(PraxoError(
        "AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded"));
}

std::exception_ptr map_deadline_error(std::exception_ptr error) {
    if (!deadline_expired()) return error;
    if (!cancellation_code(exception_code(error))) return error;
    std::exception_ptr mapped = deadline_error();
    return attach_secondary(mapped, error);
}

std::string outcome_reason(const std::exception_ptr& error,
                           const std::string& cancelled_reason) {
    if (!cancelled_reason.empty()) return cancelled_reason;
    const std::string code = exception_code(error);
    if (!code.empty()) return code;
    return "EXECUTION_INTERNAL";
}

}  // namespace

RunResult Agent::run(const Session& session, const std::string& prompt) {
    if (options_.deadline && options_.deadline->count() <= 0) {
        throw PraxoError("AGENT_DEADLINE_EXCEEDED",
                         "agent: execution deadline exceeded");
    }
    std::optional<DeadlineScope> deadline_scope;
    if (options_.deadline) {
        deadline_scope.emplace(enter_deadline(*options_.deadline));
    }
    int max_steps = options_.max_steps > 0 ? options_.max_steps : 8;
    auto millis = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    static std::atomic<unsigned long long> run_sequence{0};
    std::string run_id = "run-" + std::to_string(millis) + "-" +
        std::to_string(run_sequence.fetch_add(1) + 1);
    auto correlation_scope = detail::enter_correlation(run_id, session.id);
    (void)correlation_scope;
    std::vector<Message> messages = session.messages;
    if (!options_.system_prompt.empty()) {
        messages.insert(messages.begin(), text_message(SYSTEM, options_.system_prompt));
    }
    messages.push_back(text_message(USER, prompt));
    Usage usage;
    std::vector<size_t> entered;
    try {
        before_run(run_id, prompt, entered);
    } catch (...) {
        std::exception_ptr primary = std::current_exception();
        const std::string message = exception_message(primary);
        for (const auto& cleanup : after_run(entered, nullptr, &message)) {
            primary = attach_secondary(primary, cleanup);
        }
        std::rethrow_exception(primary);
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
                auto cleanup_errors = after_run(entered, &result, nullptr);
                if (!cleanup_errors.empty()) {
                    std::exception_ptr primary = cleanup_errors.front();
                    for (size_t index = 1; index < cleanup_errors.size(); ++index) {
                        primary = attach_secondary(primary, cleanup_errors[index]);
                    }
                    std::rethrow_exception(primary);
                }
                check_cancelled();
                emit("run.completed", session.id, run_id);
                try {
                    record_outcome(run_id, session.id, "succeeded", "OK");
                } catch (...) {
                    result.secondary_errors.push_back(std::current_exception());
                }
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
    } catch (...) {
        std::exception_ptr primary = map_deadline_error(std::current_exception());
        if (!after_run_invoked) {
            const std::string message = exception_message(primary);
            for (const auto& cleanup : after_run(entered, nullptr, &message)) {
                primary = attach_secondary(primary, cleanup);
            }
        }
        const std::string code = exception_code(primary);
        if (cancellation_code(code)) {
            try {
                Json status = Json::object();
                status["status"] = "cancelled";
                status["reason"] = code;
                emit_stream(run_id, session.id, "values", 0, status);
            } catch (...) {
                primary = attach_secondary(primary, std::current_exception());
            }
        }
        Json data = Json::object();
        data["error"] = exception_message(primary);
        try {
            emit("run.failed", session.id, run_id, data);
        } catch (...) {
            primary = attach_secondary(primary, std::current_exception());
        }
        const bool cancelled = cancellation_code(code);
        const std::string state = cancelled ? "cancelled" : "failed";
        const std::string reason = outcome_reason(
            primary, cancelled ? code : std::string());
        try {
            record_outcome(run_id, session.id, state, reason);
        } catch (...) {
            primary = attach_secondary(primary, std::current_exception());
        }
        std::rethrow_exception(primary);
    }
}

}  // namespace praxo
