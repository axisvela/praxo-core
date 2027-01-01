#include "lifecycle_internal.hpp"

#include <chrono>
#include <utility>

#include "praxo/errors.hpp"

namespace praxo::detail {

namespace {

thread_local std::optional<LifecycleContext> current_context_state;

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

bool cancellable_operation(const std::string& operation) {
    return operation == "run.execute" || operation == "model.generate" ||
           operation == "model.stream" || operation == "tool.invoke";
}

LifecycleOutcome outcome_for_code(const std::string& code) {
    if (code == "AGENT_POLICY_DENIED" || code == "AGENT_APPROVAL_DENIED") {
        return LifecycleOutcome::PolicyDenied;
    }
    if (code == "AGENT_CANCELLED" || code == "AGENT_ABORTED") {
        return LifecycleOutcome::Cancelled;
    }
    if (code == "AGENT_DEADLINE_EXCEEDED") {
        return LifecycleOutcome::Timeout;
    }
    return LifecycleOutcome::Failed;
}

LifecycleError boundary_class(const std::string& operation) {
    if (operation == "policy.authorize") {
        return {"AGENT_POLICY_FAILED", "governance", operation};
    }
    if (operation == "tool.resolve") {
        return {"TOOL_NOT_FOUND", "tool", operation};
    }
    if (operation == "tool.validate") {
        return {"TOOL_ARGUMENTS_INVALID", "tool", operation};
    }
    if (operation == "tool.invoke") {
        return {"TOOL_INVOCATION_FAILED", "tool", operation};
    }
    if (operation == "tool.result") {
        return {"TOOL_RESULT", "tool", operation};
    }
    if (operation == "model.generate" || operation == "model.stream") {
        return {"AGENT_MODEL_FAILED", "model", operation};
    }
    if (operation == "middleware.invoke") {
        return {"MIDDLEWARE_FAILED", "internal", operation};
    }
    if (operation == "hook.invoke") {
        return {"HOOK_FAILED", "internal", operation};
    }
    if (operation == "sink.emit") {
        return {"SINK_DELIVERY_FAILED", "transport", operation};
    }
    if (operation == "stream.deliver") {
        return {"STREAM_DELIVERY_FAILED", "transport", operation};
    }
    if (operation == "run.cleanup") {
        return {"EXECUTION_CLEANUP_FAILED", "lifecycle", operation};
    }
    return {"EXECUTION_INTERNAL", "internal", "run.execute"};
}

LifecycleError classify_error(const std::string& code,
                              const std::string& operation) {
    if (code == "AGENT_MAX_STEPS") {
        return {"AGENT_MAX_STEPS", "resource", "run.execute"};
    }
    if (code == "AGENT_MAX_TOKENS") {
        return {"AGENT_MAX_TOKENS", "resource", "run.execute"};
    }
    if (code == "AGENT_APPROVAL_DENIED") {
        return {"AGENT_APPROVAL_DENIED", "governance", "approval.decide"};
    }
    if (code == "AGENT_POLICY_DENIED") {
        return {"AGENT_POLICY_DENIED", "governance", "policy.authorize"};
    }
    if (code == "AGENT_POLICY_FAILED" || code == "POLICY_ERROR") {
        return {code, "governance", "policy.authorize"};
    }
    if (code == "AGENT_INTERRUPT_UNHANDLED") {
        return {"AGENT_INTERRUPT_UNHANDLED", "configuration",
                "approval.decide"};
    }
    if (code == "AGENT_INTERRUPT_DECISION_INVALID") {
        return {"AGENT_INTERRUPT_DECISION_INVALID", "governance",
                "approval.decide"};
    }
    if (code == "AGENT_CONTEXT_BUDGET") {
        return {"AGENT_CONTEXT_BUDGET", "resource", "context.prepare"};
    }
    if (code == "AGENT_TOOL_NOT_ALLOWED") {
        return {"AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize"};
    }
    if (code == "TOOL_NOT_FOUND") {
        return {"TOOL_NOT_FOUND", "tool", "tool.resolve"};
    }
    if (code == "TOOL_ARGUMENTS_INVALID") {
        return {"TOOL_ARGUMENTS_INVALID", "tool", "tool.validate"};
    }
    if (code == "TOOL_INVOCATION_FAILED") {
        return {"TOOL_INVOCATION_FAILED", "tool", "tool.invoke"};
    }
    if (code == "TOOL_RESULT") {
        return {"TOOL_RESULT", "tool", "tool.result"};
    }
    if (code == "AGENT_MODEL_FAILED") {
        return {"AGENT_MODEL_FAILED", "model", "model.generate"};
    }
    if (code == "MODEL_HTTP") {
        return {"MODEL_HTTP", "transport", "model.generate"};
    }
    if (code == "MODEL_RESPONSE") {
        return {"MODEL_RESPONSE", "model", "model.generate"};
    }
    if (code == "AGENT_STRUCTURED_OUTPUT") {
        return {"AGENT_STRUCTURED_OUTPUT", "model", "model.generate"};
    }
    if (code == "AGENT_MIDDLEWARE" || code == "MIDDLEWARE_FAILED") {
        return {code, "internal", "middleware.invoke"};
    }
    if (code == "AGENT_INVALID_OPTIONS") {
        return {"AGENT_INVALID_OPTIONS", "configuration", "run.validate"};
    }
    if (code == "AGENT_CANCELLED" || code == "AGENT_ABORTED") {
        if (cancellable_operation(operation)) {
            return {code, "lifecycle", operation};
        }
    }
    if (code == "AGENT_DEADLINE_EXCEEDED") {
        if (cancellable_operation(operation)) {
            return {"AGENT_DEADLINE_EXCEEDED", "lifecycle", operation};
        }
    }
    return boundary_class(operation);
}

}  // namespace

LifecycleScope::LifecycleScope(std::optional<LifecycleContext> previous)
    : previous_(std::move(previous)) {}

LifecycleScope::LifecycleScope(LifecycleScope&& other) noexcept
    : previous_(std::move(other.previous_)), active_(other.active_) {
    other.active_ = false;
}

LifecycleScope& LifecycleScope::operator=(LifecycleScope&& other) noexcept {
    if (this != &other) {
        if (active_) current_context_state = previous_;
        previous_ = std::move(other.previous_);
        active_ = other.active_;
        other.active_ = false;
    }
    return *this;
}

LifecycleScope::~LifecycleScope() {
    if (active_) current_context_state = previous_;
}

LifecycleScope install_lifecycle(std::optional<LifecycleContext> context) {
    auto previous = current_context_state;
    current_context_state = std::move(context);
    return LifecycleScope(std::move(previous));
}

std::optional<LifecycleContext> current_lifecycle() {
    return current_context_state;
}

LifecycleContext lifecycle_from_correlation(
    const ExecutionCorrelation& correlation) {
    LifecycleContext context;
    context.run_id = correlation.run_id;
    context.root_run_id = correlation.root_run_id;
    context.parent_run_id = correlation.parent_run_id;
    context.session_id = correlation.session_id;
    return context;
}

LifecycleContext lifecycle_with_action(const LifecycleContext& context,
                                       const std::string& action_id) {
    LifecycleContext next = context;
    next.action_id = action_id;
    next.attempt_id.clear();
    return next;
}

LifecycleContext lifecycle_next_attempt(const LifecycleContext& context,
                                        const std::string& attempt_kind) {
    LifecycleContext next = context;
    if (next.action_id.empty() || !next.sequence) return next;
    const auto number = next.sequence->fetch_add(1) + 1;
    next.attempt_id = next.action_id + ":" + attempt_kind + ":" +
                      std::to_string(number);
    return next;
}

LifecycleEvent make_lifecycle_event(
    const std::optional<LifecycleContext>& context, LifecycleKind kind,
    LifecyclePhase phase, const std::exception_ptr& error) {
    LifecycleEvent event;
    event.kind = kind;
    event.phase = phase;
    event.at = std::chrono::system_clock::now();
    if (context) {
        event.run_id = context->run_id;
        event.root_run_id = context->root_run_id;
        event.parent_run_id = context->parent_run_id;
        event.action_id = context->action_id;
        event.attempt_id = context->attempt_id;
        event.session_id = context->session_id;
    }
    if (error) {
        const std::string code = exception_code(error);
        event.outcome = outcome_for_code(code);
        event.error = classify_error(code, lifecycle_operation(kind));
    } else if (phase == LifecyclePhase::End) {
        event.outcome = LifecycleOutcome::Completed;
    }
    return event;
}

void observe_lifecycle(const LifecycleObserver& observer,
                       LifecycleEvent event) noexcept {
    if (!observer) return;
    try {
        observer(event);
    } catch (...) {
    }
}

}  // namespace praxo::detail
