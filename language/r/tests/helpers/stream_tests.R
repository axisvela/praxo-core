stream_model <- function() {
  state <- new.env(parent = emptyenv())
  state$step <- 0L
  function(request) {
    state$step <- state$step + 1L
    if (state$step == 1L) {
      return(response(message(
        roles$assistant, "",
        tool_calls = list(tool_call("c1", "echo", list(text = "hi")))
      )))
    }
    response(message(roles$assistant, "final"))
  }
}

stream_echo_tools <- function(invoked = NULL) {
  list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      if (!is.null(invoked)) invoked$n <- invoked$n + 1L
      list(ok = TRUE, text = arguments$text)
    }
  ))
}

stream_expect_kinds <- function(parts, label) {
  kinds <- vapply(parts, function(part) part$kind, character(1))
  stopifnot(identical(kinds, c(
    "values", "messages", "tasks", "tasks",
    "updates", "messages", "checkpoint"
  )))
  stopifnot(length(unique(vapply(parts, function(part) part$runId, character(1)))) == 1L)
  stopifnot(length(unique(vapply(parts, function(part) part$sessionId, character(1)))) == 1L)
  stopifnot(all(vapply(parts, function(part) nzchar(part$at), logical(1))))
  stopifnot(identical(parts[[1L]]$step, 0L))
  stopifnot(identical(parts[[1L]]$data$prompt, "go"))
  stopifnot(identical(parts[[1L]]$data$messages, 1L))
  stopifnot(identical(parts[[2L]]$step, 1L))
  stopifnot(identical(parts[[2L]]$data$role, roles$assistant))
  stopifnot(length(parts[[2L]]$data$toolCalls) == 1L)
  stopifnot(identical(parts[[3L]]$step, 1L))
  stopifnot(identical(parts[[3L]]$data$status, "start"))
  stopifnot(identical(parts[[3L]]$data$name, "echo"))
  stopifnot(identical(parts[[3L]]$data$arguments$text, "hi"))
  stopifnot(identical(parts[[4L]]$step, 1L))
  stopifnot(identical(parts[[4L]]$data$status, "end"))
  stopifnot(identical(parts[[4L]]$data$name, "echo"))
  stopifnot(isTRUE(parts[[4L]]$data$result$ok))
  stopifnot(is.null(parts[[4L]]$data$error))
  stopifnot(identical(parts[[5L]]$step, 1L))
  stopifnot(identical(parts[[5L]]$data$messages, 3L))
  stopifnot(identical(parts[[5L]]$data$tool, "echo"))
  stopifnot(identical(parts[[6L]]$step, 2L))
  stopifnot(identical(parts[[6L]]$data$content, "final"))
  stopifnot(identical(parts[[7L]]$step, 2L))
  stopifnot(identical(parts[[7L]]$data$runId, parts[[1L]]$runId))
  stopifnot(identical(parts[[7L]]$data$output, "final"))
  stopifnot(identical(parts[[7L]]$data$steps, 2L))
}

stream_tests <- function() {
  parts <- list()
  result <- agent_run(
    stream_model(), "go",
    tools = stream_echo_tools(),
    session_id = "stream-session",
    on_stream = function(part) parts[[length(parts) + 1L]] <<- part
  )
  stopifnot(identical(result$output, "final"), identical(result$steps, 2L))
  stream_expect_kinds(parts, "legacy")
  stopifnot(identical(parts[[1L]]$runId, result$runId))
  stopifnot(identical(parts[[1L]]$sessionId, "stream-session"))

  candidate_parts <- list()
  configured <- candidate_options(
    stream_model(),
    tools = stream_echo_tools(),
    policy = candidate_allow,
    scope = "echo",
    session_id = "candidate-stream",
    on_stream = function(part) candidate_parts[[length(candidate_parts) + 1L]] <<- part
  )
  candidate_result <- candidate_run(configured, "go")
  stopifnot(identical(candidate_result$output, "final"))
  stream_expect_kinds(candidate_parts, "candidate")
  stopifnot(identical(candidate_parts[[1L]]$runId, candidate_result$runId))

  native <- simpleError("stream down")
  calls <- new.env(parent = emptyenv())
  calls$n <- 0L
  legacy_model <- function(request) {
    calls$n <- calls$n + 1L
    response(message(roles$assistant, "done"))
  }
  error <- tryCatch({
    agent_run(legacy_model, "go", on_stream = function(part) stop(native))
    NULL
  }, error = function(caught) caught)
  stopifnot(identical(conditionMessage(error), conditionMessage(native)))
  stopifnot(identical(calls$n, 0L))

  candidate_calls <- new.env(parent = emptyenv())
  candidate_calls$n <- 0L
  candidate_model <- function(request) {
    candidate_calls$n <- candidate_calls$n + 1L
    response(message(roles$assistant, "done"))
  }
  failing <- candidate_options(
    candidate_model, scope = character(), allow_no_policy = TRUE,
    on_stream = function(part) stop(native)
  )
  classified <- candidate_expect(
    candidate_run(failing, "go"), "STREAM_DELIVERY_FAILED", "stream.deliver"
  )
  stopifnot(identical(conditionMessage(classified$cause), conditionMessage(native)))
  stopifnot(identical(candidate_calls$n, 0L))

  update_native <- simpleError("update stream down")
  update_options <- candidate_options(
    stream_model(), tools = stream_echo_tools(), policy = candidate_allow,
    scope = "echo",
    on_stream = function(part) {
      if (identical(part$kind, "updates")) stop(update_native)
    }
  )
  update_error <- candidate_expect(
    candidate_run(update_options, "go"), "STREAM_DELIVERY_FAILED", "stream.deliver"
  )
  stopifnot(identical(conditionMessage(update_error$cause),
                      conditionMessage(update_native)))

  primary <- simpleError("primary tool")
  stream_native <- simpleError("late stream failure")
  boom_calls <- new.env(parent = emptyenv())
  boom_calls$n <- 0L
  ok_calls <- new.env(parent = emptyenv())
  ok_calls$n <- 0L
  tools <- list(
    list(name = "boom", description = "Boom", invoke = function(arguments) {
      boom_calls$n <- boom_calls$n + 1L
      stop(primary)
    }),
    list(name = "ok", description = "Ok", invoke = function(arguments) {
      ok_calls$n <- ok_calls$n + 1L
      "ok-result"
    })
  )
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("c1", "boom", list()),
        tool_call("c2", "ok", list())
      ))))
    }
    response(message(roles$assistant, "done"))
  }
  callback <- function(part) {
    if (identical(part$kind, "tasks") &&
        identical(part$data$status, "end") &&
        identical(part$data$name, "ok")) {
      stop(stream_native)
    }
  }
  legacy_error <- tryCatch({
    agent_run(model, "go", tools = tools, on_stream = callback)
    NULL
  }, error = function(caught) caught)
  stopifnot(identical(conditionMessage(legacy_error), conditionMessage(primary)))
  stopifnot(identical(boom_calls$n, 1L), identical(ok_calls$n, 1L))

  boom_calls$n <- 0L
  ok_calls$n <- 0L
  step <- 0L
  governed <- candidate_options(
    model, tools = tools, policy = candidate_allow,
    scope = c("boom", "ok"), on_stream = callback
  )
  governed_error <- candidate_expect(
    candidate_run(governed, "go"), "TOOL_INVOCATION_FAILED", "tool.invoke"
  )
  stopifnot(identical(conditionMessage(governed_error$cause),
                      conditionMessage(primary)))
  stopifnot(identical(boom_calls$n, 1L), identical(ok_calls$n, 1L))

  cancel_flag <- new.env(parent = emptyenv())
  cancel_flag$value <- FALSE
  cancel_model <- function(request) {
    cancel_flag$value <- TRUE
    response(message(roles$assistant, "done"))
  }
  cancel_parts <- new.env(parent = emptyenv())
  cancel_parts$items <- list()
  cancel_events <- new.env(parent = emptyenv())
  cancel_events$items <- list()
  cancel_options <- candidate_options(
    cancel_model, scope = character(), allow_no_policy = TRUE,
    cancellation = function() cancel_flag$value,
    events = list(emit = function(event) {
      cancel_events$items[[length(cancel_events$items) + 1L]] <- event
    }),
    on_stream = function(part) {
      cancel_parts$items[[length(cancel_parts$items) + 1L]] <- part
    }
  )
  cancel_error <- candidate_expect(
    candidate_run(cancel_options, "go"), "AGENT_CANCELLED", "run.execute"
  )
  stopifnot(identical(cancel_error$code, "AGENT_CANCELLED"))
  projections <- Filter(function(part) {
    identical(part$kind, "values") && is.list(part$data) &&
      identical(part$data$status, "cancelled")
  }, cancel_parts$items)
  stopifnot(length(projections) == 1L)
  stopifnot(identical(projections[[1L]]$step, 0L))
  stopifnot(identical(projections[[1L]]$data,
                      list(status = "cancelled", reason = "AGENT_CANCELLED")))
  cancel_types <- vapply(cancel_events$items, function(event) event$type, character(1))
  stopifnot(identical(sum(cancel_types == "run.failed"), 1L))
  stopifnot(identical(sum(cancel_types == "run.completed"), 0L))
  stopifnot(identical(cancel_types[[length(cancel_types)]], "run.failed"))

  cancel_flag$value <- FALSE
  cancel_events$items <- list()
  cancel_parts$items <- list()
  throwing_cancel <- candidate_options(
    cancel_model, scope = character(), allow_no_policy = TRUE,
    cancellation = function() cancel_flag$value,
    events = list(emit = function(event) {
      cancel_events$items[[length(cancel_events$items) + 1L]] <- event
    }),
    on_stream = function(part) {
      if (identical(part$data$status, "cancelled")) stop(native)
    }
  )
  preserved <- candidate_expect(
    candidate_run(throwing_cancel, "go"), "AGENT_CANCELLED", "run.execute"
  )
  stopifnot(inherits(preserved$cause, "praxo_error"))
  stopifnot(identical(preserved$cause$code, "AGENT_CANCELLED"))
  throwing_types <- vapply(cancel_events$items, function(event) event$type, character(1))
  stopifnot(identical(sum(throwing_types == "run.failed"), 1L))
  cat("R stream tests passed\n")
}

stream_tests()
