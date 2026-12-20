module praxo.candidate.errors;

import praxo.errors : PraxoError;
import praxo.json : JSONValue;

enum string EFFECT_COMMITTED = "committed";
enum string EFFECT_NO_EFFECT = "no-effect";
enum string EFFECT_UNKNOWN = "unknown";

class CandidateError : PraxoError {
    string category;
    string operation;
    Throwable nativeCause;
    string effectCertainty = EFFECT_UNKNOWN;
    Throwable[] secondaryErrors;

    this(string code, string category, string operation, string message,
        Throwable nativeCause = null, string effectCertainty = EFFECT_UNKNOWN) {
        super(code, message);
        this.category = category;
        this.operation = operation;
        this.nativeCause = nativeCause;
        this.effectCertainty = effectCertainty;
    }

    void attachSecondary(Throwable error) {
        if (error is null || error is this) return;
        foreach (existing; secondaryErrors) {
            if (existing is error) return;
        }
        secondaryErrors ~= error;
    }

    CandidateError withEffectCertainty(string certainty) {
        if (certainty != EFFECT_COMMITTED && certainty != EFFECT_NO_EFFECT
                && certainty != EFFECT_UNKNOWN) {
            throw new Error("candidate: invalid effect certainty: " ~ certainty);
        }
        this.effectCertainty = certainty;
        return this;
    }

    JSONValue projection() {
        JSONValue[string] result;
        result["code"] = JSONValue(code);
        result["category"] = JSONValue(category);
        result["operation"] = JSONValue(operation);
        return JSONValue(result);
    }
}

private bool knownCategory(string code, out string category, out string owner) {
    owner = null;
    switch (code) {
        case "AGENT_MODEL_REQUIRED":
            category = "configuration";
            owner = "run.validate";
            return true;
        case "AGENT_POLICY_REQUIRED":
            category = "configuration";
            owner = "run.validate";
            return true;
        case "AGENT_TOOL_SCOPE_REQUIRED":
            category = "configuration";
            owner = "run.validate";
            return true;
        case "AGENT_INVALID_OPTIONS":
            category = "configuration";
            owner = "run.validate";
            return true;
        case "AGENT_POLICY_DENIED":
            category = "governance";
            owner = "policy.authorize";
            return true;
        case "AGENT_TOOL_NOT_ALLOWED":
            category = "governance";
            owner = "tool.authorize";
            return true;
        case "AGENT_TOOL_NOT_SELECTED":
            category = "governance";
            owner = "tool.authorize";
            return true;
        case "AGENT_INTERRUPT_UNHANDLED":
            category = "configuration";
            owner = "approval.decide";
            return true;
        case "AGENT_INTERRUPT_DECISION_INVALID":
            category = "governance";
            owner = "approval.decide";
            return true;
        case "TOOL_NOT_FOUND":
            category = "tool";
            owner = "tool.resolve";
            return true;
        case "TOOL_RESULT":
            category = "tool";
            owner = "tool.result";
            return true;
        case "AGENT_MAX_STEPS":
            category = "resource";
            owner = "run.execute";
            return true;
        case "AGENT_MAX_TOKENS":
            category = "resource";
            owner = "run.execute";
            return true;
        case "AGENT_CONTEXT_BUDGET":
            category = "resource";
            owner = "context.prepare";
            return true;
        case "AGENT_TOOL_CALL_LIMIT":
            category = "resource";
            owner = "tool.invoke";
            return true;
        case "AGENT_SUBAGENT_UPDATE_UNSUPPORTED":
            category = "lifecycle";
            owner = "subagent.update";
            return true;
        case "AGENT_RUBRIC_FAILED":
            category = "governance";
            owner = "evaluation.grade";
            return true;
        case "CHECKPOINT_TYPE_NOT_ALLOWED":
            category = "governance";
            owner = "checkpoint.decode";
            return true;
        case "HTTP_BODY_TOO_LARGE":
            category = "resource";
            owner = "http.read";
            return true;
        case "PLUGIN_NOT_ACTIVE":
            category = "lifecycle";
            owner = "plugin.transition";
            return true;
        case "PLUGIN_INVALID_TRANSITION":
            category = "lifecycle";
            owner = "plugin.transition";
            return true;
        case "PLUGIN_DRAIN_TIMEOUT":
            category = "lifecycle";
            owner = "plugin.drain";
            return true;
        case "PLUGIN_DRAIN_CANCELED":
            category = "lifecycle";
            owner = "plugin.drain";
            return true;
        case "PLUGIN_INFLIGHT_UNDERFLOW":
            category = "internal";
            owner = "plugin.release";
            return true;
        case "AGENT_ABORTED":
            category = "lifecycle";
            owner = "run.execute";
            return true;
        case "AGENT_MIDDLEWARE":
            category = "internal";
            owner = "middleware.invoke";
            return true;
        case "AGENT_OFFLOAD":
            category = "internal";
            owner = "tool.result";
            return true;
        case "PRAXO_ERROR":
            category = "internal";
            owner = "run.execute";
            return true;
        case "CHECKPOINT_ERROR":
            category = "lifecycle";
            owner = "checkpoint.store";
            return true;
        case "PLUGIN_INVALID_MANIFEST":
            category = "configuration";
            owner = "plugin.validate";
            return true;
        case "MCP_ERROR":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_PROTOCOL":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_TRANSPORT":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_HANDSHAKE":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_PAGINATION":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_DUPLICATE_TOOL":
            category = "configuration";
            owner = "mcp.call";
            return true;
        case "MCP_TOOL_ERROR":
            category = "tool";
            owner = "mcp.call";
            return true;
        case "MCP_RPC":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_TIMEOUT":
            category = "transport";
            owner = "mcp.call";
            return true;
        case "MCP_CLOSED":
            category = "lifecycle";
            owner = "mcp.call";
            return true;
        case "MCP_CANCELLED":
            category = "lifecycle";
            owner = "mcp.call";
            return true;
        case "AGENT_POLICY_FAILED":
            category = "governance";
            owner = "policy.authorize";
            return true;
        case "TOOL_ARGUMENTS_INVALID":
            category = "tool";
            owner = "tool.validate";
            return true;
        case "TOOL_INVOCATION_FAILED":
            category = "tool";
            owner = "tool.invoke";
            return true;
        case "MIDDLEWARE_FAILED":
            category = "internal";
            owner = "middleware.invoke";
            return true;
        case "HOOK_FAILED":
            category = "internal";
            owner = "hook.invoke";
            return true;
        case "SINK_DELIVERY_FAILED":
            category = "transport";
            owner = "sink.emit";
            return true;
        case "STREAM_DELIVERY_FAILED":
            category = "transport";
            owner = "stream.deliver";
            return true;
        case "EXECUTION_CLEANUP_FAILED":
            category = "lifecycle";
            owner = "run.cleanup";
            return true;
        case "EXECUTION_INTERNAL":
            category = "internal";
            owner = "run.execute";
            return true;
        case "MODEL_CONFIG":
            category = "configuration";
            owner = "run.validate";
            return true;
        case "MODEL_STREAM":
            category = "model";
            owner = "model.stream";
            return true;
        case "AGENT_STREAM":
            category = "lifecycle";
            owner = null;
            return true;
        case "AGENT_MODEL_FAILED":
            category = "model";
            owner = null;
            return true;
        case "AGENT_DEADLINE_EXCEEDED":
            category = "lifecycle";
            owner = null;
            return true;
        case "AGENT_MODEL_CALL_LIMIT":
            category = "resource";
            owner = null;
            return true;
        case "AGENT_STRUCTURED_OUTPUT":
            category = "model";
            owner = null;
            return true;
        case "AGENT_CANCELLED":
            category = "lifecycle";
            owner = null;
            return true;
        case "POLICY_ERROR":
            category = "governance";
            owner = null;
            return true;
        case "AGENT_APPROVAL_DENIED":
            category = "governance";
            owner = null;
            return true;
        case "MODEL_HTTP":
            category = "transport";
            owner = null;
            return true;
        case "MODEL_RESPONSE":
            category = "model";
            owner = null;
            return true;
        case "MODEL_OPERATION_UNSUPPORTED":
            category = "model";
            owner = null;
            return true;
        default:
            return false;
    }
}

private bool supportsOperation(string code, string operation) {
    switch (code) {
        case "AGENT_APPROVAL_DENIED":
            return operation == "approval.decide" || operation == "tool.authorize";
        case "POLICY_ERROR":
            return operation == "policy.authorize" || operation == "run.validate";
        case "AGENT_CANCELLED":
            return operation == "run.execute" || operation == "model.generate"
                || operation == "model.stream" || operation == "tool.invoke";
        case "AGENT_DEADLINE_EXCEEDED":
            return operation == "run.execute" || operation == "model.generate"
                || operation == "model.stream" || operation == "tool.invoke";
        case "AGENT_STREAM":
            return operation == "model.stream" || operation == "stream.deliver";
        case "AGENT_MODEL_CALL_LIMIT":
            return operation == "model.generate" || operation == "model.stream";
        case "AGENT_STRUCTURED_OUTPUT":
            return operation == "model.generate" || operation == "model.stream"
                || operation == "middleware.invoke";
        case "MODEL_HTTP":
            return operation == "model.generate" || operation == "model.stream";
        case "MODEL_RESPONSE":
            return operation == "model.generate" || operation == "model.stream";
        case "MODEL_OPERATION_UNSUPPORTED":
            return operation == "model.generate" || operation == "model.stream";
        case "AGENT_MODEL_FAILED":
            return operation == "model.generate" || operation == "model.stream";
        default:
            return false;
    }
}

private bool fallback(string operation, out string code, out string category) {
    switch (operation) {
        case "run.validate":
            code = "AGENT_INVALID_OPTIONS";
            category = "configuration";
            return true;
        case "policy.authorize":
            code = "AGENT_POLICY_FAILED";
            category = "governance";
            return true;
        case "model.generate":
            code = "AGENT_MODEL_FAILED";
            category = "model";
            return true;
        case "model.stream":
            code = "AGENT_MODEL_FAILED";
            category = "model";
            return true;
        case "tool.resolve":
            code = "TOOL_NOT_FOUND";
            category = "tool";
            return true;
        case "tool.invoke":
            code = "TOOL_INVOCATION_FAILED";
            category = "tool";
            return true;
        case "tool.result":
            code = "TOOL_RESULT";
            category = "tool";
            return true;
        case "middleware.invoke":
            code = "MIDDLEWARE_FAILED";
            category = "internal";
            return true;
        case "hook.invoke":
            code = "HOOK_FAILED";
            category = "internal";
            return true;
        case "sink.emit":
            code = "SINK_DELIVERY_FAILED";
            category = "transport";
            return true;
        case "stream.deliver":
            code = "STREAM_DELIVERY_FAILED";
            category = "transport";
            return true;
        default:
            code = "EXECUTION_INTERNAL";
            category = "internal";
            return false;
    }
}

CandidateError classify(Throwable error, string operation) {
    auto existing = cast(CandidateError) error;
    if (existing !is null) return existing;
    auto praxo = cast(PraxoError) error;
    if (praxo !is null) {
        string category;
        string owner;
        if (knownCategory(praxo.code, category, owner)) {
            if (owner !is null) {
                return new CandidateError(praxo.code, category, owner, praxo.msg, error);
            }
            if (supportsOperation(praxo.code, operation)) {
                return new CandidateError(praxo.code, category, operation, praxo.msg, error);
            }
        }
    }
    string code;
    string category;
    if (fallback(operation, code, category)) {
        return new CandidateError(code, category, operation, error.msg, error);
    }
    return new CandidateError("EXECUTION_INTERNAL", "internal", "run.execute",
        error.msg, error);
}

T boundaryCall(T)(string operation, T delegate() action) {
    try {
        return action();
    } catch (Exception error) {
        auto classified = classify(error, operation);
        if (classified is error) throw error;
        throw classified;
    }
}
