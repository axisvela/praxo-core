candidate_known <- list(
  AGENT_MODEL_REQUIRED = list(category = "configuration", operation = "run.validate"),
  AGENT_POLICY_REQUIRED = list(category = "configuration", operation = "run.validate"),
  AGENT_TOOL_SCOPE_REQUIRED = list(category = "configuration", operation = "run.validate"),
  AGENT_INVALID_OPTIONS = list(category = "configuration", operation = "run.validate"),
  AGENT_POLICY_DENIED = list(category = "governance", operation = "policy.authorize"),
  AGENT_TOOL_NOT_ALLOWED = list(category = "governance", operation = "tool.authorize"),
  AGENT_TOOL_NOT_SELECTED = list(category = "governance", operation = "tool.authorize"),
  AGENT_INTERRUPT_UNHANDLED = list(category = "configuration", operation = "approval.decide"),
  AGENT_INTERRUPT_DECISION_INVALID = list(category = "governance", operation = "approval.decide"),
  TOOL_NOT_FOUND = list(category = "tool", operation = "tool.resolve"),
  TOOL_RESULT = list(category = "tool", operation = "tool.result"),
  AGENT_MAX_STEPS = list(category = "resource", operation = "run.execute"),
  AGENT_MAX_TOKENS = list(category = "resource", operation = "run.execute"),
  AGENT_CONTEXT_BUDGET = list(category = "resource", operation = "context.prepare"),
  AGENT_TOOL_CALL_LIMIT = list(category = "resource", operation = "tool.invoke"),
  AGENT_SUBAGENT_UPDATE_UNSUPPORTED = list(category = "lifecycle", operation = "subagent.update"),
  AGENT_RUBRIC_FAILED = list(category = "governance", operation = "evaluation.grade"),
  CHECKPOINT_TYPE_NOT_ALLOWED = list(category = "governance", operation = "checkpoint.decode"),
  HTTP_BODY_TOO_LARGE = list(category = "resource", operation = "http.read"),
  PLUGIN_NOT_ACTIVE = list(category = "lifecycle", operation = "plugin.transition"),
  PLUGIN_INVALID_TRANSITION = list(category = "lifecycle", operation = "plugin.transition"),
  PLUGIN_DRAIN_TIMEOUT = list(category = "lifecycle", operation = "plugin.drain"),
  PLUGIN_DRAIN_CANCELED = list(category = "lifecycle", operation = "plugin.drain"),
  PLUGIN_INFLIGHT_UNDERFLOW = list(category = "internal", operation = "plugin.release"),
  AGENT_ABORTED = list(category = "lifecycle", operation = "run.execute"),
  AGENT_MIDDLEWARE = list(category = "internal", operation = "middleware.invoke"),
  AGENT_STREAM = list(category = "lifecycle", operation = NA_character_),
  AGENT_OFFLOAD = list(category = "internal", operation = "tool.result"),
  PRAXO_ERROR = list(category = "internal", operation = "run.execute"),
  CHECKPOINT_ERROR = list(category = "lifecycle", operation = "checkpoint.store"),
  PLUGIN_INVALID_MANIFEST = list(category = "configuration", operation = "plugin.validate"),
  MCP_ERROR = list(category = "transport", operation = "mcp.call"),
  MCP_PROTOCOL = list(category = "transport", operation = "mcp.call"),
  MCP_TRANSPORT = list(category = "transport", operation = "mcp.call"),
  MCP_HANDSHAKE = list(category = "transport", operation = "mcp.call"),
  MCP_PAGINATION = list(category = "transport", operation = "mcp.call"),
  MCP_DUPLICATE_TOOL = list(category = "configuration", operation = "mcp.call"),
  MCP_TOOL_ERROR = list(category = "tool", operation = "mcp.call"),
  MCP_RPC = list(category = "transport", operation = "mcp.call"),
  MCP_TIMEOUT = list(category = "transport", operation = "mcp.call"),
  MCP_CLOSED = list(category = "lifecycle", operation = "mcp.call"),
  MCP_CANCELLED = list(category = "lifecycle", operation = "mcp.call"),
  AGENT_POLICY_FAILED = list(category = "governance", operation = "policy.authorize"),
  AGENT_MODEL_FAILED = list(category = "model", operation = NA_character_),
  TOOL_ARGUMENTS_INVALID = list(category = "tool", operation = "tool.validate"),
  TOOL_INVOCATION_FAILED = list(category = "tool", operation = "tool.invoke"),
  AGENT_DEADLINE_EXCEEDED = list(category = "lifecycle", operation = NA_character_),
  MIDDLEWARE_FAILED = list(category = "internal", operation = "middleware.invoke"),
  HOOK_FAILED = list(category = "internal", operation = "hook.invoke"),
  SINK_DELIVERY_FAILED = list(category = "transport", operation = "sink.emit"),
  STREAM_DELIVERY_FAILED = list(category = "transport", operation = "stream.deliver"),
  EXECUTION_CLEANUP_FAILED = list(category = "lifecycle", operation = "run.cleanup"),
  EXECUTION_INTERNAL = list(category = "internal", operation = "run.execute"),
  AGENT_MODEL_CALL_LIMIT = list(category = "resource", operation = NA_character_),
  AGENT_STRUCTURED_OUTPUT = list(category = "model", operation = NA_character_),
  AGENT_CANCELLED = list(category = "lifecycle", operation = NA_character_),
  POLICY_ERROR = list(category = "governance", operation = NA_character_),
  AGENT_APPROVAL_DENIED = list(category = "governance", operation = NA_character_),
  MODEL_CONFIG = list(category = "configuration", operation = "run.validate"),
  MODEL_HTTP = list(category = "transport", operation = NA_character_),
  MODEL_RESPONSE = list(category = "model", operation = NA_character_),
  MODEL_STREAM = list(category = "model", operation = "model.stream"),
  MODEL_OPERATION_UNSUPPORTED = list(category = "model", operation = NA_character_)
)

candidate_multi <- list(
  AGENT_APPROVAL_DENIED = c("approval.decide", "tool.authorize"),
  POLICY_ERROR = c("policy.authorize", "run.validate"),
  AGENT_CANCELLED = c("run.execute", "model.generate", "model.stream", "tool.invoke"),
  AGENT_DEADLINE_EXCEEDED = c("run.execute", "model.generate", "model.stream", "tool.invoke"),
  AGENT_STREAM = c("model.stream", "stream.deliver"),
  AGENT_MODEL_CALL_LIMIT = c("model.generate", "model.stream"),
  AGENT_STRUCTURED_OUTPUT = c("model.generate", "model.stream", "middleware.invoke"),
  MODEL_HTTP = c("model.generate", "model.stream"),
  MODEL_RESPONSE = c("model.generate", "model.stream"),
  MODEL_OPERATION_UNSUPPORTED = c("model.generate", "model.stream"),
  AGENT_MODEL_FAILED = c("model.generate", "model.stream")
)

candidate_fallback <- list(
  run.validate = list(code = "AGENT_INVALID_OPTIONS", category = "configuration"),
  policy.authorize = list(code = "AGENT_POLICY_FAILED", category = "governance"),
  model.generate = list(code = "AGENT_MODEL_FAILED", category = "model"),
  model.stream = list(code = "AGENT_MODEL_FAILED", category = "model"),
  tool.resolve = list(code = "TOOL_NOT_FOUND", category = "tool"),
  tool.invoke = list(code = "TOOL_INVOCATION_FAILED", category = "tool"),
  tool.result = list(code = "TOOL_RESULT", category = "tool"),
  middleware.invoke = list(code = "MIDDLEWARE_FAILED", category = "internal"),
  hook.invoke = list(code = "HOOK_FAILED", category = "internal"),
  sink.emit = list(code = "SINK_DELIVERY_FAILED", category = "transport"),
  stream.deliver = list(code = "STREAM_DELIVERY_FAILED", category = "transport")
)

candidate_classify <- function(error, operation) {
  if (inherits(error, "praxo_candidate_error")) {
    return(list(code = error$code, category = error$category,
                operation = error$operation, cause = error$cause))
  }
  code <- if (inherits(error, "praxo_error")) error$code else ""
  known <- candidate_known[[code]]
  if (!is.null(known)) {
    owner <- known$operation
    if (!is.na(owner)) {
      return(list(code = code, category = known$category, operation = owner,
                  cause = error))
    }
    multi <- candidate_multi[[code]]
    if (!is.null(multi) && operation %in% multi) {
      return(list(code = code, category = known$category, operation = operation,
                  cause = error))
    }
  }
  fallback <- candidate_fallback[[operation]]
  if (is.null(fallback)) {
    return(list(code = "EXECUTION_INTERNAL", category = "internal",
                operation = "run.execute", cause = error))
  }
  list(code = fallback$code, category = fallback$category, operation = operation,
       cause = error)
}

candidate_projection <- function(error) {
  classified <- candidate_classify(error, "run.execute")
  list(code = classified$code, category = classified$category,
       operation = classified$operation)
}

candidate_raise <- function(classification, message = classification$code,
                            cause = classification$cause) {
  stop(structure(
    class = c("praxo_candidate_error", "praxo_error", "error", "condition"),
    list(message = message, code = classification$code,
         category = classification$category, operation = classification$operation,
         cause = cause)
  ))
}

candidate_error <- function(code, category, operation, message = code, cause = NULL) {
  candidate_raise(list(code = code, category = category, operation = operation,
                       cause = cause), message = message, cause = cause)
}

candidate_call <- function(operation, expr) {
  tryCatch(expr, error = function(error) {
    if (inherits(error, "praxo_candidate_error")) stop(error)
    candidate_raise(candidate_classify(error, operation), cause = error)
  })
}
