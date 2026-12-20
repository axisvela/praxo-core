exec_allow <- function(action) list(allowed = TRUE, reason = "ok")

exec_expect <- function(expr, code, operation = NULL) {
  error <- tryCatch({ force(expr); NULL }, error = function(caught) caught)
  stopifnot(!is.null(error))
  stopifnot(inherits(error, "praxo_error"))
  stopifnot(identical(error$code, code))
  if (!is.null(operation)) stopifnot(identical(error$operation, operation))
  error
}

exec_terminal <- function(types) {
  sum(types %in% c("run.completed", "run.failed"))
}

exec_record_sink <- function(state) {
  list(emit = function(event) {
    state$types <- c(state$types, event$type)
    invisible(NULL)
  })
}

exec01_effective_call_history <- function() {
  for (mode in c("middleware-replace", "hitl-edit")) {
    executed <- new.env(parent = emptyenv())
    executed$echo <- 0L
    executed$replacement <- 0L
    executed$untouched <- 0L
    tools <- list(
      list(name = "echo", description = "Echo", invoke = function(arguments) {
        executed$echo <- executed$echo + 1L
        "echo-result"
      }),
      list(name = "replacement", description = "Replacement", invoke = function(arguments) {
        executed$replacement <- executed$replacement + 1L
        "replacement-result"
      }),
      list(name = "untouched", description = "Untouched", invoke = function(arguments) {
        executed$untouched <- executed$untouched + 1L
        "untouched-result"
      })
    )
    first <- if (identical(mode, "hitl-edit")) {
      tool_call("edit-id", "echo", list(value = "original"))
    } else {
      tool_call("original-id", "echo", list(value = list(text = "original")))
    }
    proposal <- message(roles$assistant, "tool proposal", tool_calls = list(
      first,
      tool_call("untouched-id", "untouched", list(value = "untouched"))
    ))
    captured <- new.env(parent = emptyenv())
    captured$messages <- NULL
    step <- 0L
    model <- function(request_value) {
      step <<- step + 1L
      if (step == 1L) return(response(proposal))
      captured$messages <- request_value$messages
      response(message(roles$assistant, "final"))
    }
    if (identical(mode, "middleware-replace")) {
      configured <- candidate_options(
        model, tools = tools, policy = exec_allow,
        scope = c("echo", "replacement", "untouched"),
        middleware = list(list(before_tool = function(call) {
          if (identical(call$id, "original-id")) {
            call$id <- "replacement-id"
            call$name <- "replacement"
            call$arguments <- list(value = list(text = "edited"))
          }
          call
        }))
      )
    } else {
      configured <- candidate_options(
        model, tools = tools, policy = exec_allow,
        scope = c("echo", "untouched"), interrupt_on = "echo",
        on_interrupt_decision = function(request_value) {
          interrupt_decision(interrupt_edit, arguments = list(value = list(text = "edited")))
        }
      )
    }
    result <- candidate_run(configured, "go")
    stopifnot(identical(result$output, "final"), step == 2L)
    stopifnot(executed$untouched == 1L)
    stopifnot(identical(proposal$toolCalls[[1L]]$id,
                        if (identical(mode, "hitl-edit")) "edit-id" else "original-id"))
    stopifnot(identical(proposal$toolCalls[[1L]]$name, "echo"))
    stopifnot(identical(proposal$toolCalls[[1L]]$arguments,
                        list(value = if (identical(mode, "hitl-edit")) "original" else list(text = "original"))))
    assistant <- NULL
    tool_by_id <- list()
    for (item in captured$messages) {
      if (identical(item$role, roles$assistant) && length(item$toolCalls) > 0L) {
        assistant <- item
      }
      if (identical(item$role, roles$tool)) {
        tool_by_id[[item$toolId]] <- item$content
      }
    }
    stopifnot(!is.null(assistant), identical(length(assistant$toolCalls), 2L))
    effective <- assistant$toolCalls[[1L]]
    untouched <- assistant$toolCalls[[2L]]
    if (identical(mode, "middleware-replace")) {
      stopifnot(identical(effective$id, "replacement-id"))
      stopifnot(identical(effective$name, "replacement"))
      stopifnot(identical(effective$arguments, list(value = list(text = "edited"))))
      stopifnot(identical(executed$replacement, 1L), identical(executed$echo, 0L))
      stopifnot(identical(tool_by_id[["replacement-id"]], json_encode("replacement-result")))
    } else {
      stopifnot(identical(effective$id, "edit-id"))
      stopifnot(identical(effective$name, "echo"))
      stopifnot(identical(effective$arguments, list(value = list(text = "edited"))))
      stopifnot(identical(executed$echo, 1L))
      stopifnot(identical(tool_by_id[["edit-id"]], json_encode("echo-result")))
    }
    stopifnot(identical(untouched$id, "untouched-id"))
    stopifnot(identical(untouched$name, "untouched"))
    stopifnot(identical(tool_by_id[["untouched-id"]], json_encode("untouched-result")))
    stopifnot(!identical(effective$id, "original-id"))
    stopifnot(!(identical(effective$name, "echo") && identical(mode, "middleware-replace")))
  }
}

exec02_model_middleware_order <- function() {
  run_mode <- function(stream) {
    order <- character()
    wrap <- function(name) {
      function(next_call) {
        function(request_value) {
          order <<- c(order, name)
          next_call(request_value)
        }
      }
    }
    if (stream) {
      deltas <- character()
      configured <- candidate_options(
        function(request_value) stop("non-stream model must not run"),
        scope = character(), allow_no_policy = TRUE,
        streaming_model = function(request_value, callback) {
          callback("delta")
          response(message(roles$assistant, "streamed"))
        },
        on_delta = function(delta) deltas <<- c(deltas, delta),
        model_middleware = list(wrap("outer"), wrap("inner"))
      )
      result <- candidate_run(configured, "go")
      stopifnot(identical(deltas, "delta"))
      stopifnot(identical(result$output, "streamed"))
    } else {
      configured <- candidate_options(
        function(request_value) response(message(roles$assistant, "plain")),
        scope = character(), allow_no_policy = TRUE,
        model_middleware = list(wrap("outer"), wrap("inner"))
      )
      result <- candidate_run(configured, "go")
      stopifnot(identical(result$output, "plain"))
    }
    stopifnot(identical(order, c("outer", "inner")))
  }
  run_mode(FALSE)
  run_mode(TRUE)
}

exec03_batch_outcome_observation <- function() {
  primary <- simpleError("first tool failure")
  calls <- new.env(parent = emptyenv())
  calls$fail <- 0L
  calls$ok <- 0L
  tools <- list(
    list(name = "fail", description = "Fail", invoke = function(arguments) {
      calls$fail <- calls$fail + 1L
      stop(primary)
    }),
    list(name = "ok", description = "Ok", invoke = function(arguments) {
      calls$ok <- calls$ok + 1L
      "ok-result"
    })
  )
  step <- 0L
  model <- function(request_value) {
    step <<- step + 1L
    if (step == 1L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("one", "fail", list()),
        tool_call("two", "ok", list())
      ))))
    }
    response(message(roles$assistant, "done"))
  }
  observed <- list()
  configured <- candidate_options(
    model, tools = tools, policy = exec_allow,
    scope = c("fail", "ok"), max_parallel_tools = 1L,
    on_tool_result = function(call, value, error) {
      observed[[length(observed) + 1L]] <<- list(
        name = call$name,
        value = value,
        code = if (is.null(error)) NULL else error$code
      )
    }
  )
  error <- exec_expect(candidate_run(configured, "go"), "TOOL_INVOCATION_FAILED", "tool.invoke")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(primary)))
  stopifnot(identical(calls$fail, 1L), identical(calls$ok, 1L))
  stopifnot(identical(length(observed), 2L))
  stopifnot(identical(observed[[1L]]$name, "fail"))
  stopifnot(identical(observed[[1L]]$code, "TOOL_INVOCATION_FAILED"))
  stopifnot(identical(observed[[2L]]$name, "ok"))
  stopifnot(identical(observed[[2L]]$value, "ok-result"))
  stopifnot(is.null(observed[[2L]]$code))
}

exec04_cancellation_commit_ordering <- function() {
  cancelled <- new.env(parent = emptyenv())
  cancelled$value <- FALSE
  events <- new.env(parent = emptyenv())
  events$types <- character()
  configured <- candidate_options(
    function(request_value) response(message(roles$assistant, "done")),
    scope = character(), allow_no_policy = TRUE,
    events = exec_record_sink(events),
    cancellation = function() cancelled$value,
    middleware = list(list(after_run = function(result, error) {
      cancelled$value <- TRUE
    }))
  )
  exec_expect(candidate_run(configured, "go"), "AGENT_CANCELLED", "run.execute")
  stopifnot(identical(events$types, c("run.started", "run.failed")))
  stopifnot(identical(exec_terminal(events$types), 1L))

  committed <- new.env(parent = emptyenv())
  committed$value <- FALSE
  committed_events <- new.env(parent = emptyenv())
  committed_events$types <- character()
  committed_events$emit <- function(event) {
    committed_events$types <- c(committed_events$types, event$type)
    if (identical(event$type, "run.completed")) committed$value <- TRUE
    invisible(NULL)
  }
  configured <- candidate_options(
    function(request_value) response(message(roles$assistant, "done")),
    scope = character(), allow_no_policy = TRUE,
    events = list(emit = function(event) committed_events$emit(event)),
    cancellation = function() committed$value
  )
  result <- candidate_run(configured, "go")
  stopifnot(identical(result$output, "done"))
  stopifnot(identical(committed_events$types, c("run.started", "run.completed")))
  stopifnot(identical(exec_terminal(committed_events$types), 1L))
}

exec05_primary_error_precedence <- function() {
  primary <- simpleError("primary tool failure")
  tools <- list(list(name = "boom", description = "Boom", invoke = function(arguments) {
    stop(primary)
  }))
  step <- 0L
  model <- function(request_value) {
    step <<- step + 1L
    if (step == 1L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("b1", "boom", list())
      ))))
    }
    response(message(roles$assistant, "done"))
  }
  events <- new.env(parent = emptyenv())
  events$types <- character()
  configured <- candidate_options(
    model, tools = tools, policy = exec_allow, scope = "boom",
    events = list(emit = function(event) {
      events$types <- c(events$types, event$type)
      if (identical(event$type, "run.failed")) stop("reporting failure")
      invisible(NULL)
    }),
    middleware = list(list(after_run = function(result, error) {
      stop("cleanup failure")
    }))
  )
  error <- exec_expect(candidate_run(configured, "go"),
                       "TOOL_INVOCATION_FAILED", "tool.invoke")
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(primary)))
  secondaries <- secondary_errors(error)
  stopifnot(length(secondaries) >= 2L)
  stopifnot(any(vapply(secondaries, function(item) {
    identical(error_code(item), "MIDDLEWARE_FAILED")
  }, logical(1))))
  stopifnot(any(vapply(secondaries, function(item) {
    identical(error_code(item), "SINK_DELIVERY_FAILED")
  }, logical(1))))
  run_types <- events$types[startsWith(events$types, "run.")]
  stopifnot(identical(run_types, c("run.started", "run.failed")))
}

exec06_completion_delivery_failure <- function() {
  probe <- new.env(parent = emptyenv())
  probe$calls <- 0L
  probe$saw_result <- FALSE
  probe$saw_error <- FALSE
  events <- new.env(parent = emptyenv())
  events$types <- character()
  configured <- candidate_options(
    function(request_value) response(message(roles$assistant, "done")),
    scope = character(), allow_no_policy = TRUE,
    events = list(emit = function(event) {
      events$types <- c(events$types, event$type)
      if (identical(event$type, "run.completed")) stop("sink down")
      invisible(NULL)
    }),
    middleware = list(list(after_run = function(result, error) {
      probe$calls <- probe$calls + 1L
      probe$saw_result <- !is.null(result)
      probe$saw_error <- !is.null(error)
    }))
  )
  error <- exec_expect(candidate_run(configured, "go"),
                       "SINK_DELIVERY_FAILED", "sink.emit")
  stopifnot(identical(conditionMessage(error$cause), "sink down"))
  stopifnot(identical(events$types, c("run.started", "run.completed")))
  stopifnot(identical(exec_terminal(events$types), 1L))
  stopifnot(identical(probe$calls, 1L))
  stopifnot(isTRUE(probe$saw_result), !isTRUE(probe$saw_error))
}

err03_effect_certainty <- function() {
  stopifnot(identical(candidate_effect_certainty,
                      c("committed", "no-effect", "unknown")))
  unknown <- candidate_outcome("failed", "AGENT_CANCELLED")
  stopifnot(identical(unknown$executionState, "failed"))
  stopifnot(identical(unknown$reasonCode, "AGENT_CANCELLED"))
  stopifnot(identical(unknown$effectCertainty, "unknown"))
  stopifnot(identical(unknown$retryAuthorized, FALSE))
  deadline <- candidate_outcome("failed", "AGENT_DEADLINE_EXCEEDED")
  stopifnot(identical(deadline$effectCertainty, "unknown"))
  stopifnot(identical(deadline$retryAuthorized, FALSE))
  timeout <- candidate_outcome("failed", "AGENT_MODEL_FAILED")
  stopifnot(identical(timeout$effectCertainty, "unknown"))
  committed <- candidate_outcome("failed", "TOOL_RESULT", effect_verified = TRUE)
  stopifnot(identical(committed$effectCertainty, "committed"))
  stopifnot(identical(committed$retryAuthorized, FALSE))
  no_effect <- candidate_outcome("failed", "TOOL_ARGUMENTS_INVALID",
                                 pre_effect_verified = TRUE)
  stopifnot(identical(no_effect$effectCertainty, "no-effect"))
  stopifnot(identical(no_effect$retryAuthorized, FALSE))
  retry <- candidate_outcome("failed", "TOOL_RESULT",
                             effect_verified = TRUE, retry_safe = TRUE)
  stopifnot(identical(retry$effectCertainty, "committed"))
  stopifnot(identical(retry$retryAuthorized, TRUE))
  unsafe <- candidate_outcome("failed", "TOOL_RESULT", retry_safe = TRUE)
  stopifnot(identical(unsafe$effectCertainty, "unknown"))
  stopifnot(identical(unsafe$retryAuthorized, FALSE))
  stopifnot(inherits(tryCatch(candidate_effects(effect_verified = TRUE,
                                                pre_effect_verified = TRUE),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(candidate_execution_outcome("failed", "X", "maybe"),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(candidate_execution_outcome("failed", "X", "unknown", TRUE),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(candidate_execution_outcome("bogus", "X", "unknown"),
                              error = function(error) error), "error"))
  success <- candidate_outcome("completed", "COMPLETED", effect_verified = TRUE)
  stopifnot(identical(success$executionState, "completed"))
  stopifnot(identical(success$reasonCode, "COMPLETED"))
  stopifnot(identical(success$effectCertainty, "committed"))
}

obs01_metric_labels <- function() {
  labels <- list(code = "AGENT_MAX_STEPS", category = "resource",
                 operation = "run.execute")
  projected <- candidate_metric_labels(labels)
  stopifnot(identical(projected, labels))
  stopifnot(identical(names(projected), c("code", "category", "operation")))
  for (name in c("runId", "sessionId", "message", "toolName", "url",
                 "arguments", "cause")) {
    value <- labels
    value[[name]] <- "unbounded"
    stopifnot(inherits(tryCatch(candidate_metric_labels(value),
                                error = function(error) error), "error"))
  }
  missing <- labels
  missing$operation <- NULL
  stopifnot(inherits(tryCatch(candidate_metric_labels(missing),
                              error = function(error) error), "error"))
  wrong_type <- labels
  wrong_type$operation <- 42L
  stopifnot(inherits(tryCatch(candidate_metric_labels(wrong_type),
                              error = function(error) error), "error"))
  wrong_category <- labels
  wrong_category$category <- "governance"
  stopifnot(inherits(tryCatch(candidate_metric_labels(wrong_category),
                              error = function(error) error), "error"))
  wrong_operation <- labels
  wrong_operation$operation <- "tool.invoke"
  stopifnot(inherits(tryCatch(candidate_metric_labels(wrong_operation),
                              error = function(error) error), "error"))
  unknown <- list(code = "NOT_A_CATALOG_CODE", category = "internal",
                  operation = "run.execute")
  stopifnot(inherits(tryCatch(candidate_metric_labels(unknown),
                              error = function(error) error), "error"))
  tool_error <- tryCatch({
    candidate_error("TOOL_INVOCATION_FAILED", "tool", "tool.invoke",
                    "credential=do-not-export")
    NULL
  }, error = function(error) error)
  from_error <- candidate_metric_labels_from_error(tool_error)
  stopifnot(identical(from_error, list(code = "TOOL_INVOCATION_FAILED",
                                       category = "tool",
                                       operation = "tool.invoke")))
  stopifnot(!grepl("do-not-export", json_encode(from_error), fixed = TRUE))
}

exec07_deadline_and_outcome <- function() {
  reached <- new.env(parent = emptyenv())
  reached$remaining <- NULL
  reached$owned <- FALSE
  ledger <- memory_outcome_ledger()
  model <- function(request_value) {
    reached$remaining <- deadline_remaining()
    reached$owned <- deadline_owned()
    response(message(roles$assistant, "timed"))
  }
  configured <- candidate_options(
    model, policy = exec_allow, scope = character(),
    deadline = 1, outcome_ledger = ledger
  )
  result <- candidate_run(configured, "go")
  stopifnot(identical(result$output, "timed"))
  stopifnot(!is.null(reached$remaining), reached$remaining > 0,
            isTRUE(reached$owned))
  stopifnot(!deadline_expired(), !deadline_owned(), !deadline_active(),
            is.null(deadline_remaining()), is.null(deadline_current()))
  records <- ledger$all_records()
  stopifnot(length(records) == 1L)
  record <- records[[1L]]
  stopifnot(identical(record$state, "succeeded"),
            identical(record$reason, "OK"),
            identical(record$effectCertainty, "unknown"),
            identical(record$retryAuthorized, FALSE))
  loaded <- ledger$load_outcome(record$runId)
  stopifnot(!is.null(loaded), identical(loaded$state, "succeeded"))

  expired_ledger <- memory_outcome_ledger()
  slow <- function(request_value) {
    Sys.sleep(0.08)
    response(message(roles$assistant, "late"))
  }
  expired_options <- candidate_options(
    slow, policy = exec_allow, scope = character(),
    deadline = 0.02, outcome_ledger = expired_ledger
  )
  deadline_error <- exec_expect(candidate_run(expired_options, "go"),
                                "AGENT_DEADLINE_EXCEEDED", "run.execute")
  stopifnot(identical(deadline_error$category, "lifecycle"))
  stopifnot(!deadline_expired(), !deadline_active())
  expired_records <- expired_ledger$all_records()
  stopifnot(length(expired_records) == 1L)
  stopifnot(identical(expired_records[[1L]]$state, "failed"),
            identical(expired_records[[1L]]$reason, "AGENT_DEADLINE_EXCEEDED"))

  zero_calls <- 0L
  zero_ledger <- memory_outcome_ledger()
  zero_options <- candidate_options(
    function(request_value) {
      zero_calls <<- zero_calls + 1L
      response(message(roles$assistant, "unexpected"))
    },
    policy = exec_allow, scope = character(),
    deadline = 0, outcome_ledger = zero_ledger
  )
  exec_expect(candidate_run(zero_options, "go"),
              "AGENT_DEADLINE_EXCEEDED", "run.execute")
  stopifnot(identical(zero_calls, 0L),
            identical(length(zero_ledger$all_records()), 0L))
}

exec09_cancellation_outcome <- function() {
  cancelled <- FALSE
  ledger <- memory_outcome_ledger()
  configured <- candidate_options(
    function(request_value) {
      cancelled <<- TRUE
      response(message(roles$assistant, "late"))
    },
    policy = exec_allow, scope = character(),
    cancellation = function() cancelled,
    outcome_ledger = ledger
  )
  exec_expect(candidate_run(configured, "go"), "AGENT_CANCELLED", "run.execute")
  records <- ledger$all_records()
  stopifnot(length(records) == 1L)
  stopifnot(identical(records[[1L]]$state, "cancelled"),
            identical(records[[1L]]$reason, "AGENT_CANCELLED"))
}

exec10_secondary_retention <- function() {
  primary <- simpleError("model failed")
  ledger <- function(record) stop("ledger down")
  configured <- candidate_options(
    function(request_value) stop(primary),
    policy = exec_allow, scope = character(),
    outcome_ledger = ledger
  )
  error <- exec_expect(candidate_run(configured, "go"),
                       "AGENT_MODEL_FAILED", "model.generate")
  secondaries <- secondary_errors(error)
  stopifnot(length(secondaries) >= 1L)
  stopifnot(any(vapply(secondaries, function(item) {
    grepl("ledger down", conditionMessage(item), fixed = TRUE)
  }, logical(1))))
  stopifnot(identical(conditionMessage(error$cause), conditionMessage(primary)))
}

out01_outcome_validation <- function() {
  record <- outcome_record("run-1", "s1", "failed", "AGENT_CANCELLED")
  stopifnot(identical(record$state, "failed"),
            identical(record$reason, "AGENT_CANCELLED"),
            identical(record$effectCertainty, "unknown"),
            identical(record$retryAuthorized, FALSE))
  stopifnot(identical(record$effect_certainty, "unknown"),
            identical(record$run_id, "run-1"))
  stopifnot(inherits(tryCatch(outcome_record("", "s1", "failed", "X"),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(outcome_record("run-1", "s1", "bogus", "X"),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(outcome_record("run-1", "s1", "failed", ""),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(outcome_record("run-1", "s1", "failed", "X",
                                             "maybe"),
                              error = function(error) error), "error"))
  stopifnot(inherits(tryCatch(outcome_record("run-1", "s1", "failed", "X",
                                             "unknown", TRUE),
                              error = function(error) error), "error"))
  committed <- outcome_record("run-2", "s1", "failed", "TOOL_RESULT",
                              "committed", TRUE)
  stopifnot(identical(committed$effectCertainty, "committed"),
            identical(committed$retryAuthorized, TRUE))
  ledger <- memory_outcome_ledger()
  ledger$record_outcome(record)
  ledger$record_outcome(committed)
  stopifnot(identical(length(ledger$all_records()), 2L))
  stopifnot(identical(ledger$load_outcome("run-2")$reason, "TOOL_RESULT"))
  stopifnot(inherits(tryCatch(
    ledger$record_outcome(list(run_id = "run-3", session_id = "s1",
                               state = "failed", reason = "X",
                               effect_certainty = "unknown",
                               retry_authorized = TRUE)),
    error = function(error) error
  ), "error"))
}

runExecutionRequirementTests <- function() {
  exec01_effective_call_history()
  exec02_model_middleware_order()
  exec03_batch_outcome_observation()
  exec04_cancellation_commit_ordering()
  exec05_primary_error_precedence()
  exec06_completion_delivery_failure()
  exec07_deadline_and_outcome()
  exec09_cancellation_outcome()
  exec10_secondary_retention()
  out01_outcome_validation()
  err03_effect_certainty()
  obs01_metric_labels()
  cat("R execution contract tests passed\n")
}
