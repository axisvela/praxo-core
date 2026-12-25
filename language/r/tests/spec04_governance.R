patch_args <- function(value, patch) {
  for (key in names(patch)) {
    if (is.list(patch[[key]]) && is.list(value[[key]])) {
      value[[key]] <- patch_args(value[[key]], patch[[key]])
    } else value[[key]] <- patch[[key]]
  }
  value
}
governance_count <- 0L
for (vector in fixture("governance.json")$vectors) {
  if (!identical(vector$scope, "common")) next
  local({
    v <- vector
    invocations <- list()
    invoked_names <- character()
    authorized_names <- character()
    events <- character()
    tools <- lapply(v$tools, function(name) {
      list(name = name, invoke = function(arguments) {
        invocations[[length(invocations) + 1L]] <<- arguments
        invoked_names <<- c(invoked_names, name)
        arguments
      })
    })
    policy <- function(action) {
      if (action$kind != "tool.invoke") return(list(allowed = TRUE))
      authorized_names <<- c(authorized_names, action$toolName)
      if (identical(action$toolName, v$policyErrorOnTool)) stop("backend unavailable")
      p <- v$policy
      allowed <- !(action$toolName %in% unlist(p$denyTools))
      path <- p$allowNestedPath %||% p$allowArgument
      if (!is.null(path)) {
        value <- action$arguments
        for (part in strsplit(path, ".", fixed = TRUE)[[1L]]) value <- value[[part]]
        allowed <- allowed && value %in% unlist(p$allowValues)
      }
      list(allowed = allowed, reason = "denied")
    }
    middleware <- list(list(before_tool = function(call) {
      call$arguments <- patch_args(call$arguments, v$beforeToolPatch %||% v$beforeToolDeepPatch)
      if (!is.null(v$beforeToolRename)) call$name <- v$beforeToolRename
      call
    }))
    decision <- function(request) {
      if (!is.null(v$approvalCallbackPatch)) {
        request$call$arguments <- patch_args(request$call$arguments, v$approvalCallbackPatch)
      }
      interrupt_decision(v$interrupt, arguments = v$interruptArguments)
    }
    options <- candidate_options(
      scripted_model(v$script), tools = tools, policy = policy, scope = unlist(v$tools),
      middleware = middleware, max_steps = v$maxSteps,
      interrupt_on = v$interruptTool %||% character(), on_interrupt_decision = decision,
      events = list(emit = function(event) events <<- c(events, event$type)))
    result <- tryCatch(candidate_runner(options)("go"), error = function(error) error)
    matches <- function(expected) {
      if (!identical(inherits(result, "error"), isTRUE(expected$error))) return(FALSE)
      if (!is.null(expected$errorCode) && !identical(result$code, expected$errorCode)) return(FALSE)
      if (!is.null(expected$errorContains) &&
          !grepl(expected$errorContains, paste(conditionMessage(result),
            if (!is.null(result$cause)) conditionMessage(result$cause) else ""), fixed = TRUE)) return(FALSE)
      if (!is.null(expected$output) && !identical(result$output, expected$output)) return(FALSE)
      if (!is.null(expected$toolInvocations) && length(invocations) != expected$toolInvocations) return(FALSE)
      if (!is.null(expected$invokedArguments) && !json_equals(invocations, expected$invokedArguments)) return(FALSE)
      if (!is.null(expected$invokedToolNames) &&
          !identical(invoked_names, unlist(expected$invokedToolNames))) return(FALSE)
      if (!is.null(expected$lastAuthorizedToolName) &&
          !identical(tail(authorized_names, 1L), expected$lastAuthorizedToolName)) return(FALSE)
      if (!is.null(expected$events) && !identical(events, unlist(expected$events))) return(FALSE)
      TRUE
    }
    outcomes <- v$expect$acceptedOutcomes %||% list(v$expect)
    check(any(vapply(outcomes, matches, logical(1))), paste(v$id, "outcome mismatch",
          if (inherits(result, "error")) conditionMessage(result) else result$output))
    if (!inherits(result, "error")) {
      recorded <- Filter(function(m) length(m$toolCalls) > 0, result$messages)[[1L]]$toolCalls
      equal(lapply(recorded, function(c) c$arguments), invocations, paste(v$id, "history arguments"))
      equal(lapply(recorded, function(c) c$name), as.list(invoked_names), paste(v$id, "history target"))
      results <- Filter(function(m) m$role == "tool", result$messages)
      equal(lapply(recorded, function(c) c$id), lapply(results, function(m) m$toolId),
            paste(v$id, "history result IDs"))
    }
  })
  governance_count <- governance_count + 1L
}
stopifnot(governance_count == 11L)
local({
  args <- new.env(parent = emptyenv())
  args$nested <- new.env(parent = emptyenv())
  args$nested$value <- "original"
  effects <- 0L
  model <- scripted_model(list(list(toolCalls = list(tool_call("c", "write", args))),
                              list(content = "done")))
  options <- candidate_options(model, scope = "write", policy = allow,
    tools = list(list(name = "write", invoke = function(arguments) {
      stopifnot(identical(arguments$nested$value, "original"))
      effects <<- effects + 1L
      "ok"
    })), interrupt_on = "write",
    on_interrupt_decision = function(request) {
      request$call$name <- "other"
      request$call$arguments$nested$value <- "mutated"
      interrupt_decision("approve")
    })
  result <- candidate_run(options, "go")
  stopifnot(effects == 1L, result$messages[[2]]$toolCalls[[1]]$name == "write")
})
cat("governance native: 11 common + 1 reference-alias approval edge passed\n")
