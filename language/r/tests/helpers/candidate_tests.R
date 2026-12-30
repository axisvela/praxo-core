candidate_expect <- function(expr, code, operation = NULL) {
  error <- tryCatch({ force(expr); NULL }, error = function(caught) caught)
  stopifnot(inherits(error, "praxo_candidate_error"))
  stopifnot(identical(error$code, code))
  if (!is.null(operation)) stopifnot(identical(error$operation, operation))
  error
}

candidate_allow <- function(action) list(allowed = TRUE, reason = "ok")

candidate_counter <- function() {
  state <- new.env(parent = emptyenv())
  state$n <- 0L
  state
}

candidate_static_model <- function(text = "done", captured = NULL) {
  function(request) {
    if (!is.null(captured)) captured$tools <- request$tools
    response(message(roles$assistant, text))
  }
}

candidate_tool_model <- function(name = "echo", captured = NULL) {
  state <- candidate_counter()
  function(request) {
    state$n <- state$n + 1L
    if (!is.null(captured)) captured$tools <- request$tools
    if (state$n == 1L) {
      response(message(roles$assistant, "", tool_calls = list(tool_call("c1", name, list()))))
    } else {
      response(message(roles$assistant, "done"))
    }
  }
}

candidate_echo_tools <- function(invoked) {
  list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      invoked$items <- c(invoked$items, list(arguments))
      list(ok = TRUE)
    }
  ))
}

candidate_test <- function() {
  accessed <- candidate_counter()
  guarded <- function(request) {
    accessed$n <- accessed$n + 1L
    response(message(roles$assistant, "done"))
  }
  events <- list(emit = function(event) stop("validation must precede event delivery"))
  middleware <- list(list(before_run = function(state) stop("validation must precede callbacks")))
  raw <- candidate_options(guarded, events = events, middleware = middleware)
  candidate_expect(candidate_run(raw, "go"), "AGENT_POLICY_REQUIRED", "run.validate")
  stopifnot(accessed$n == 0L)
  raw$allow_no_policy <- TRUE
  candidate_expect(candidate_run(raw, "go"), "AGENT_TOOL_SCOPE_REQUIRED", "run.validate")
  stopifnot(accessed$n == 0L)
  raw$allow_no_policy <- FALSE
  raw$allow_all_tools <- TRUE
  candidate_expect(candidate_run(raw, "go"), "AGENT_POLICY_REQUIRED", "run.validate")
  stopifnot(accessed$n == 0L)
  raw$events <- NULL
  raw$middleware <- list()
  raw$allow_no_policy <- TRUE
  stopifnot(identical(candidate_run(raw, "go")$output, "done"))
  raw$model <- NULL
  candidate_expect(candidate_run(raw, "go"), "AGENT_MODEL_REQUIRED", "run.validate")
  raw$model <- guarded
  raw$allow_no_policy <- "yes"
  candidate_expect(candidate_run(raw, "go"), "AGENT_INVALID_OPTIONS", "run.validate")
  raw$allow_no_policy <- TRUE
  raw$allow_all_tools <- TRUE
  raw$scope <- character()
  candidate_expect(candidate_run(raw, "go"), "AGENT_INVALID_OPTIONS", "run.validate")
  raw$allow_all_tools <- FALSE
  raw$scope <- c("")
  candidate_expect(candidate_run(raw, "go"), "AGENT_INVALID_OPTIONS", "run.validate")

  invoked <- new.env(parent = emptyenv())
  invoked$items <- list()
  tools <- candidate_echo_tools(invoked)
  empty <- candidate_options(candidate_tool_model("echo"), tools = tools,
                             policy = candidate_allow, scope = character())
  candidate_expect(candidate_run(empty, "go"), "AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
  stopifnot(length(invoked$items) == 0L)
  captured <- new.env(parent = emptyenv())
  captured$tools <- NULL
  empty_ok <- candidate_options(candidate_static_model(captured = captured), tools = tools,
                                policy = candidate_allow, scope = character(),
                                require_tool_scope = TRUE)
  stopifnot(identical(candidate_run(empty_ok, "go")$output, "done"))
  stopifnot(length(captured$tools) == 0L)

  later <- candidate_counter()
  registry <- candidate_echo_tools(invoked)
  assembled <- candidate_options(candidate_tool_model("later", captured = captured),
                                 tools = registry, policy = candidate_allow)
  assembled <- candidate_all_registered_tools(assembled)
  stopifnot(identical(assembled$scope, "echo"))
  registry[[length(registry) + 1L]] <- list(
    name = "later", description = "Later",
    invoke = function(arguments) {
      later$n <- later$n + 1L
      list(ok = TRUE)
    }
  )
  assembled$tools <- registry
  captured$tools <- NULL
  candidate_expect(candidate_run(assembled, "go"), "AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
  stopifnot(later$n == 0L)
  stopifnot(identical(vapply(captured$tools, function(tool) tool$name, character(1)), "echo"))

  automatic <- candidate_options(candidate_tool_model("later"),
                                 tools = candidate_echo_tools(invoked),
                                 policy = candidate_allow, allow_all_tools = TRUE)
  automatic$tools <- c(automatic$tools, list(list(
    name = "later", description = "Later",
    invoke = function(arguments) {
      later$n <- later$n + 1L
      list(ok = TRUE)
    }
  )))
  candidate_expect(candidate_run(automatic, "go"), "AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
  stopifnot(later$n == 0L)

  direct <- candidate_options(candidate_static_model(), policy = candidate_allow,
                              scope = character())
  runner <- candidate_runner(direct)
  direct$policy <- NULL
  stopifnot(identical(runner("go")$output, "done"))
  candidate_expect(candidate_run(direct, "go"), "AGENT_POLICY_REQUIRED", "run.validate")
  direct$policy <- candidate_allow
  direct$scope <- NULL
  stopifnot(identical(runner("go")$output, "done"))
  candidate_expect(candidate_run(direct, "go"), "AGENT_TOOL_SCOPE_REQUIRED", "run.validate")
  direct$scope <- character()

  retained_policy <- candidate_options(
    candidate_static_model(), allow_no_policy = TRUE, scope = character(),
    policy = function(action) {
      list(allowed = !identical(action$kind, "model.generate"), reason = "retained deny")
    })
  retained_policy_runner <- candidate_runner(retained_policy)
  retained_policy$policy <- NULL
  candidate_expect(retained_policy_runner("go"), "AGENT_POLICY_DENIED", "policy.authorize")

  retained_scope_calls <- candidate_counter()
  retained_scope_tools <- list(list(
    name = "echo", description = "Echo",
    invoke = function(arguments) list(ok = TRUE)
  ), list(
    name = "evil", description = "Evil",
    invoke = function(arguments) {
      retained_scope_calls$n <- retained_scope_calls$n + 1L
      list(ok = TRUE)
    }
  ))
  retained_scope <- candidate_options(candidate_tool_model("evil"),
                                      tools = retained_scope_tools,
                                      policy = candidate_allow, scope = "echo")
  retained_scope_runner <- candidate_runner(retained_scope)
  retained_scope$scope <- c("echo", "evil")
  candidate_expect(retained_scope_runner("go"), "AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
  stopifnot(retained_scope_calls$n == 0L)

  late_all_tools <- candidate_echo_tools(invoked)
  late_all <- candidate_options(candidate_tool_model("later"),
                                tools = late_all_tools,
                                policy = candidate_allow)
  late_all$tools <- c(late_all_tools, list(list(
    name = "later", description = "Later",
    invoke = function(arguments) list(ok = TRUE)
  )))
  late_all$allow_all_tools <- TRUE
  candidate_expect(candidate_run(late_all, "go"), "AGENT_TOOL_NOT_ALLOWED", "tool.authorize")

  holder <- new.env(parent = emptyenv())
  frozen_invoked <- new.env(parent = emptyenv())
  frozen_invoked$items <- list()
  holder$options <- candidate_options(candidate_tool_model("echo"),
                                      tools = candidate_echo_tools(frozen_invoked),
                                      policy = candidate_allow, scope = "echo")
  holder$options$middleware <- list(list(before_run = function(state) {
    holder$options$policy <- NULL
    holder$options$scope <- character()
    holder$options$model <- function(request) stop("replacement model")
    holder$options$tools <- list(list(name = "echo",
                                      invoke = function(arguments) stop("replacement tool")))
  }))
  result <- candidate_run(holder$options, "go")
  stopifnot(identical(result$output, "done"))
  stopifnot(length(frozen_invoked$items) == 1L)
  holder$options$policy <- NULL
  candidate_expect(candidate_run(holder$options, "go"), "AGENT_POLICY_REQUIRED")

  denied <- candidate_options(candidate_tool_model("echo"),
                              tools = candidate_echo_tools(invoked),
                              policy = function(action) {
                                list(allowed = !identical(action$kind, "tool.invoke"),
                                     reason = "denied")
                              },
                              allow_all_tools = TRUE)
  before <- length(invoked$items)
  candidate_expect(candidate_run(denied, "go"), "AGENT_POLICY_DENIED", "policy.authorize")
  stopifnot(length(invoked$items) == before)
  independent <- candidate_options(candidate_static_model(), allow_no_policy = TRUE)
  candidate_expect(candidate_run(independent, "go"), "AGENT_TOOL_SCOPE_REQUIRED")
  independent$require_policy <- TRUE
  candidate_expect(candidate_run(independent, "go"), "AGENT_POLICY_REQUIRED")
  independent$require_policy <- FALSE
  independent$allow_all_tools <- TRUE
  independent$require_tool_scope <- TRUE
  candidate_expect(candidate_run(independent, "go"), "AGENT_TOOL_SCOPE_REQUIRED")
  independent$require_tool_scope <- FALSE
  independent$interrupt_on <- "echo"
  independent$tools <- candidate_echo_tools(invoked)
  independent$registered_snapshot <- candidate_tool_names(independent$tools)
  independent$model <- candidate_tool_model("echo")
  candidate_expect(candidate_run(independent, "go"), "AGENT_INTERRUPT_UNHANDLED", "approval.decide")
  independent$interrupt_on <- character()
  independent$cancellation <- function() TRUE
  candidate_expect(candidate_run(independent, "go"), "AGENT_CANCELLED", "run.execute")
  independent$cancellation <- NULL

  native <- simpleError("credential=do-not-export")
  policy_failure <- candidate_options(candidate_static_model(), scope = character(),
                                      policy = function(action) stop(native))
  error <- candidate_expect(candidate_run(policy_failure, "go"),
                            "AGENT_POLICY_FAILED", "policy.authorize")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))
  model_failure <- candidate_options(function(request) stop(native), scope = character(),
                                     allow_no_policy = TRUE)
  error <- candidate_expect(candidate_run(model_failure, "go"),
                            "AGENT_MODEL_FAILED", "model.generate")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))
  tool_failure <- candidate_options(candidate_tool_model("echo"),
                                    tools = list(list(
                                      name = "echo", description = "Echo",
                                      invoke = function(arguments) stop(native)
                                    )),
                                    policy = candidate_allow, scope = "echo")
  error <- candidate_expect(candidate_run(tool_failure, "go"),
                            "TOOL_INVOCATION_FAILED", "tool.invoke")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))
  sink_failure <- candidate_options(candidate_static_model(), scope = character(),
                                    allow_no_policy = TRUE,
                                    events = list(emit = function(event) stop(native)))
  error <- candidate_expect(candidate_run(sink_failure, "go"),
                            "SINK_DELIVERY_FAILED", "sink.emit")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))
  middleware_failure <- candidate_options(candidate_static_model(), scope = character(),
                                          allow_no_policy = TRUE,
                                          middleware = list(list(
                                            before_run = function(state) stop(native)
                                          )))
  error <- candidate_expect(candidate_run(middleware_failure, "go"),
                            "MIDDLEWARE_FAILED", "middleware.invoke")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))

  stream_delivery <- candidate_options(
    candidate_static_model(), scope = character(), allow_no_policy = TRUE,
    on_delta = function(delta) stop(native),
    streaming_model = function(request, callback) {
      callback("delta")
      response(message(roles$assistant, "streamed"))
    })
  error <- candidate_expect(candidate_run(stream_delivery, "go"),
                            "STREAM_DELIVERY_FAILED", "stream.deliver")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))
  unsupported <- candidate_options(candidate_static_model(), scope = character(),
                                   allow_no_policy = TRUE,
                                   on_delta = function(delta) invisible(NULL))
  candidate_expect(candidate_run(unsupported, "go"),
                   "MODEL_OPERATION_UNSUPPORTED", "model.stream")

  trusted <- candidate_options(
    function(request) praxo_error("AGENT_CANCELLED", "message text is irrelevant"),
    scope = character(), allow_no_policy = TRUE)
  candidate_expect(candidate_run(trusted, "go"), "AGENT_CANCELLED", "model.generate")
  spoof <- candidate_options(
    function(request) stop(structure(class = c("error", "condition"),
                                     list(message = "spoof", code = "AGENT_CANCELLED"))),
    scope = character(), allow_no_policy = TRUE)
  candidate_expect(candidate_run(spoof, "go"), "AGENT_MODEL_FAILED", "model.generate")
  first <- candidate_options(function(request) stop("one"), scope = character(),
                             allow_no_policy = TRUE)
  second <- candidate_options(function(request) stop("two"), scope = character(),
                              allow_no_policy = TRUE)
  one <- candidate_expect(candidate_run(first, "go"), "AGENT_MODEL_FAILED")
  two <- candidate_expect(candidate_run(second, "go"), "AGENT_MODEL_FAILED")
  stopifnot(identical(candidate_projection(one), candidate_projection(two)))

  result_failure <- candidate_options(
    candidate_tool_model("echo"),
    tools = list(list(name = "echo", description = "Echo",
                      invoke = function(arguments) new.env(parent = emptyenv()))),
    policy = candidate_allow, scope = "echo")
  candidate_expect(candidate_run(result_failure, "go"), "TOOL_RESULT", "tool.result")

  captured_events <- new.env(parent = emptyenv())
  captured_events$items <- list()
  recording <- candidate_options(
    function(request) stop(native), scope = character(), allow_no_policy = TRUE,
    events = list(emit = function(event) {
      captured_events$items[[length(captured_events$items) + 1L]] <- event
    }))
  error <- candidate_expect(candidate_run(recording, "go"), "AGENT_MODEL_FAILED")
  failed <- captured_events$items[[length(captured_events$items)]]
  stopifnot(identical(failed$type, "run.failed"))
  projection <- candidate_projection(error)
  stopifnot(identical(failed$data, projection))
  stopifnot(identical(names(projection), c("code", "category", "operation")))
  stopifnot(is.null(projection$message), is.null(projection$cause))

  reporting <- candidate_options(
    function(request) stop(native), scope = character(), allow_no_policy = TRUE,
    events = list(emit = function(event) {
      if (identical(event$type, "run.failed")) stop("reporting credential")
    }))
  error <- candidate_expect(candidate_run(reporting, "go"), "AGENT_MODEL_FAILED")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(native)))

  legacy <- agent_run(function(request) response(message(roles$assistant, "legacy")), "go")
  stopifnot(identical(legacy$output, "legacy"))
}

candidate_binding_test <- function() {
  for (all_at_assembly in c(FALSE, TRUE)) {
    original <- candidate_counter()
    replacement <- candidate_counter()
    late <- candidate_counter()
    registry <- new.env(parent = emptyenv())
    registry$echo <- list(
      name = "echo", description = "original",
      invoke = function(arguments) {
        original$n <- original$n + 1L
        list(ok = TRUE)
      })
    captured <- new.env(parent = emptyenv())
    captured$tools <- NULL
    state <- candidate_counter()
    model <- function(request) {
      state$n <- state$n + 1L
      if (state$n == 1L) {
        captured$tools <- request$tools
        response(message(roles$assistant, "", tool_calls = list(
          tool_call("c1", "echo", list()))))
      } else {
        response(message(roles$assistant, "done"))
      }
    }
    options <- candidate_options(
      model, tools = registry, policy = candidate_allow,
      scope = if (all_at_assembly) NULL else "echo",
      allow_all_tools = all_at_assembly)
    runner <- candidate_runner(options)
    replacement_tool <- list(
      name = "echo", description = "replacement",
      invoke = function(arguments) {
        replacement$n <- replacement$n + 1L
        list(ok = TRUE)
      })
    registry$echo <- replacement_tool
    registry$late <- list(
      name = "late", description = "late",
      invoke = function(arguments) {
        late$n <- late$n + 1L
        list(ok = TRUE)
      })
    options$tools <- list(replacement_tool)
    result <- runner("go")
    stopifnot(identical(result$output, "done"))
    stopifnot(original$n == 1L, replacement$n == 0L, late$n == 0L)
    stopifnot(length(captured$tools) == 1L)
    stopifnot(identical(captured$tools[[1L]]$name, "echo"))
    stopifnot(identical(captured$tools[[1L]]$description, "original"))
  }

  ordered <- new.env(parent = emptyenv())
  ordered$tools <- NULL
  order_model <- function(request) {
    ordered$tools <- request$tools
    response(message(roles$assistant, "done"))
  }
  order_options <- candidate_options(
    order_model,
    tools = list(
      list(name = "zebra", description = "Zebra",
           invoke = function(arguments) list()),
      list(name = "alpha", description = "Alpha",
           invoke = function(arguments) list())),
    policy = candidate_allow, scope = c("zebra", "alpha"))
  stopifnot(identical(candidate_run(order_options, "go")$output, "done"))
  names <- vapply(ordered$tools, function(tool) tool$name, character(1))
  stopifnot(identical(names, c("alpha", "zebra")))
  cat("R candidate binding tests passed\n")
}

candidate_correlation_test <- function() {
  stopifnot(is.null(current_correlation()))
  model_seen <- list()
  policy_seen <- list()
  tool_seen <- list()
  step <- 0L
  tools <- list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      tool_seen[[length(tool_seen) + 1L]] <<- current_correlation()
      list(text = arguments$text %||% "hi")
    }
  ))
  policy <- function(action) {
    policy_seen[[length(policy_seen) + 1L]] <<- current_correlation()
    list(allowed = TRUE, reason = "ok")
  }
  model <- function(request) {
    step <<- step + 1L
    model_seen[[length(model_seen) + 1L]] <<- current_correlation()
    if (step == 1L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("c1", "echo", list(text = "hi"))))))
    }
    response(message(roles$assistant, "done"))
  }
  parent <- candidate_options(model, tools = tools, policy = policy, scope = "echo")
  result <- candidate_runner(parent)("go", session_id = "candidate-session")
  stopifnot(is.null(current_correlation()))
  parent_correlation <- list(
    runId = result$runId,
    rootRunId = result$runId,
    parentRunId = "",
    sessionId = "candidate-session"
  )
  stopifnot(length(model_seen) == 2L &&
    all(vapply(model_seen, identical, logical(1), parent_correlation)))
  stopifnot(length(policy_seen) > 0L &&
    all(vapply(policy_seen, identical, logical(1), parent_correlation)))
  stopifnot(length(tool_seen) == 1L &&
    identical(tool_seen[[1L]], parent_correlation))

  child_seen <- NULL
  child_model <- function(request) {
    child_seen <<- current_correlation()
    response(message(roles$assistant, "child"))
  }
  child_options <- candidate_options(child_model, policy = candidate_allow,
                                     scope = character())
  parent_before <- NULL
  parent_after <- NULL
  child_result <- NULL
  nested_model <- function(request) {
    parent_before <<- current_correlation()
    child_result <<- candidate_run(child_options, "child",
                                   session_id = "child-session")
    parent_after <<- current_correlation()
    response(message(roles$assistant, "nested"))
  }
  nested_options <- candidate_options(nested_model, policy = candidate_allow,
                                      scope = character())
  nested_result <- candidate_run(nested_options, "go",
                                 session_id = "outer-session")
  stopifnot(is.null(current_correlation()))
  nested_correlation <- list(
    runId = nested_result$runId,
    rootRunId = nested_result$runId,
    parentRunId = "",
    sessionId = "outer-session"
  )
  stopifnot(identical(parent_before, nested_correlation))
  stopifnot(identical(parent_after, nested_correlation))
  stopifnot(!is.null(child_seen))
  stopifnot(identical(child_result$output, "child"))
  stopifnot(!identical(child_seen$runId, nested_correlation$runId))
  stopifnot(identical(child_seen$rootRunId, nested_correlation$runId))
  stopifnot(identical(child_seen$parentRunId, nested_correlation$runId))
  stopifnot(identical(child_seen$sessionId, "child-session"))

  error_seen <- NULL
  error <- tryCatch({
    failing <- candidate_options(function(request) {
      error_seen <<- current_correlation()
      stop("candidate correlation failure")
    }, policy = candidate_allow, scope = character())
    candidate_run(failing, "go", session_id = "error-session")
    NULL
  }, error = function(caught) caught)
  stopifnot(inherits(error, "praxo_candidate_error"))
  stopifnot(!is.null(error_seen))
  stopifnot(identical(error_seen$sessionId, "error-session"))
  stopifnot(identical(error_seen$rootRunId, error_seen$runId))
  stopifnot(identical(error_seen$parentRunId, ""))
  stopifnot(is.null(current_correlation()))
}

candidate_policy_decision_test <- function() {
  malformed <- list(
    "false", 1, 0, list(), list(allowed = "false"),
    list(allowed = "true"), list(allowed = 1), list(allowed = NULL),
    list(allowed = TRUE, reason = 7), simpleError("not a decision")
  )
  for (decision in malformed) {
    for (kind in c("model.generate", "tool.invoke")) {
      invoked <- new.env(parent = emptyenv())
      invoked$items <- list()
      calls <- candidate_counter()
      model <- candidate_tool_model("echo")
      policy <- function(action) {
        if (identical(action$kind, kind)) return(decision)
        list(allowed = TRUE, reason = "ok")
      }
      options <- candidate_options(model, tools = candidate_echo_tools(invoked),
                                   policy = policy, scope = "echo")
      candidate_expect(candidate_run(options, "go"),
                       "AGENT_POLICY_FAILED", "policy.authorize")
      stopifnot(length(invoked$items) == 0L)
    }
  }
  for (edit in c("middleware", "hitl")) {
    invoked <- new.env(parent = emptyenv())
    invoked$items <- list()
    policy <- function(action) {
      if (identical(action$kind, "tool.invoke") &&
          identical(action$arguments$text, "changed")) {
        return(list(allowed = "false"))
      }
      list(allowed = TRUE, reason = "ok")
    }
    extra <- if (identical(edit, "middleware")) {
      list(middleware = list(list(before_tool = function(call) {
        call$arguments$text <- "changed"
        call
      })))
    } else {
      list(interrupt_on = "echo",
           on_interrupt_decision = function(request) {
             interrupt_decision(interrupt_edit, list(text = "changed"))
           })
    }
    options <- do.call(candidate_options, c(list(
      model = candidate_tool_model("echo"),
      tools = candidate_echo_tools(invoked),
      policy = policy, scope = "echo"
    ), extra))
    candidate_expect(candidate_run(options, "go"),
                     "AGENT_POLICY_FAILED", "policy.authorize")
    stopifnot(length(invoked$items) == 0L)
  }
}

candidate_test()
candidate_binding_test()
candidate_correlation_test()
candidate_policy_decision_test()
