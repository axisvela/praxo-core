module Boundary

using ...Errors: PraxoError

export ExecutionFailure, classify, projection

struct ExecutionFailure <: Exception
    code::String
    category::String
    operation::String
    cause::Union{Nothing,Any}
    effect_certainty::String
    retry_authorized::Bool
    secondary_errors::Vector{Any}
end

ExecutionFailure(code::String, category::String, operation::String) =
    ExecutionFailure(code, category, operation, nothing, "unknown", false)

ExecutionFailure(code::String, category::String, operation::String, cause) =
    ExecutionFailure(code, category, operation, cause, "unknown", false)

ExecutionFailure(code::String, category::String, operation::String,
                 cause::Union{Nothing,Any}, effect_certainty::String,
                 retry_authorized::Bool) =
    ExecutionFailure(code, category, operation, cause, effect_certainty,
                     retry_authorized, Any[])

Base.showerror(io::IO, error::ExecutionFailure) = print(io, error.code)

projection(error::ExecutionFailure) =
    Dict{String,Any}(
        "code" => error.code,
        "category" => error.category,
        "operation" => error.operation,
    )

const KNOWN = Dict{String,Tuple{String,Union{Nothing,String}}}(
    "AGENT_MODEL_REQUIRED" => ("configuration", "run.validate"),
    "AGENT_POLICY_REQUIRED" => ("configuration", "run.validate"),
    "AGENT_TOOL_SCOPE_REQUIRED" => ("configuration", "run.validate"),
    "AGENT_INVALID_OPTIONS" => ("configuration", "run.validate"),
    "AGENT_POLICY_DENIED" => ("governance", "policy.authorize"),
    "AGENT_TOOL_NOT_ALLOWED" => ("governance", "tool.authorize"),
    "AGENT_TOOL_NOT_SELECTED" => ("governance", "tool.authorize"),
    "AGENT_INTERRUPT_UNHANDLED" => ("configuration", "approval.decide"),
    "AGENT_INTERRUPT_DECISION_INVALID" => ("governance", "approval.decide"),
    "TOOL_NOT_FOUND" => ("tool", "tool.resolve"),
    "TOOL_RESULT" => ("tool", "tool.result"),
    "AGENT_MAX_STEPS" => ("resource", "run.execute"),
    "AGENT_MAX_TOKENS" => ("resource", "run.execute"),
    "AGENT_CONTEXT_BUDGET" => ("resource", "context.prepare"),
    "AGENT_TOOL_CALL_LIMIT" => ("resource", "tool.invoke"),
    "AGENT_SUBAGENT_UPDATE_UNSUPPORTED" => ("lifecycle", "subagent.update"),
    "AGENT_RUBRIC_FAILED" => ("governance", "evaluation.grade"),
    "CHECKPOINT_TYPE_NOT_ALLOWED" => ("governance", "checkpoint.decode"),
    "HTTP_BODY_TOO_LARGE" => ("resource", "http.read"),
    "PLUGIN_NOT_ACTIVE" => ("lifecycle", "plugin.transition"),
    "PLUGIN_INVALID_TRANSITION" => ("lifecycle", "plugin.transition"),
    "PLUGIN_DRAIN_TIMEOUT" => ("lifecycle", "plugin.drain"),
    "PLUGIN_DRAIN_CANCELED" => ("lifecycle", "plugin.drain"),
    "PLUGIN_INFLIGHT_UNDERFLOW" => ("internal", "plugin.release"),
    "AGENT_ABORTED" => ("lifecycle", "run.execute"),
    "AGENT_MIDDLEWARE" => ("internal", "middleware.invoke"),
    "AGENT_STREAM" => ("lifecycle", nothing),
    "AGENT_OFFLOAD" => ("internal", "tool.result"),
    "PRAXO_ERROR" => ("internal", "run.execute"),
    "CHECKPOINT_ERROR" => ("lifecycle", "checkpoint.store"),
    "PLUGIN_INVALID_MANIFEST" => ("configuration", "plugin.validate"),
    "MCP_ERROR" => ("transport", "mcp.call"),
    "MCP_PROTOCOL" => ("transport", "mcp.call"),
    "MCP_TRANSPORT" => ("transport", "mcp.call"),
    "MCP_HANDSHAKE" => ("transport", "mcp.call"),
    "MCP_PAGINATION" => ("transport", "mcp.call"),
    "MCP_DUPLICATE_TOOL" => ("configuration", "mcp.call"),
    "MCP_TOOL_ERROR" => ("tool", "mcp.call"),
    "MCP_RPC" => ("transport", "mcp.call"),
    "MCP_TIMEOUT" => ("transport", "mcp.call"),
    "MCP_CLOSED" => ("lifecycle", "mcp.call"),
    "MCP_CANCELLED" => ("lifecycle", "mcp.call"),
    "AGENT_POLICY_FAILED" => ("governance", "policy.authorize"),
    "AGENT_MODEL_FAILED" => ("model", nothing),
    "TOOL_ARGUMENTS_INVALID" => ("tool", "tool.validate"),
    "TOOL_INVOCATION_FAILED" => ("tool", "tool.invoke"),
    "AGENT_DEADLINE_EXCEEDED" => ("lifecycle", nothing),
    "MIDDLEWARE_FAILED" => ("internal", "middleware.invoke"),
    "HOOK_FAILED" => ("internal", "hook.invoke"),
    "SINK_DELIVERY_FAILED" => ("transport", "sink.emit"),
    "STREAM_DELIVERY_FAILED" => ("transport", "stream.deliver"),
    "EXECUTION_CLEANUP_FAILED" => ("lifecycle", "run.cleanup"),
    "EXECUTION_INTERNAL" => ("internal", "run.execute"),
    "AGENT_MODEL_CALL_LIMIT" => ("resource", nothing),
    "AGENT_STRUCTURED_OUTPUT" => ("model", nothing),
    "AGENT_CANCELLED" => ("lifecycle", nothing),
    "POLICY_ERROR" => ("governance", nothing),
    "AGENT_APPROVAL_DENIED" => ("governance", nothing),
    "MODEL_CONFIG" => ("configuration", "run.validate"),
    "MODEL_HTTP" => ("transport", nothing),
    "MODEL_RESPONSE" => ("model", nothing),
    "MODEL_STREAM" => ("model", "model.stream"),
    "MODEL_OPERATION_UNSUPPORTED" => ("model", nothing),
)

const MULTI = Dict{String,Vector{String}}(
    "AGENT_APPROVAL_DENIED" => ["approval.decide", "tool.authorize"],
    "POLICY_ERROR" => ["policy.authorize", "run.validate"],
    "AGENT_CANCELLED" => ["run.execute", "model.generate", "model.stream", "tool.invoke"],
    "AGENT_DEADLINE_EXCEEDED" => ["run.execute", "model.generate", "model.stream", "tool.invoke"],
    "AGENT_STREAM" => ["model.stream", "stream.deliver"],
    "AGENT_MODEL_CALL_LIMIT" => ["model.generate", "model.stream"],
    "AGENT_STRUCTURED_OUTPUT" => ["model.generate", "model.stream", "middleware.invoke"],
    "MODEL_HTTP" => ["model.generate", "model.stream"],
    "MODEL_RESPONSE" => ["model.generate", "model.stream"],
    "MODEL_OPERATION_UNSUPPORTED" => ["model.generate", "model.stream"],
    "AGENT_MODEL_FAILED" => ["model.generate", "model.stream"],
)

const FALLBACK = Dict{String,Tuple{String,String}}(
    "run.validate" => ("AGENT_INVALID_OPTIONS", "configuration"),
    "policy.authorize" => ("AGENT_POLICY_FAILED", "governance"),
    "model.generate" => ("AGENT_MODEL_FAILED", "model"),
    "model.stream" => ("AGENT_MODEL_FAILED", "model"),
    "tool.resolve" => ("TOOL_NOT_FOUND", "tool"),
    "tool.invoke" => ("TOOL_INVOCATION_FAILED", "tool"),
    "tool.result" => ("TOOL_RESULT", "tool"),
    "middleware.invoke" => ("MIDDLEWARE_FAILED", "internal"),
    "hook.invoke" => ("HOOK_FAILED", "internal"),
    "sink.emit" => ("SINK_DELIVERY_FAILED", "transport"),
    "stream.deliver" => ("STREAM_DELIVERY_FAILED", "transport"),
)

function classify(error, operation::String; also::Vector{String}=String[])
    error isa ExecutionFailure && return error
    if error isa PraxoError
        known = get(KNOWN, error.code, nothing)
        if known !== nothing
            category, owner = known
            if owner !== nothing
                return ExecutionFailure(error.code, category, owner, error)
            end
            options = get(MULTI, error.code, String[])
            if operation in options
                return ExecutionFailure(error.code, category, operation, error)
            end
            for alternative in also
                if alternative in options
                    return ExecutionFailure(error.code, category, alternative, error)
                end
            end
        end
    end
    fallback = get(FALLBACK, operation, nothing)
    if fallback === nothing
        return ExecutionFailure("EXECUTION_INTERNAL", "internal", "run.execute", error)
    end
    code, category = fallback
    ExecutionFailure(code, category, operation, error)
end

function call(f::F, operation::String; also::Vector{String}=String[]) where {F}
    try
        return f()
    catch error
        classified = classify(error, operation; also=also)
        classified === error && rethrow()
        throw(classified)
    end
end

end
