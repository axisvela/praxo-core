#include "praxo/candidate.hpp"

#include <algorithm>
#include <map>

#include "candidate_boundary.hpp"
#include "praxo/errors.hpp"

namespace praxo::candidate {

namespace {

using internal::BoundaryModel;
using internal::BoundarySink;
using internal::BoundaryTool;
using internal::wrap_middleware;

constexpr const char* kNoTool = "\x01no-tool";

const std::map<std::string, std::pair<std::string, std::string>>& known_codes() {
    static const std::map<std::string, std::pair<std::string, std::string>> table = {
        {"AGENT_MODEL_REQUIRED", {"configuration", "run.validate"}},
        {"AGENT_POLICY_REQUIRED", {"configuration", "run.validate"}},
        {"AGENT_TOOL_SCOPE_REQUIRED", {"configuration", "run.validate"}},
        {"AGENT_INVALID_OPTIONS", {"configuration", "run.validate"}},
        {"AGENT_POLICY_DENIED", {"governance", "policy.authorize"}},
        {"AGENT_TOOL_NOT_ALLOWED", {"governance", "tool.authorize"}},
        {"AGENT_TOOL_NOT_SELECTED", {"governance", "tool.authorize"}},
        {"AGENT_INTERRUPT_UNHANDLED", {"configuration", "approval.decide"}},
        {"AGENT_INTERRUPT_DECISION_INVALID", {"governance", "approval.decide"}},
        {"AGENT_APPROVAL_DENIED", {"governance", ""}},
        {"TOOL_NOT_FOUND", {"tool", "tool.resolve"}},
        {"TOOL_RESULT", {"tool", "tool.result"}},
        {"AGENT_MAX_STEPS", {"resource", "run.execute"}},
        {"AGENT_MAX_TOKENS", {"resource", "run.execute"}},
        {"AGENT_CONTEXT_BUDGET", {"resource", "context.prepare"}},
        {"AGENT_TOOL_CALL_LIMIT", {"resource", "tool.invoke"}},
        {"AGENT_SUBAGENT_UPDATE_UNSUPPORTED", {"lifecycle", "subagent.update"}},
        {"AGENT_RUBRIC_FAILED", {"governance", "evaluation.grade"}},
        {"CHECKPOINT_TYPE_NOT_ALLOWED", {"governance", "checkpoint.decode"}},
        {"HTTP_BODY_TOO_LARGE", {"resource", "http.read"}},
        {"PLUGIN_NOT_ACTIVE", {"lifecycle", "plugin.transition"}},
        {"PLUGIN_INVALID_TRANSITION", {"lifecycle", "plugin.transition"}},
        {"PLUGIN_DRAIN_TIMEOUT", {"lifecycle", "plugin.drain"}},
        {"PLUGIN_DRAIN_CANCELED", {"lifecycle", "plugin.drain"}},
        {"PLUGIN_INFLIGHT_UNDERFLOW", {"internal", "plugin.release"}},
        {"AGENT_ABORTED", {"lifecycle", "run.execute"}},
        {"AGENT_MIDDLEWARE", {"internal", "middleware.invoke"}},
        {"AGENT_STREAM", {"lifecycle", ""}},
        {"AGENT_OFFLOAD", {"internal", "tool.result"}},
        {"PRAXO_ERROR", {"internal", "run.execute"}},
        {"CHECKPOINT_ERROR", {"lifecycle", "checkpoint.store"}},
        {"PLUGIN_INVALID_MANIFEST", {"configuration", "plugin.validate"}},
        {"MCP_ERROR", {"transport", "mcp.call"}},
        {"MCP_PROTOCOL", {"transport", "mcp.call"}},
        {"MCP_TRANSPORT", {"transport", "mcp.call"}},
        {"MCP_HANDSHAKE", {"transport", "mcp.call"}},
        {"MCP_PAGINATION", {"transport", "mcp.call"}},
        {"MCP_DUPLICATE_TOOL", {"configuration", "mcp.call"}},
        {"MCP_TOOL_ERROR", {"tool", "mcp.call"}},
        {"MCP_RPC", {"transport", "mcp.call"}},
        {"MCP_TIMEOUT", {"transport", "mcp.call"}},
        {"MCP_CLOSED", {"lifecycle", "mcp.call"}},
        {"MCP_CANCELLED", {"lifecycle", "mcp.call"}},
        {"AGENT_POLICY_FAILED", {"governance", "policy.authorize"}},
        {"AGENT_MODEL_FAILED", {"model", ""}},
        {"TOOL_ARGUMENTS_INVALID", {"tool", "tool.validate"}},
        {"TOOL_INVOCATION_FAILED", {"tool", "tool.invoke"}},
        {"AGENT_DEADLINE_EXCEEDED", {"lifecycle", ""}},
        {"MIDDLEWARE_FAILED", {"internal", "middleware.invoke"}},
        {"HOOK_FAILED", {"internal", "hook.invoke"}},
        {"SINK_DELIVERY_FAILED", {"transport", "sink.emit"}},
        {"STREAM_DELIVERY_FAILED", {"transport", "stream.deliver"}},
        {"EXECUTION_CLEANUP_FAILED", {"lifecycle", "run.cleanup"}},
        {"EXECUTION_INTERNAL", {"internal", "run.execute"}},
        {"AGENT_MODEL_CALL_LIMIT", {"resource", ""}},
        {"AGENT_STRUCTURED_OUTPUT", {"model", ""}},
        {"AGENT_CANCELLED", {"lifecycle", ""}},
        {"POLICY_ERROR", {"governance", ""}},
        {"MODEL_CONFIG", {"configuration", "run.validate"}},
        {"MODEL_HTTP", {"transport", ""}},
        {"MODEL_RESPONSE", {"model", ""}},
        {"MODEL_STREAM", {"model", "model.stream"}},
        {"MODEL_OPERATION_UNSUPPORTED", {"model", ""}},
    };
    return table;
}

const std::map<std::string, std::vector<std::string>>& multi_codes() {
    static const std::map<std::string, std::vector<std::string>> table = {
        {"AGENT_APPROVAL_DENIED", {"approval.decide", "tool.authorize"}},
        {"POLICY_ERROR", {"policy.authorize", "run.validate"}},
        {"AGENT_CANCELLED", {"run.execute", "model.generate", "model.stream", "tool.invoke"}},
        {"AGENT_DEADLINE_EXCEEDED", {"run.execute", "model.generate", "model.stream", "tool.invoke"}},
        {"AGENT_STREAM", {"model.stream", "stream.deliver"}},
        {"AGENT_MODEL_CALL_LIMIT", {"model.generate", "model.stream"}},
        {"AGENT_STRUCTURED_OUTPUT", {"model.generate", "model.stream", "middleware.invoke"}},
        {"MODEL_HTTP", {"model.generate", "model.stream"}},
        {"MODEL_RESPONSE", {"model.generate", "model.stream"}},
        {"MODEL_OPERATION_UNSUPPORTED", {"model.generate", "model.stream"}},
        {"AGENT_MODEL_FAILED", {"model.generate", "model.stream"}},
    };
    return table;
}

const std::map<std::string, std::pair<std::string, std::string>>& fallbacks() {
    static const std::map<std::string, std::pair<std::string, std::string>> table = {
        {"run.validate", {"AGENT_INVALID_OPTIONS", "configuration"}},
        {"policy.authorize", {"AGENT_POLICY_FAILED", "governance"}},
        {"model.generate", {"AGENT_MODEL_FAILED", "model"}},
        {"model.stream", {"AGENT_MODEL_FAILED", "model"}},
        {"tool.resolve", {"TOOL_NOT_FOUND", "tool"}},
        {"tool.invoke", {"TOOL_INVOCATION_FAILED", "tool"}},
        {"tool.result", {"TOOL_RESULT", "tool"}},
        {"middleware.invoke", {"MIDDLEWARE_FAILED", "internal"}},
        {"hook.invoke", {"HOOK_FAILED", "internal"}},
        {"sink.emit", {"SINK_DELIVERY_FAILED", "transport"}},
        {"stream.deliver", {"STREAM_DELIVERY_FAILED", "transport"}},
    };
    return table;
}

}

ExecutionFailure::ExecutionFailure(std::string code, std::string category,
                                   std::string operation,
                                   std::exception_ptr cause)
    : PraxoError(code, code),
      category_(std::move(category)),
      operation_(std::move(operation)),
      cause_(std::move(cause)) {}

Json ExecutionFailure::projection() const {
    Json out = Json::object();
    out["code"] = code();
    out["category"] = category_;
    out["operation"] = operation_;
    return out;
}

const char* boundary_name(Boundary boundary) {
    switch (boundary) {
        case Boundary::RunValidate: return "run.validate";
        case Boundary::RunExecute: return "run.execute";
        case Boundary::PolicyAuthorize: return "policy.authorize";
        case Boundary::ToolAuthorize: return "tool.authorize";
        case Boundary::ApprovalDecide: return "approval.decide";
        case Boundary::ModelGenerate: return "model.generate";
        case Boundary::ModelStream: return "model.stream";
        case Boundary::ToolResolve: return "tool.resolve";
        case Boundary::ToolValidate: return "tool.validate";
        case Boundary::ToolInvoke: return "tool.invoke";
        case Boundary::ToolResult: return "tool.result";
        case Boundary::ContextPrepare: return "context.prepare";
        case Boundary::MiddlewareInvoke: return "middleware.invoke";
        case Boundary::HookInvoke: return "hook.invoke";
        case Boundary::SinkEmit: return "sink.emit";
        case Boundary::StreamDeliver: return "stream.deliver";
        case Boundary::RunCleanup: return "run.cleanup";
    }
    return "run.execute";
}

namespace {

void copy_secondary_errors(const PraxoError& source, ExecutionFailure& target) {
    for (const auto& secondary : source.secondary_errors()) {
        target.add_secondary(secondary);
    }
}

}  // namespace

ExecutionFailure classify(std::exception_ptr error, Boundary boundary) {
    const std::string operation = boundary_name(boundary);
    if (error) {
        try {
            std::rethrow_exception(error);
        } catch (const ExecutionFailure& failure) {
            std::exception_ptr cause = failure.cause() ? failure.cause() : error;
            ExecutionFailure classified(failure.code(), failure.category(),
                                        failure.operation(), cause);
            copy_secondary_errors(failure, classified);
            return classified;
        } catch (const PraxoError& failure) {
            auto known = known_codes().find(failure.code());
            if (known != known_codes().end()) {
                const std::string& category = known->second.first;
                const std::string& owner = known->second.second;
                if (!owner.empty()) {
                    ExecutionFailure classified(failure.code(), category, owner,
                                                error);
                    copy_secondary_errors(failure, classified);
                    return classified;
                }
                auto multi = multi_codes().find(failure.code());
                if (multi != multi_codes().end() &&
                    std::find(multi->second.begin(), multi->second.end(), operation) !=
                        multi->second.end()) {
                    ExecutionFailure classified(failure.code(), category,
                                                operation, error);
                    copy_secondary_errors(failure, classified);
                    return classified;
                }
            }
        } catch (...) {
        }
    }
    ExecutionFailure classified("EXECUTION_INTERNAL", "internal", "run.execute",
                                error);
    if (error) {
        try {
            std::rethrow_exception(error);
        } catch (const PraxoError& failure) {
            copy_secondary_errors(failure, classified);
        } catch (...) {
        }
    }
    auto fallback = fallbacks().find(operation);
    if (fallback != fallbacks().end()) {
        classified = ExecutionFailure(fallback->second.first,
                                      fallback->second.second, operation, error);
        if (error) {
            try {
                std::rethrow_exception(error);
            } catch (const PraxoError& failure) {
                copy_secondary_errors(failure, classified);
            } catch (...) {
            }
        }
        return classified;
    }
    return classified;
}

ExecutionOutcome outcome_of(const ExecutionFailure& failure) {
    ExecutionOutcome outcome;
    outcome.code = failure.code();
    outcome.category = failure.category();
    outcome.operation = failure.operation();
    outcome.state = (failure.code() == "AGENT_CANCELLED" ||
                     failure.code() == "AGENT_ABORTED")
                        ? ExecutionState::Cancelled
                        : ExecutionState::Failed;
    outcome.effects = EffectCertainty::Unknown;
    outcome.evidence_verified = false;
    return outcome;
}

ExecutionOutcome outcome_with_effects(const ExecutionFailure& failure,
                                      EffectCertainty effects,
                                      bool evidence_verified) {
    ExecutionOutcome outcome = outcome_of(failure);
    outcome.effects = effects;
    outcome.evidence_verified = evidence_verified;
    return outcome;
}

bool metric_label_allowed(const std::string& label) {
    return label == "code" || label == "category" || label == "operation";
}

Json metric_labels(const ExecutionFailure& failure) {
    Json out = Json::object();
    out["code"] = failure.code();
    out["category"] = failure.category();
    out["operation"] = failure.operation();
    return out;
}

Json bounded_metric_labels(const Json& labels) {
    Json out = Json::object();
    if (!labels.is_object()) return out;
    for (const std::string key : {"code", "category", "operation"}) {
        if (labels.contains(key) && labels.at(key).is_string()) {
            out[key] = labels.at(key);
        }
    }
    return out;
}

ExecutionControls::ExecutionControls(
    std::optional<std::vector<std::string>> tool_scope, bool allow_without_policy,
    bool allow_all_registered_tools)
    : tool_scope_(std::move(tool_scope)),
      allow_without_policy_(allow_without_policy),
      allow_all_registered_tools_(allow_all_registered_tools) {
    if (tool_scope_ && allow_all_registered_tools_) {
        throw ExecutionFailure("AGENT_INVALID_OPTIONS", "configuration", "run.validate");
    }
    if (tool_scope_) {
        for (const auto& name : *tool_scope_) {
            if (name.empty()) {
                throw ExecutionFailure("AGENT_INVALID_OPTIONS", "configuration",
                                       "run.validate");
            }
        }
    }
}

Runner::Runner(AgentOptions options, ExecutionControls controls)
    : options_(std::move(options)), controls_(std::move(controls)) {
    if (controls_.tool_scope()) {
        scope_ = *controls_.tool_scope();
    } else if (controls_.allow_all_registered_tools() && options_.tools) {
        for (const auto& spec : options_.tools->specs()) {
            scope_.push_back(spec.name);
        }
    }
    bound_names_ = scope_;
    if (!options_.allowed_tools.empty()) {
        std::vector<std::string> restricted;
        for (const auto& name : bound_names_) {
            if (std::find(options_.allowed_tools.begin(),
                          options_.allowed_tools.end(),
                          name) != options_.allowed_tools.end()) {
                restricted.push_back(name);
            }
        }
        bound_names_ = std::move(restricted);
    }
    if (options_.tools) {
        has_tools_ = true;
        frozen_tools_ = std::make_shared<ToolRegistry>();
        for (const auto& name : bound_names_) {
            try {
                auto tool = options_.tools->get(name);
                frozen_tools_->register_tool(std::make_shared<BoundaryTool>(tool));
            } catch (const PraxoError& error) {
                if (error.code() != "TOOL_NOT_FOUND") throw;
            }
        }
    }
}

AgentOptions Runner::prepare(
    const std::function<void(const std::string&)>* on_delta_override) {
    if (options_.deadline && options_.deadline->count() <= 0) {
        throw ExecutionFailure("AGENT_DEADLINE_EXCEEDED", "lifecycle",
                               "run.execute");
    }
    if (!options_.model) {
        throw ExecutionFailure("AGENT_MODEL_REQUIRED", "configuration", "run.validate");
    }
    if (controls_.allow_all_registered_tools() && controls_.tool_scope()) {
        throw ExecutionFailure("AGENT_INVALID_OPTIONS", "configuration", "run.validate");
    }
    for (const auto& name : scope_) {
        if (name.empty()) {
            throw ExecutionFailure("AGENT_INVALID_OPTIONS", "configuration",
                                   "run.validate");
        }
    }
    if (!options_.policy &&
        (!controls_.allow_without_policy() || options_.require_policy)) {
        throw ExecutionFailure("AGENT_POLICY_REQUIRED", "configuration", "run.validate");
    }
    if (!controls_.tool_scope() &&
        (!controls_.allow_all_registered_tools() || options_.require_tool_scope)) {
        throw ExecutionFailure("AGENT_TOOL_SCOPE_REQUIRED", "configuration",
                               "run.validate");
    }

    AgentOptions effective = options_;
    effective.tools = has_tools_ ? frozen_tools_ : nullptr;
    effective.allowed_tools = bound_names_.empty()
        ? std::vector<std::string>{kNoTool} : bound_names_;

    effective.model = std::make_shared<BoundaryModel>(options_.model);

    if (options_.policy) {
        auto policy = options_.policy;
        effective.policy = [policy](const Action& action) {
            return detail::call(Boundary::PolicyAuthorize,
                                [&] { return policy(action); });
        };
    }

    effective.middleware = wrap_middleware(options_.middleware);

    if (options_.on_interrupt_decision) {
        auto handler = options_.on_interrupt_decision;
        effective.on_interrupt_decision = [handler](const Interrupt& interrupt) {
            InterruptDecision decision = detail::call(
                Boundary::HookInvoke, [&] { return handler(interrupt); });
            if (decision.action == InterruptAction::Reject) {
                throw ExecutionFailure("AGENT_APPROVAL_DENIED", "governance",
                                       "approval.decide");
            }
            return decision;
        };
    }
    if (options_.on_interrupt) {
        auto handler = options_.on_interrupt;
        effective.on_interrupt = [handler](const Interrupt& interrupt) {
            bool allowed = detail::call(Boundary::HookInvoke,
                                        [&] { return handler(interrupt); });
            if (!allowed) {
                throw ExecutionFailure("AGENT_APPROVAL_DENIED", "governance",
                                       "approval.decide");
            }
            return allowed;
        };
    }

    std::function<void(const std::string&)> delta =
        on_delta_override ? *on_delta_override : options_.on_delta;
    if (delta) {
        effective.on_delta = [delta](const std::string& value) {
            detail::call(Boundary::StreamDeliver, [&] { delta(value); });
        };
    } else {
        effective.on_delta = nullptr;
    }
    if (options_.on_stream) {
        auto stream = options_.on_stream;
        effective.on_stream = [stream](const StreamPart& part) {
            detail::call(Boundary::StreamDeliver, [&] { stream(part); });
        };
    }

    return effective;
}

RunResult Runner::run(const Session& session, const std::string& prompt) {
    try {
        std::unique_ptr<BoundarySink> sink;
        if (options_.events) sink = std::make_unique<BoundarySink>(options_.events);
        AgentOptions effective = prepare(nullptr);
        effective.events = sink ? sink.get() : nullptr;
        Agent agent(std::move(effective));
        return agent.run(session, prompt);
    } catch (const ExecutionFailure&) {
        throw;
    } catch (...) {
        throw classify(std::current_exception(), Boundary::RunExecute);
    }
}

RunResult Runner::run_stream(const Session& session, const std::string& prompt,
                             std::function<void(const std::string&)> on_delta) {
    try {
        std::unique_ptr<BoundarySink> sink;
        if (options_.events) sink = std::make_unique<BoundarySink>(options_.events);
        AgentOptions effective = prepare(&on_delta);
        effective.events = sink ? sink.get() : nullptr;
        Agent agent(std::move(effective));
        return agent.run(session, prompt);
    } catch (const ExecutionFailure&) {
        throw;
    } catch (...) {
        throw classify(std::current_exception(), Boundary::RunExecute);
    }
}

}
