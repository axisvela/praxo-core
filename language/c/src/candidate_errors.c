#include "praxo_candidate.h"

#include <string.h>

typedef struct {
    const char *code;
    const char *category;
    const char *op1;
    const char *op2;
    const char *op3;
    const char *op4;
} KnownCode;

typedef struct {
    const char *boundary;
    const char *code;
    const char *category;
    const char *operation;
} Boundary;

static const KnownCode KNOWN[] = {
    {"AGENT_MAX_STEPS", "resource", "run.execute", NULL, NULL, NULL},
    {"AGENT_MAX_TOKENS", "resource", "run.execute", NULL, NULL, NULL},
    {"AGENT_APPROVAL_DENIED", "governance", "approval.decide", "tool.authorize", NULL, NULL},
    {"AGENT_INTERRUPT_UNHANDLED", "configuration", "approval.decide", NULL, NULL, NULL},
    {"AGENT_CONTEXT_BUDGET", "resource", "context.prepare", NULL, NULL, NULL},
    {"AGENT_SUBAGENT_UPDATE_UNSUPPORTED", "lifecycle", "subagent.update", NULL, NULL, NULL},
    {"AGENT_RUBRIC_FAILED", "governance", "evaluation.grade", NULL, NULL, NULL},
    {"AGENT_INTERRUPT_DECISION_INVALID", "governance", "approval.decide", NULL, NULL, NULL},
    {"AGENT_MODEL_CALL_LIMIT", "resource", "model.generate", "model.stream", NULL, NULL},
    {"AGENT_TOOL_CALL_LIMIT", "resource", "tool.invoke", NULL, NULL, NULL},
    {"AGENT_STRUCTURED_OUTPUT", "model", "model.generate", "model.stream", "middleware.invoke", NULL},
    {"AGENT_TOOL_NOT_SELECTED", "governance", "tool.authorize", NULL, NULL, NULL},
    {"CHECKPOINT_TYPE_NOT_ALLOWED", "governance", "checkpoint.decode", NULL, NULL, NULL},
    {"HTTP_BODY_TOO_LARGE", "resource", "http.read", NULL, NULL, NULL},
    {"PLUGIN_NOT_ACTIVE", "lifecycle", "plugin.transition", NULL, NULL, NULL},
    {"PLUGIN_INVALID_TRANSITION", "lifecycle", "plugin.transition", NULL, NULL, NULL},
    {"PLUGIN_DRAIN_TIMEOUT", "lifecycle", "plugin.drain", NULL, NULL, NULL},
    {"PLUGIN_DRAIN_CANCELED", "lifecycle", "plugin.drain", NULL, NULL, NULL},
    {"PLUGIN_INFLIGHT_UNDERFLOW", "internal", "plugin.release", NULL, NULL, NULL},
    {"AGENT_ABORTED", "lifecycle", "run.execute", NULL, NULL, NULL},
    {"AGENT_CANCELLED", "lifecycle", "run.execute", "model.generate", "model.stream", "tool.invoke"},
    {"AGENT_INVALID_OPTIONS", "configuration", "run.validate", NULL, NULL, NULL},
    {"AGENT_POLICY_DENIED", "governance", "policy.authorize", NULL, NULL, NULL},
    {"AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize", NULL, NULL, NULL},
    {"POLICY_ERROR", "governance", "policy.authorize", "run.validate", NULL, NULL},
    {"TOOL_NOT_FOUND", "tool", "tool.resolve", NULL, NULL, NULL},
    {"AGENT_MIDDLEWARE", "internal", "middleware.invoke", NULL, NULL, NULL},
    {"AGENT_STREAM", "lifecycle", "model.stream", "stream.deliver", NULL, NULL},
    {"MODEL_CONFIG", "configuration", "run.validate", NULL, NULL, NULL},
    {"MODEL_HTTP", "transport", "model.generate", "model.stream", NULL, NULL},
    {"MODEL_RESPONSE", "model", "model.generate", "model.stream", NULL, NULL},
    {"MODEL_STREAM", "model", "model.stream", NULL, NULL, NULL},
    {"TOOL_RESULT", "tool", "tool.result", NULL, NULL, NULL},
    {"AGENT_OFFLOAD", "internal", "tool.result", NULL, NULL, NULL},
    {"PRAXO_ERROR", "internal", "run.execute", NULL, NULL, NULL},
    {"CHECKPOINT_ERROR", "lifecycle", "checkpoint.store", NULL, NULL, NULL},
    {"PLUGIN_INVALID_MANIFEST", "configuration", "plugin.validate", NULL, NULL, NULL},
    {"MCP_ERROR", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_PROTOCOL", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_TRANSPORT", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_HANDSHAKE", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_PAGINATION", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_DUPLICATE_TOOL", "configuration", "mcp.call", NULL, NULL, NULL},
    {"MCP_TOOL_ERROR", "tool", "mcp.call", NULL, NULL, NULL},
    {"MCP_RPC", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_TIMEOUT", "transport", "mcp.call", NULL, NULL, NULL},
    {"MCP_CLOSED", "lifecycle", "mcp.call", NULL, NULL, NULL},
    {"MCP_CANCELLED", "lifecycle", "mcp.call", NULL, NULL, NULL},
    {"AGENT_MODEL_REQUIRED", "configuration", "run.validate", NULL, NULL, NULL},
    {"AGENT_POLICY_REQUIRED", "configuration", "run.validate", NULL, NULL, NULL},
    {"AGENT_TOOL_SCOPE_REQUIRED", "configuration", "run.validate", NULL, NULL, NULL},
    {"AGENT_POLICY_FAILED", "governance", "policy.authorize", NULL, NULL, NULL},
    {"AGENT_MODEL_FAILED", "model", "model.generate", "model.stream", NULL, NULL},
    {"MODEL_OPERATION_UNSUPPORTED", "model", "model.generate", "model.stream", NULL, NULL},
    {"TOOL_ARGUMENTS_INVALID", "tool", "tool.validate", NULL, NULL, NULL},
    {"TOOL_INVOCATION_FAILED", "tool", "tool.invoke", NULL, NULL, NULL},
    {"AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute", "model.generate", "model.stream", "tool.invoke"},
    {"MIDDLEWARE_FAILED", "internal", "middleware.invoke", NULL, NULL, NULL},
    {"HOOK_FAILED", "internal", "hook.invoke", NULL, NULL, NULL},
    {"SINK_DELIVERY_FAILED", "transport", "sink.emit", NULL, NULL, NULL},
    {"STREAM_DELIVERY_FAILED", "transport", "stream.deliver", NULL, NULL, NULL},
    {"EXECUTION_CLEANUP_FAILED", "lifecycle", "run.cleanup", NULL, NULL, NULL},
    {"EXECUTION_INTERNAL", "internal", "run.execute", NULL, NULL, NULL}
};

static const Boundary BOUNDARIES[] = {
    {"run.validate", "AGENT_INVALID_OPTIONS", "configuration", "run.validate"},
    {"run.validate.policy", "AGENT_POLICY_REQUIRED", "configuration", "run.validate"},
    {"run.validate.scope", "AGENT_TOOL_SCOPE_REQUIRED", "configuration", "run.validate"},
    {"run.validate.model", "AGENT_MODEL_REQUIRED", "configuration", "run.validate"},
    {"policy.authorize", "AGENT_POLICY_FAILED", "governance", "policy.authorize"},
    {"tool.authorize", "AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize"},
    {"approval.decide", "AGENT_INTERRUPT_DECISION_INVALID", "governance", "approval.decide"},
    {"model.generate", "AGENT_MODEL_FAILED", "model", "model.generate"},
    {"model.invalid-response", "MODEL_RESPONSE", "model", "model.generate"},
    {"model.stream", "MODEL_STREAM", "model", "model.stream"},
    {"model.unsupported", "MODEL_OPERATION_UNSUPPORTED", "model", "model.stream"},
    {"tool.resolve", "TOOL_NOT_FOUND", "tool", "tool.resolve"},
    {"tool.validate", "TOOL_ARGUMENTS_INVALID", "tool", "tool.validate"},
    {"tool.invoke", "TOOL_INVOCATION_FAILED", "tool", "tool.invoke"},
    {"tool.result", "TOOL_RESULT", "tool", "tool.result"},
    {"context.prepare", "AGENT_CONTEXT_BUDGET", "resource", "context.prepare"},
    {"subagent.update", "AGENT_SUBAGENT_UPDATE_UNSUPPORTED", "lifecycle", "subagent.update"},
    {"evaluation.grade", "AGENT_RUBRIC_FAILED", "governance", "evaluation.grade"},
    {"middleware.invoke", "MIDDLEWARE_FAILED", "internal", "middleware.invoke"},
    {"hook.invoke", "HOOK_FAILED", "internal", "hook.invoke"},
    {"sink.emit", "SINK_DELIVERY_FAILED", "transport", "sink.emit"},
    {"stream.deliver", "STREAM_DELIVERY_FAILED", "transport", "stream.deliver"},
    {"run.cleanup", "EXECUTION_CLEANUP_FAILED", "lifecycle", "run.cleanup"},
    {"run.execute", "EXECUTION_INTERNAL", "internal", "run.execute"},
    {"checkpoint.decode", "CHECKPOINT_TYPE_NOT_ALLOWED", "governance", "checkpoint.decode"},
    {"checkpoint.store", "CHECKPOINT_ERROR", "lifecycle", "checkpoint.store"},
    {"plugin.validate", "PLUGIN_INVALID_MANIFEST", "configuration", "plugin.validate"},
    {"plugin.transition", "PLUGIN_INVALID_TRANSITION", "lifecycle", "plugin.transition"},
    {"plugin.drain", "PLUGIN_DRAIN_TIMEOUT", "lifecycle", "plugin.drain"},
    {"plugin.release", "PLUGIN_INFLIGHT_UNDERFLOW", "internal", "plugin.release"},
    {"http.read", "HTTP_BODY_TOO_LARGE", "resource", "http.read"},
    {"mcp.call", "MCP_ERROR", "transport", "mcp.call"}
};

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static const Boundary *find_boundary(const char *boundary) {
    if (boundary == NULL) {
        return NULL;
    }
    for (size_t index = 0; index < sizeof(BOUNDARIES) / sizeof(BOUNDARIES[0]); index++) {
        if (same(BOUNDARIES[index].boundary, boundary)) {
            return &BOUNDARIES[index];
        }
    }
    return NULL;
}

static const KnownCode *find_known(const char *code) {
    if (code == NULL) {
        return NULL;
    }
    for (size_t index = 0; index < sizeof(KNOWN) / sizeof(KNOWN[0]); index++) {
        if (same(KNOWN[index].code, code)) {
            return &KNOWN[index];
        }
    }
    return NULL;
}

static bool operation_in(const KnownCode *known, const char *operation) {
    return same(known->op1, operation) || same(known->op2, operation)
        || same(known->op3, operation) || same(known->op4, operation);
}

static size_t operation_count(const KnownCode *known) {
    size_t count = 0;
    if (known->op1 != NULL) count++;
    if (known->op2 != NULL) count++;
    if (known->op3 != NULL) count++;
    if (known->op4 != NULL) count++;
    return count;
}

static void set_classification(PxCandidateFailure *out, const char *code,
        const char *category, const char *operation, const char *cause) {
    out->code = code;
    out->category = category;
    out->operation = operation;
    out->cause = cause;
}

void px_candidate_failure_init(PxCandidateFailure *failure) {
    if (failure == NULL) {
        return;
    }
    set_classification(failure, NULL, NULL, NULL, NULL);
}

void px_candidate_controls_init(PxCandidateControls *controls) {
    if (controls == NULL) {
        return;
    }
    controls->tool_scope = NULL;
    controls->tool_scope_count = 0;
    controls->tool_scope_provided = false;
    controls->allow_without_policy = false;
    controls->allow_all_registered_tools = false;
    controls->registered_tools = NULL;
    controls->registered_tools_count = 0;
    controls->require_stream = false;
    controls->on_run_failed = NULL;
    controls->event_ctx = NULL;
    controls->on_delivery_failure = NULL;
    controls->delivery_ctx = NULL;
}

bool px_candidate_boundary(const char *boundary, PxCandidateFailure *out) {
    if (out == NULL) {
        return false;
    }
    px_candidate_failure_init(out);
    const Boundary *found = find_boundary(boundary);
    if (found == NULL) {
        return false;
    }
    set_classification(out, found->code, found->category, found->operation,
        NULL);
    return true;
}

bool px_candidate_classify(const char *code, const char *boundary,
        PxCandidateFailure *out) {
    if (out == NULL) {
        return false;
    }
    px_candidate_failure_init(out);
    if (code == NULL) {
        return true;
    }
    const KnownCode *known = find_known(code);
    if (known != NULL) {
        size_t count = operation_count(known);
        if (count == 1) {
            set_classification(out, code, known->category, known->op1, code);
            return true;
        }
        if (count == 0) {
            set_classification(out, code, known->category, NULL, code);
            return true;
        }
        const Boundary *owner = find_boundary(boundary);
        const char *operation = owner == NULL ? NULL : owner->operation;
        if (operation_in(known, operation)) {
            set_classification(out, code, known->category, operation, code);
            return true;
        }
        set_classification(out, "EXECUTION_INTERNAL", "internal",
            "run.execute", code);
        return false;
    }
    const Boundary *owner = find_boundary(boundary);
    if (owner != NULL) {
        set_classification(out, owner->code, owner->category,
            owner->operation, code);
        return true;
    }
    set_classification(out, "EXECUTION_INTERNAL", "internal", "run.execute",
        code);
    return false;
}

PxValue *px_candidate_failure_project(PxArena *arena,
        const PxCandidateFailure *failure) {
    if (arena == NULL || failure == NULL || failure->code == NULL) {
        return NULL;
    }
    PxValue *projection = px_obj(arena);
    px_obj_set(arena, projection, "code", px_str(arena, failure->code));
    px_obj_set(arena, projection, "category",
        px_str(arena, failure->category == NULL ? "internal" : failure->category));
    px_obj_set(arena, projection, "operation",
        px_str(arena, failure->operation == NULL ? "run.execute" : failure->operation));
    return projection;
}
