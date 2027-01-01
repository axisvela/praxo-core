agent_run <- function(model, prompt, tools = list(), events = NULL, max_steps = 8L,
                      max_tokens = 0L, session_id = "s1", policy = NULL,
                      middleware = list(), allowed_tools = character(),
                      cancellation = NULL, streaming_model = NULL,
                      on_delta = NULL, max_parallel_tools = 0L,
                      interrupt_on = character(), on_interrupt_decision = NULL,
                      on_interrupt = NULL, session = NULL, messages = NULL,
                      require_policy = FALSE, require_tool_scope = FALSE,
                      model_middleware = list(), on_tool_result = NULL,
                      tool_serializer = NULL, error_projector = NULL,
                      on_stream = NULL, deadline = NULL, outcome_ledger = NULL,
                      lifecycle = NULL) {
  if (isTRUE(require_policy) && is.null(policy)) {
    praxo_error("AGENT_INVALID_OPTIONS",
                "agent: require policy: policy is required")
  }
  if (isTRUE(require_tool_scope) && length(allowed_tools) == 0L) {
    praxo_error("AGENT_INVALID_OPTIONS",
                "agent: require tool scope: allowed_tools must not be empty")
  }
  if (!is.null(deadline)) {
    if (!(is.numeric(deadline) && length(deadline) == 1L &&
          !is.na(deadline) && is.finite(deadline))) {
      praxo_error("AGENT_INVALID_OPTIONS",
                  "agent: deadline must be a finite number")
    }
    if (deadline <= 0) {
      praxo_error("AGENT_DEADLINE_EXCEEDED",
                  "agent: execution deadline exceeded")
    }
  }
  run_id <- .praxo_new_run_id()
  if (max_steps <= 0L) max_steps <- 8L
  if (!is.null(session)) {
    if (missing(session_id)) session_id <- session$id
    if (is.null(messages) && length(session$messages) > 0L) {
      messages <- session$messages
    }
  }
  messages <- messages %||% list()
  messages[[length(messages) + 1L]] <- message(roles$user, prompt)
  previous_correlation <- .praxo_correlation_enter(run_id, session_id)
  on.exit(.praxo_correlation_leave(previous_correlation), add = TRUE)
  lifecycle_correlation <- current_correlation()
  lifecycle_run_finished <- FALSE
  lifecycle_sequence <- 0L
  lifecycle_action_id <- ""
  lifecycle_emit <- function(kind, phase, action_id = "", attempt_id = "",
                             error = NULL, operation = "") {
    if (is.null(lifecycle)) return(invisible(NULL))
    correlation <- lifecycle_correlation %||% list(
      runId = run_id, rootRunId = run_id, parentRunId = "",
      sessionId = session_id)
    lifecycle_observe(lifecycle, lifecycle_event(
      kind, phase,
      run_id = correlation$runId %||% run_id,
      root_run_id = correlation$rootRunId %||% run_id,
      parent_run_id = correlation$parentRunId %||% "",
      action_id = action_id, attempt_id = attempt_id,
      session_id = correlation$sessionId %||% session_id,
      error = error, operation = operation
    ))
    invisible(NULL)
  }
  lifecycle_span_local <- function(kind, action_id = "", attempt_id = "",
                                   operation = "", fn) {
    if (is.null(lifecycle)) return(fn())
    lifecycle_span(lifecycle, kind, action_id, attempt_id,
                   lifecycle_correlation, operation, fn)
  }
  lifecycle_next_attempt <- function(action_id, kind) {
    lifecycle_sequence <<- lifecycle_sequence + 1L
    paste0(action_id, ":", kind, ":", lifecycle_sequence)
  }
  lifecycle_end_run <- function(error = NULL) {
    if (isTRUE(lifecycle_run_finished)) return(invisible(NULL))
    lifecycle_run_finished <<- TRUE
    lifecycle_emit("run", "end", error = error)
    invisible(NULL)
  }
  if (!is.null(deadline)) {
    previous_deadline <- deadline_enter(deadline)
    on.exit(deadline_leave(previous_deadline), add = TRUE)
  }
  run_deadline_at <- if (deadline_active()) {
    .praxo_deadline_state$deadline_at
  } else {
    NA_real_
  }
  outcome_recorded <- FALSE
  outcome_for_error <- function(error) {
    code <- error_code(error)
    if (identical(code, "AGENT_CANCELLED")) {
      list(state = "cancelled", reason = "AGENT_CANCELLED")
    } else if (identical(code, "AGENT_DEADLINE_EXCEEDED")) {
      list(state = "failed", reason = "AGENT_DEADLINE_EXCEEDED")
    } else if (nzchar(code)) {
      list(state = "failed", reason = code)
    } else if (deadline_expired()) {
      list(state = "failed", reason = "AGENT_DEADLINE_EXCEEDED")
    } else {
      list(state = "failed", reason = "EXECUTION_INTERNAL")
    }
  }
  record_run_outcome <- function(state_name, reason_name) {
    if (isTRUE(outcome_recorded)) return(invisible(NULL))
    outcome_recorded <<- TRUE
    if (is.null(outcome_ledger)) return(invisible(NULL))
    record <- outcome_record(run_id, session_id, state_name, reason_name,
                             effect_certainty = "unknown",
                             retry_authorized = FALSE)
    outcome_ledger_record(outcome_ledger, record)
    invisible(NULL)
  }
  total <- usage()
  emit <- function(type, data = NULL) {
    if (!is.null(events)) sink_emit(events, list(type = type, sessionId = session_id, runId = run_id, data = data))
  }
  emit_stream <- function(kind, step, data) {
    if (is.null(on_stream)) return(invisible(NULL))
    on_stream(stream_part(run_id, session_id, kind, step, data))
    invisible(NULL)
  }
  check_cancel <- function() {
    if (deadline_expired()) {
      praxo_error("AGENT_DEADLINE_EXCEEDED",
                  "agent: execution deadline exceeded")
    }
    if (!is.null(cancellation) && isTRUE(cancellation())) {
      praxo_error("AGENT_CANCELLED", "agent: cancelled")
    }
    invisible(NULL)
  }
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
  authorize <- function(action) {
    if (is.null(policy)) return(invisible(NULL))
    action_id <- lifecycle_action_id
    attempt_id <- lifecycle_next_attempt(action_id, "policy")
    lifecycle_span_local("policy", action_id, attempt_id, "policy.authorize",
      function() {
        decision <- tryCatch(policy(action), error = function(error) {
          if (nzchar(error_code(error))) stop(error)
          praxo_error("AGENT_POLICY_FAILED", "agent: policy backend failed")
        })
        decision <- validate_decision(decision)
        if (!isTRUE(decision$allowed)) {
          praxo_error("AGENT_POLICY_DENIED",
                      paste0("agent: ", action$kind, " denied: ", decision$reason))
        }
        invisible(NULL)
      })
    invisible(NULL)
  }
  tool_allowed <- function(name) {
    length(allowed_tools) == 0L || name %in% allowed_tools
  }
  apply_interrupt <- function(call) {
    if (!(call$name %in% interrupt_on)) {
      return(list(call = call, skip = FALSE))
    }
    if (is.null(on_interrupt_decision) && is.null(on_interrupt)) {
      praxo_error("AGENT_INTERRUPT_UNHANDLED",
                  "agent: approval handler not configured")
    }
    emit("tool.interrupt", list(name = call$name, arguments = call$arguments))
    request <- unserialize(serialize(interrupt(run_id, session_id, call), NULL))
    if (!is.null(on_interrupt_decision)) {
      decision <- on_interrupt_decision(request)
      action <- decision$action %||% ""
      if (action == interrupt_approve) {
        return(list(call = call, skip = FALSE))
      }
      if (action == interrupt_edit) {
        if (is.null(decision$arguments)) {
          praxo_error("AGENT_INTERRUPT_DECISION_INVALID",
                      "agent: edit requires arguments")
        }
        call$arguments <- decision$arguments
        return(list(call = call, skip = FALSE))
      }
      if (action == interrupt_reject) {
        praxo_error("AGENT_APPROVAL_DENIED",
                    paste0("agent: tool call denied by approval: ", call$name,
                           ": ", decision$reason %||% ""))
      }
      if (action == interrupt_respond) {
        return(list(call = call, skip = TRUE,
                    value = decision$response %||% ""))
      }
      praxo_error("AGENT_INTERRUPT_DECISION_INVALID",
                  paste0("agent: invalid interrupt decision: ", action))
    }
    if (!isTRUE(on_interrupt(request))) {
      praxo_error("AGENT_APPROVAL_DENIED",
                  paste0("agent: tool call denied by approval: ", call$name))
    }
    list(call = call, skip = FALSE)
  }
  entered <- integer()
  before_run <- function(state) {
    for (index in seq_along(middleware)) {
      entered <<- c(entered, index)
      hook <- middleware[[index]]$before_run
      if (!is.null(hook)) hook(state)
    }
  }
  after_run <- function(result, error) {
    first_error <- NULL
    for (index in entered) {
      hook <- middleware[[index]]$after_run
      if (is.null(hook)) next
      tryCatch(hook(result, error), error = function(caught) {
        if (is.null(first_error)) {
          first_error <<- caught
        } else {
          first_error <<- attach_secondary(first_error, caught)
        }
      })
    }
    first_error
  }
  initial_error <- tryCatch({ check_cancel(); NULL }, error = function(error) error)
  if (!is.null(initial_error)) {
    ledger_failure <- tryCatch({
      outcome <- outcome_for_error(initial_error)
      record_run_outcome(outcome$state, outcome$reason)
      NULL
    }, error = function(caught) caught)
    if (!is.null(ledger_failure)) {
      initial_error <- attach_secondary(initial_error, ledger_failure)
    }
    stop(initial_error)
  }
  state <- list(runId = run_id, prompt = prompt)
  startup_error <- tryCatch({
    before_run(state)
    check_cancel()
    NULL
  }, error = function(error) error)
  if (!is.null(startup_error)) {
    cleanup_error <- after_run(NULL, startup_error)
    if (!is.null(cleanup_error)) {
      startup_error <- attach_secondary(startup_error, cleanup_error)
    }
    ledger_failure <- tryCatch({
      outcome <- outcome_for_error(startup_error)
      record_run_outcome(outcome$state, outcome$reason)
      NULL
    }, error = function(caught) caught)
    if (!is.null(ledger_failure)) {
      startup_error <- attach_secondary(startup_error, ledger_failure)
    }
    stop(startup_error)
  }
  model_call <- function(request_value) {
    if (!is.null(on_delta) && !is.null(streaming_model)) {
      streaming_model(request_value, on_delta)
    } else {
      model(request_value)
    }
  }
  if (length(model_middleware) > 0L) {
    compose_model_middleware <- function(factory, next_call) {
      force(next_call)
      factory(next_call)
    }
    for (index in rev(seq_along(model_middleware))) {
      model_call <- compose_model_middleware(model_middleware[[index]], model_call)
    }
  }
  after_run_invoked <- FALSE
  completion_started <- FALSE
  lifecycle_emit("run", "start")
  tryCatch({
    emit_stream("values", 0L, list(prompt = prompt, messages = length(messages)))
    emit("run.started")
    for (step in seq_len(max_steps)) {
      model_action_id <- paste0(run_id, ":model:", step)
      lifecycle_action_id <- model_action_id
      result <- lifecycle_span_local("modelAction", model_action_id, "",
        "model.generate", function() {
          check_cancel()
          authorize(list(kind = "model.generate", sessionId = session_id))
          specs <- lapply(tools, tool_spec_for)
          request_value <- request(messages, specs)
          lifecycle_span_local("modelAttempt", model_action_id,
            lifecycle_next_attempt(model_action_id, "model"), "model.generate",
            function() model_call(request_value))
        })
      check_cancel()
      emit_stream("messages", step, result$message)
      total <- usage_plus(total, result$usage)
      if (max_tokens > 0L && total$inputTokens + total$outputTokens > max_tokens) {
        praxo_error("AGENT_MAX_TOKENS", "token budget exceeded")
      }
      if (length(result$message$toolCalls) == 0L) {
        messages[[length(messages) + 1L]] <- result$message
        outcome <- run_result(run_id, result$message$content %||% "", step, total,
                              messages = messages)
        after_run_invoked <- TRUE
        cleanup_error <- after_run(outcome, NULL)
        check_cancel()
        if (!is.null(cleanup_error)) stop(cleanup_error)
        emit_stream("checkpoint", outcome$steps, outcome)
        completion_started <- TRUE
        emit("run.completed")
        tryCatch(record_run_outcome("succeeded", "OK"),
                 error = function(ignored) NULL)
        lifecycle_end_run()
        return(outcome)
      }
      prepared <- list()
      for (call_index in seq_along(result$message$toolCalls)) {
        call <- result$message$toolCalls[[call_index]]
        tool_action_id <- paste0(run_id, ":tool:", step, ":", call_index)
        lifecycle_action_id <- tool_action_id
        check_cancel()
        original_name <- call$name
        original_arguments <- unserialize(serialize(call$arguments, NULL))
        if (!tool_allowed(original_name)) {
          praxo_error("AGENT_TOOL_NOT_ALLOWED",
                      paste0("agent: tool ", original_name, " is not allowed"))
        }
        authorize(list(kind = "tool.invoke", sessionId = session_id,
                       toolName = original_name, arguments = original_arguments))
        for (item in middleware) {
          hook <- item$before_tool
          if (!is.null(hook)) call <- hook(call)
        }
        if (!tool_allowed(call$name)) {
          praxo_error("AGENT_TOOL_NOT_ALLOWED",
                      paste0("agent: tool ", call$name, " is not allowed"))
        }
        interrupted <- apply_interrupt(call)
        call <- interrupted$call
        if (isTRUE(interrupted$skip)) {
          prepared[[length(prepared) + 1L]] <- list(call = call, skip = TRUE,
                                                    value = interrupted$value)
          next
        }
        if (!identical(call$name, original_name) ||
            !identical(call$arguments, original_arguments)) {
          authorize(list(kind = "tool.invoke", sessionId = session_id,
                         toolName = call$name, arguments = call$arguments))
        }
        tool <- NULL
        for (candidate in tools) if (identical(candidate$name, call$name)) tool <- candidate
        if (is.null(tool)) praxo_error("TOOL_NOT_FOUND", "tool not found")
        emit("tool.call", list(name = call$name, arguments = call$arguments))
        emit_stream("tasks", step,
                    list(status = "start", name = call$name,
                         arguments = call$arguments))
        prepared[[length(prepared) + 1L]] <- list(tool = tool, call = call,
                                                   action_id = tool_action_id)
      }
      recorded <- result$message
      recorded$toolCalls <- lapply(prepared, function(item) item$call)
      messages[[length(messages) + 1L]] <- recorded
      execute <- function(item) {
        if (isTRUE(item$skip)) {
          return(list(value = item$value))
        }
        deadline_condition <- function() {
          structure(
            class = c("praxo_error", "error", "condition"),
            list(message = "agent: execution deadline exceeded",
                 code = "AGENT_DEADLINE_EXCEEDED")
          )
        }
        if (!is.na(run_deadline_at) &&
            as.numeric(Sys.time()) >= run_deadline_at) {
          return(list(error = deadline_condition()))
        }
        if (!is.null(cancellation) && isTRUE(cancellation())) {
          return(list(error = tryCatch(
            praxo_error("AGENT_CANCELLED", "agent: cancelled"),
            error = function(error) error
          )))
        }
        outcome <- tryCatch(
          list(value = lifecycle_span_local("toolAction",
            item$action_id %||% "", "", "tool.invoke", function() {
              lifecycle_span_local("toolAttempt", item$action_id %||% "",
                lifecycle_next_attempt(item$action_id %||% "", "tool"),
                "tool.invoke", function() item$tool$invoke(item$call$arguments))
            })),
          error = function(error) list(error = error)
        )
        if (!is.na(run_deadline_at) &&
            as.numeric(Sys.time()) >= run_deadline_at) {
          deadline_error <- deadline_condition()
          if (!is.null(outcome$error)) {
            deadline_error$secondary_errors <- list(outcome$error)
            attr(deadline_error, "secondary_errors") <- list(outcome$error)
          }
          return(list(error = deadline_error))
        }
        outcome
      }
      workers <- min(max_parallel_tools, length(prepared))
      values <- if (workers > 1L) {
        if (.Platform$OS.type == "windows") {
          cluster <- parallel::makeCluster(workers)
          on.exit(parallel::stopCluster(cluster), add = TRUE)
          parallel::parLapply(cluster, prepared, execute)
        } else {
          parallel::mclapply(prepared, execute, mc.cores = workers)
        }
      } else {
        lapply(prepared, execute)
      }
      first_error <- NULL
      for (index in seq_along(prepared)) {
        outcome <- values[[index]]
        call <- prepared[[index]]$call
        task_data <- list(status = "end", name = call$name, result = outcome$value)
        if (!is.null(outcome$error)) {
          task_data$error <- conditionMessage(outcome$error)
        }
        stream_error <- tryCatch({
          emit_stream("tasks", step, task_data)
          NULL
        }, error = function(caught) caught)
        if (!is.null(stream_error)) {
          if (!is.null(first_error)) {
            first_error <- attach_secondary(first_error, stream_error)
            stop(first_error)
          }
          stop(stream_error)
        }
        if (!is.null(on_tool_result)) {
          observed <- tryCatch({
            on_tool_result(call, outcome$value, outcome$error)
            NULL
          }, error = function(caught) caught)
          if (!is.null(observed) && is.null(first_error)) first_error <- observed
        }
        if (!is.null(outcome$error)) {
          if (is.null(first_error)) first_error <- outcome$error
          next
        }
        if (!is.null(first_error)) next
        encoded <- if (is.null(tool_serializer)) json_encode(outcome$value) else tool_serializer(outcome$value)
        messages[[length(messages) + 1L]] <- message(
          roles$tool, encoded, tool_id = call$id)
        emit_stream("updates", step,
                    list(messages = length(messages), tool = call$name))
      }
      if (!is.null(first_error)) stop(first_error)
      check_cancel()
    }
    praxo_error("AGENT_MAX_STEPS", "maximum steps exceeded")
  }, error = function(error) {
    if (deadline_expired() &&
        !identical(error_code(error), "AGENT_DEADLINE_EXCEEDED")) {
      deadline_error <- tryCatch(
        praxo_error("AGENT_DEADLINE_EXCEEDED",
                    "agent: execution deadline exceeded"),
        error = function(caught) caught
      )
      deadline_error <- attach_secondary(deadline_error, error)
      error <- deadline_error
    }
    if (!after_run_invoked) {
      cleanup_error <- after_run(NULL, error)
      if (!is.null(cleanup_error)) {
        error <- attach_secondary(error, cleanup_error)
      }
    }
    if (!completion_started) {
      if (identical(error_code(error), "AGENT_CANCELLED")) {
        tryCatch(
          emit_stream("values", 0L,
                      list(status = "cancelled", reason = "AGENT_CANCELLED")),
          error = function(ignored) NULL
        )
      }
      data <- list(error = conditionMessage(error))
      if (!is.null(error_projector)) {
        projected <- tryCatch(error_projector(error), error = function(ignored) NULL)
        if (!is.null(projected)) data <- projected
      }
      report_error <- tryCatch({
        emit("run.failed", data)
        NULL
      }, error = function(caught) caught)
      if (!is.null(report_error)) {
        error <- attach_secondary(error, report_error)
      }
    }
    ledger_failure <- tryCatch({
      outcome <- outcome_for_error(error)
      record_run_outcome(outcome$state, outcome$reason)
      NULL
    }, error = function(caught) caught)
    if (!is.null(ledger_failure)) {
      error <- attach_secondary(error, ledger_failure)
    }
    lifecycle_end_run(error)
    stop(error)
  })
}

