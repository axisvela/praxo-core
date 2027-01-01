lifecycle_mode = "lifecycle-v1"
lifecycle_kinds = c("run", "policy", "modelAction", "modelAttempt",
                    "toolAction", "toolAttempt")
lifecycle_phases = c("start", "end")
lifecycle_outcomes = c("completed", "policy-denied", "failed",
                       "cancelled", "timeout", "unknown")
lifecycle_span_names = list(
  run = "agent.run",
  policy = "policy.evaluate",
  modelAction = "model.generate",
  modelAttempt = "model.attempt",
  toolAction = "tool.invoke",
  toolAttempt = "tool.attempt"
)
lifecycle_metrics = c("praxo.execution.runs",
                      "praxo.execution.run.duration",
                      "praxo.execution.attempts")
lifecycle_legacy_failure_metric = "praxo.execution.failures"

lifecycle_operation = function(kind) {
  if (identical(kind, "policy")) return("policy.authorize")
  if (kind %in% c("modelAction", "modelAttempt")) return("model.generate")
  if (kind %in% c("toolAction", "toolAttempt")) return("tool.invoke")
  "run.execute"
}

lifecycle_error_code = function(error) {
  if (is.null(error)) return("")
  if (inherits(error, "praxo_error") && is.character(error$code) &&
      length(error$code) == 1L) return(error$code)
  if (is.list(error)) {
    code <- error$code
    if (is.character(code) && length(code) == 1L && !is.na(code)) return(code)
  }
  if (is.character(error) && length(error) == 1L && !is.na(error)) return(error)
  "EXECUTION_INTERNAL"
}

lifecycle_error_category = function(code) {
  if (code %in% c("AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED",
                  "AGENT_TOOL_NOT_ALLOWED", "AGENT_TOOL_NOT_SELECTED",
                  "POLICY_ERROR", "AGENT_INTERRUPT_DECISION_INVALID")) {
    return("governance")
  }
  if (code %in% c("AGENT_INVALID_OPTIONS", "AGENT_MODEL_REQUIRED",
                  "AGENT_POLICY_REQUIRED", "AGENT_TOOL_SCOPE_REQUIRED",
                  "AGENT_INTERRUPT_UNHANDLED")) {
    return("configuration")
  }
  if (code %in% c("AGENT_MAX_STEPS", "AGENT_MAX_TOKENS", "AGENT_CONTEXT_BUDGET",
                  "AGENT_TOOL_CALL_LIMIT", "AGENT_MODEL_CALL_LIMIT")) {
    return("resource")
  }
  if (code %in% c("MODEL_CONFIG", "MODEL_RESPONSE", "MODEL_STREAM",
                  "MODEL_OPERATION_UNSUPPORTED")) return("model")
  if (identical(code, "MODEL_HTTP")) return("transport")
  if (code %in% c("TOOL_NOT_FOUND", "TOOL_INVOCATION_FAILED", "TOOL_RESULT",
                  "TOOL_ARGUMENTS_INVALID", "TOOL_ERROR")) return("tool")
  if (code %in% c("AGENT_CANCELLED", "AGENT_ABORTED", "AGENT_DEADLINE_EXCEEDED",
                  "EXECUTION_CLEANUP_FAILED")) return("lifecycle")
  "internal"
}

lifecycle_error_operation = function(code, operation = "") {
  if (code %in% c("AGENT_POLICY_DENIED", "AGENT_POLICY_FAILED", "POLICY_ERROR")) {
    return("policy.authorize")
  }
  if (code %in% c("AGENT_APPROVAL_DENIED", "AGENT_INTERRUPT_UNHANDLED",
                  "AGENT_INTERRUPT_DECISION_INVALID")) return("approval.decide")
  if (identical(code, "TOOL_NOT_FOUND")) return("tool.resolve")
  if (identical(code, "TOOL_RESULT")) return("tool.result")
  if (identical(code, "TOOL_ARGUMENTS_INVALID")) return("tool.validate")
  if (code %in% c("TOOL_INVOCATION_FAILED", "TOOL_ERROR")) return("tool.invoke")
  if (nzchar(operation)) return(operation)
  if (code %in% c("AGENT_CANCELLED", "AGENT_ABORTED",
                  "AGENT_DEADLINE_EXCEEDED")) return("run.execute")
  "run.execute"
}

lifecycle_error_class = function(error, operation = "") {
  code <- lifecycle_error_code(error)
  list(code = code,
       category = lifecycle_error_category(code),
       operation = lifecycle_error_operation(code, operation))
}

lifecycle_outcome = function(error) {
  if (is.null(error)) return("completed")
  code <- lifecycle_error_code(error)
  if (code %in% c("AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED")) {
    return("policy-denied")
  }
  if (code %in% c("AGENT_CANCELLED", "AGENT_ABORTED")) return("cancelled")
  if (identical(code, "AGENT_DEADLINE_EXCEEDED")) return("timeout")
  "failed"
}

lifecycle_event = function(kind, phase, run_id = "", root_run_id = "",
                           parent_run_id = "", action_id = "", attempt_id = "",
                           session_id = "", at = NULL, outcome = "",
                           error = NULL, error_class = NULL, operation = "",
                           traceparent = NULL, tracestate = NULL) {
  if (is.null(at)) at <- as.numeric(Sys.time())
  if (is.null(error_class) && !is.null(error)) {
    error_class <- lifecycle_error_class(error, operation)
  }
  if (!nzchar(outcome) && !is.null(error_class)) {
    outcome <- lifecycle_outcome(error)
  }
  if (!nzchar(outcome) && identical(phase, "end")) outcome <- "completed"
  event <- list(
    kind = as.character(kind)[[1L]],
    phase = as.character(phase)[[1L]],
    run_id = as.character(run_id %||% "")[[1L]],
    root_run_id = as.character(root_run_id %||% "")[[1L]],
    parent_run_id = as.character(parent_run_id %||% "")[[1L]],
    action_id = as.character(action_id %||% "")[[1L]],
    attempt_id = as.character(attempt_id %||% "")[[1L]],
    session_id = as.character(session_id %||% "")[[1L]],
    at = as.numeric(at),
    outcome = as.character(outcome)[[1L]],
    error = error_class,
    traceparent = traceparent,
    tracestate = tracestate
  )
  class(event) <- c("praxo_lifecycle_event", "list")
  event
}

lifecycle_observe = function(observer, event) {
  if (is.null(observer)) return(invisible(NULL))
  tryCatch({
    if (is.function(observer)) {
      observer(event)
    } else if (is.list(observer) || is.environment(observer)) {
      handler <- observer$observe_lifecycle
      if (is.null(handler)) handler <- observer$observe
      if (is.function(handler)) handler(event)
    }
  }, error = function(caught) NULL)
  invisible(NULL)
}

lifecycle_span = function(observer, kind, action_id = "", attempt_id = "",
                          correlation = NULL, operation = "", fn) {
  if (is.null(observer)) return(fn())
  run_id <- if (is.list(correlation)) correlation$runId %||% "" else ""
  root_id <- if (is.list(correlation)) correlation$rootRunId %||% "" else ""
  parent_id <- if (is.list(correlation)) correlation$parentRunId %||% "" else ""
  session_id <- if (is.list(correlation)) correlation$sessionId %||% "" else ""
  lifecycle_observe(observer, lifecycle_event(kind, "start",
    run_id = run_id, root_run_id = root_id, parent_run_id = parent_id,
    action_id = action_id, attempt_id = attempt_id, session_id = session_id))
  result <- tryCatch(list(value = fn(), error = NULL),
                     error = function(caught) list(value = NULL, error = caught))
  if (is.null(result$error)) {
    lifecycle_observe(observer, lifecycle_event(kind, "end",
      run_id = run_id, root_run_id = root_id, parent_run_id = parent_id,
      action_id = action_id, attempt_id = attempt_id, session_id = session_id,
      operation = operation))
  } else {
    lifecycle_observe(observer, lifecycle_event(kind, "end",
      run_id = run_id, root_run_id = root_id, parent_run_id = parent_id,
      action_id = action_id, attempt_id = attempt_id, session_id = session_id,
      error = result$error, operation = operation))
    stop(result$error)
  }
  result$value
}
