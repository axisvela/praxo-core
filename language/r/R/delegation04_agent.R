delegation04_require <- function(reason, unit) {
  if (identical(reason, "dispatched")) return(invisible(NULL))
  code <- switch(reason,
    `budget-denied` = if (unit == "modelCalls") "AGENT_MODEL_CALL_LIMIT" else "AGENT_TOOL_CALL_LIMIT",
    `scope-denied` = "AGENT_TOOL_NOT_ALLOWED", cancelled = "AGENT_CANCELLED",
    `policy-denied` = "AGENT_POLICY_DENIED", `policy-error` = "AGENT_POLICY_FAILED",
    "AGENT_INVALID_OPTIONS")
  praxo_error(code, paste0("delegation: ", reason))
}

delegation04_submit <- function(manager, parent, request, options, prompt,
                                child_policy = NULL) {
  if (!inherits(options, "praxo_candidate_options")) {
    praxo_error("AGENT_INVALID_OPTIONS", "governed Agent options required")
  }
  candidate_call("run.validate", candidate_prepare(options))
  if (!is.null(options$on_delta) || !is.null(options$streaming_model)) {
    praxo_error("AGENT_INVALID_OPTIONS", "governed delegation requires a non-streaming model")
  }
  frozen <- as.list.environment(options, all.names = TRUE)
  frozen$tools <- candidate_registry(frozen$tools)
  local_policy <- options$policy
  validate_decision <- function(decision) {
    if (!is.list(decision) || is.data.frame(decision) ||
        inherits(decision, "condition") || inherits(decision, "error")) {
      praxo_error("AGENT_POLICY_FAILED", "policy: invalid authorization decision")
    }
    allowed <- decision[["allowed"]]
    if (!is.logical(allowed) || length(allowed) != 1L || is.na(allowed)) {
      praxo_error("AGENT_POLICY_FAILED", "policy: invalid authorization decision")
    }
    reason <- decision[["reason"]]
    if (is.null(reason)) {
      reason <- ""
    } else if (!is.character(reason) || length(reason) != 1L || is.na(reason)) {
      praxo_error("AGENT_POLICY_FAILED", "policy: invalid authorization decision")
    }
    list(allowed = allowed, reason = reason)
  }
  runner <- function(handle) {
    context <- manager$context(handle)
    source <- list2env(frozen, parent = emptyenv())
    class(source) <- "praxo_candidate_options"
    source$scope <- context$tools
    source$allow_all_tools <- FALSE
    source$registered_snapshot <- NULL
    source$max_parallel_tools <- 0L
    source$allow_no_policy <- FALSE
    inherited <- context$policies
    if (!is.null(local_policy)) inherited <- c(inherited, list(local_policy))
    source$policy <- function(action) {
      current <- manager$context(handle)
      if (current$cancelled) praxo_error("AGENT_CANCELLED", "delegation cancelled")
      if (current$policyError) praxo_error("AGENT_POLICY_FAILED", "parent policy failed")
      if (action$kind == "tool.invoke" &&
          (action$toolName %in% current$denied || !(action$toolName %in% current$tools))) {
        return(list(allowed = FALSE, reason = "inherited tool denial"))
      }
      for (policy in inherited) {
        decision <- tryCatch(policy(action), error = function(error) {
          praxo_error("AGENT_POLICY_FAILED", "inherited policy failed")
        })
        decision <- validate_decision(decision)
        if (!isTRUE(decision$allowed)) return(decision)
      }
      list(allowed = TRUE)
    }
    model <- source$model
    source$model <- function(request) {
      delegation04_require(manager$call(handle, "modelCalls"), "modelCalls")
      model(request)
    }
    source$streaming_model <- NULL
    source$on_delta <- NULL
    source$tools <- lapply(source$tools, function(tool) {
      name <- tool$name
      invoke <- tool$invoke
      tool$invoke <- function(arguments) {
        decision <- validate_decision(
          source$policy(list(kind = "tool.invoke", toolName = name, arguments = arguments))
        )
        if (!isTRUE(decision$allowed)) praxo_error("AGENT_POLICY_DENIED", "inherited final tool denied")
        delegation04_require(manager$call(handle, "toolCalls", name), "toolCalls")
        invoke(arguments)
      }
      tool
    })
    previous_cancel <- source$cancellation
    source$cancellation <- function() {
      manager$context(handle)$cancelled ||
        (!is.null(previous_cancel) && isTRUE(previous_cancel()))
    }
    candidate_run(source, prompt)
  }
  manager$launch(parent, request, runner, child_policy)
}
