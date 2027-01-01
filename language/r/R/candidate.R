candidate_version <- "0.16.0"
candidate_target_spec_version <- "0.3.0"
candidate_released_spec_version <- "0.4.0"
candidate_empty_scope_token <- "\u0001praxo-candidate-empty-scope"

candidate_options <- function(model, tools = NULL, events = NULL, max_steps = 8L,
                              max_tokens = 0L, session_id = "s1", policy = NULL,
                              middleware = list(), scope = NULL,
                              allowed_tools = NULL, cancellation = NULL,
                              streaming_model = NULL, on_delta = NULL,
                              max_parallel_tools = 0L,
                              interrupt_on = character(),
                              on_interrupt_decision = NULL, on_interrupt = NULL,
                              messages = NULL, allow_no_policy = FALSE,
                              allow_all_tools = FALSE, require_policy = FALSE,
                              require_tool_scope = FALSE,
                              model_middleware = list(), on_tool_result = NULL,
                              on_stream = NULL, deadline = NULL,
                              outcome_ledger = NULL, lifecycle = NULL) {
  options <- new.env(parent = emptyenv())
  options$model <- model
  options$tools <- tools
  options$events <- events
  options$max_steps <- max_steps
  options$max_tokens <- max_tokens
  options$session_id <- session_id
  options$policy <- policy
  options$middleware <- middleware
  options$scope <- scope
  options$allowed_tools <- allowed_tools
  options$cancellation <- cancellation
  options$streaming_model <- streaming_model
  options$on_delta <- on_delta
  options$max_parallel_tools <- max_parallel_tools
  options$interrupt_on <- interrupt_on
  options$on_interrupt_decision <- on_interrupt_decision
  options$on_interrupt <- on_interrupt
  options$messages <- messages
  options$allow_no_policy <- allow_no_policy
  options$allow_all_tools <- allow_all_tools
  options$require_policy <- require_policy
  options$require_tool_scope <- require_tool_scope
  options$model_middleware <- model_middleware
  options$on_tool_result <- on_tool_result
  options$on_stream <- on_stream
  options$deadline <- deadline
  options$outcome_ledger <- outcome_ledger
  options$lifecycle <- lifecycle
  options$registered_snapshot <- if (isTRUE(allow_all_tools) && is.null(scope)) {
    candidate_tool_names(tools)
  } else {
    NULL
  }
  class(options) <- "praxo_candidate_options"
  options
}

candidate_tool_names <- function(tools) {
  if (is.null(tools)) return(character())
  if (is.environment(tools)) tools <- as.list(tools, all.names = TRUE)
  names <- vapply(tools, function(tool) {
    name <- tool$name
    if (is.character(name) && length(name) == 1L && !is.na(name)) name else ""
  }, character(1))
  unique(names[nzchar(names)])
}

candidate_all_registered_tools <- function(options) {
  options$scope <- candidate_tool_names(options$tools)
  options
}

candidate_registry <- function(tools) {
  registry <- list()
  if (is.null(tools)) return(registry)
  if (is.environment(tools)) tools <- as.list(tools, all.names = TRUE)
  for (tool in tools) {
    name <- tool$name
    if (is.character(name) && length(name) == 1L && !is.na(name) && nzchar(name)) {
      if (is.environment(tool)) tool <- as.list(tool, all.names = TRUE)
      tool$spec <- tool_spec_for(tool)
      registry[[name]] <- tool
    }
  }
  registry
}

candidate_validate_response <- function(value) {
  if (!is.list(value) || is.null(value$message) || !is.list(value$message)) {
    praxo_error("MODEL_RESPONSE", "candidate: invalid model response")
  }
  value
}

candidate_wrap_tools <- function(tools, scope) {
  registry <- candidate_registry(tools)
  bound <- list()
  for (name in scope) {
    tool <- registry[[name]]
    if (is.null(tool)) next
    if (is.environment(tool)) tool <- as.list(tool, all.names = TRUE)
    invoke <- tool$invoke
    if (is.function(invoke)) {
      tool$invoke <- local({
        fn <- invoke
        function(arguments) candidate_call("tool.invoke", fn(arguments))
      })
    }
    bound[[length(bound) + 1L]] <- tool
  }
  bound
}

candidate_wrap_middleware <- function(items) {
  if (is.null(items)) return(list())
  lapply(items, function(item) {
    out <- if (is.environment(item)) as.list(item, all.names = TRUE) else item
    if (is.function(out$before_run)) {
      fn <- out$before_run
      out$before_run <- function(state) candidate_call("middleware.invoke", fn(state))
    }
    if (is.function(out$after_run)) {
      fn <- out$after_run
      out$after_run <- function(result, error) {
        candidate_call("middleware.invoke", fn(result, error))
      }
    }
    if (is.function(out$before_tool)) {
      fn <- out$before_tool
      out$before_tool <- function(call) candidate_call("middleware.invoke", fn(call))
    }
    out
  })
}

candidate_wrap_model_middleware <- function(items) {
  if (is.null(items)) return(list())
  lapply(items, function(item) {
    factory <- item
    function(next_call) {
      force(next_call)
      layer <- factory(next_call)
      function(request_value) candidate_call("middleware.invoke", layer(request_value))
    }
  })
}

candidate_wrap_observer <- function(handler) {
  if (is.null(handler)) return(NULL)
  function(call, value, error) candidate_call("hook.invoke", handler(call, value, error))
}

candidate_wrap_sink <- function(sink) {
  if (is.null(sink)) return(NULL)
  list(emit = function(event) candidate_call("sink.emit", sink_emit(sink, event)))
}

candidate_wrap_policy <- function(policy) {
  if (is.null(policy)) return(NULL)
  function(action) candidate_call("policy.authorize", policy(action))
}

candidate_wrap_delta <- function(handler) {
  if (is.null(handler)) return(NULL)
  function(delta) candidate_call("stream.deliver", handler(delta))
}

candidate_wrap_stream <- function(handler) {
  if (is.null(handler)) return(NULL)
  function(part) candidate_call("stream.deliver", handler(part))
}

candidate_wrap_decision <- function(handler) {
  if (is.null(handler)) return(NULL)
  function(request) {
    decision <- candidate_call("approval.decide", handler(request))
    if (is.list(decision) && identical(decision$action, interrupt_reject)) {
      candidate_error(
        "AGENT_APPROVAL_DENIED", "governance", "approval.decide",
        paste0("candidate: tool call denied by approval: ",
               request$call$name %||% "",
               if (is.null(decision$reason)) "" else paste0(": ", decision$reason))
      )
    }
    decision
  }
}

candidate_wrap_interrupt <- function(handler) {
  if (is.null(handler)) return(NULL)
  function(request) {
    allowed <- candidate_call("approval.decide", handler(request))
    if (!isTRUE(allowed)) {
      candidate_error(
        "AGENT_APPROVAL_DENIED", "governance", "approval.decide",
        paste0("candidate: tool call denied by approval: ",
               request$call$name %||% "")
      )
    }
    allowed
  }
}

candidate_prepare <- function(source) {
  if (!inherits(source, "praxo_candidate_options")) {
    candidate_error("AGENT_INVALID_OPTIONS", "configuration", "run.validate",
                    "candidate: options required")
  }
  if (is.null(source$model)) {
    candidate_error("AGENT_MODEL_REQUIRED", "configuration", "run.validate",
                    "candidate: model required")
  }
  flags <- list(
    allow_no_policy = source$allow_no_policy,
    allow_all_tools = source$allow_all_tools,
    require_policy = source$require_policy,
    require_tool_scope = source$require_tool_scope
  )
  for (name in names(flags)) {
    value <- flags[[name]]
    if (!(is.logical(value) && length(value) == 1L && !is.na(value))) {
      candidate_error("AGENT_INVALID_OPTIONS", "configuration", "run.validate",
                      paste0("candidate: ", name, " must be boolean"))
    }
  }
  allow_no_policy <- isTRUE(source$allow_no_policy)
  allow_all_tools <- isTRUE(source$allow_all_tools)
  scope <- source$scope
  if (!is.null(scope) &&
      (!is.character(scope) || anyNA(scope) || any(!nzchar(scope)))) {
    candidate_error("AGENT_INVALID_OPTIONS", "configuration", "run.validate",
                    "candidate: scope names must be nonempty strings")
  }
  if (is.null(source$policy) &&
      (!allow_no_policy || isTRUE(source$require_policy))) {
    candidate_error("AGENT_POLICY_REQUIRED", "configuration", "run.validate",
                    "candidate: policy required")
  }
  if (is.null(scope) &&
      (!allow_all_tools || isTRUE(source$require_tool_scope))) {
    candidate_error("AGENT_TOOL_SCOPE_REQUIRED", "configuration", "run.validate",
                    "candidate: tool scope required")
  }
  if (allow_all_tools && !is.null(scope)) {
    candidate_error("AGENT_INVALID_OPTIONS", "configuration", "run.validate",
                    "candidate: scope conflicts with all-tools opt-out")
  }
  resolved <- if (!is.null(scope)) {
    scope
  } else if (!is.null(source$registered_snapshot)) {
    source$registered_snapshot
  } else {
    character()
  }
  legacy <- source$allowed_tools
  if (is.null(legacy)) {
    legacy <- character()
  } else if (!is.character(legacy)) {
    candidate_error("AGENT_INVALID_OPTIONS", "configuration", "run.validate",
                    "candidate: legacy allowed_tools must be characters")
  }
  if (length(legacy) > 0L) resolved <- resolved[resolved %in% legacy]
  resolved <- unique(resolved)
  if (length(resolved) > 1L) resolved <- sort(resolved, method = "radix")
  bound_tools <- candidate_registry(source$tools)
  delta <- candidate_wrap_delta(source$on_delta)
  streaming <- NULL
  if (!is.null(source$on_delta)) {
    if (is.null(source$streaming_model)) {
      streaming <- function(request, callback) {
        candidate_call("model.stream", {
          praxo_error("MODEL_OPERATION_UNSUPPORTED",
                      "candidate: streaming unsupported")
        })
      }
    } else {
      stream_model <- source$streaming_model
      streaming <- function(request, callback) {
        candidate_call("model.stream",
                       candidate_validate_response(stream_model(request, callback)))
      }
    }
  }
  model_fn <- source$model
  list(
    model = function(request) {
      candidate_call("model.generate", candidate_validate_response(model_fn(request)))
    },
    prompt = NULL,
    tools = candidate_wrap_tools(bound_tools, resolved),
    events = candidate_wrap_sink(source$events),
    max_steps = source$max_steps %||% 8L,
    max_tokens = source$max_tokens %||% 0L,
    session_id = source$session_id %||% "s1",
    policy = candidate_wrap_policy(source$policy),
    middleware = candidate_wrap_middleware(source$middleware),
    allowed_tools = if (length(resolved) > 0L) resolved else candidate_empty_scope_token,
    cancellation = source$cancellation,
    streaming_model = streaming,
    on_delta = delta,
    max_parallel_tools = source$max_parallel_tools %||% 0L,
    interrupt_on = source$interrupt_on %||% character(),
    on_interrupt_decision = candidate_wrap_decision(source$on_interrupt_decision),
    on_interrupt = candidate_wrap_interrupt(source$on_interrupt),
    session = NULL,
    messages = source$messages,
    require_policy = FALSE,
    require_tool_scope = FALSE,
    model_middleware = candidate_wrap_model_middleware(source$model_middleware),
    on_tool_result = candidate_wrap_observer(source$on_tool_result),
    tool_serializer = function(value) {
      candidate_call("tool.result", json_encode(value))
    },
    error_projector = candidate_projection,
    on_stream = candidate_wrap_stream(source$on_stream),
    deadline = source$deadline,
    outcome_ledger = source$outcome_ledger,
    lifecycle = source$lifecycle
  )
}

candidate_run <- function(options, prompt, session = NULL, session_id = NULL) {
  prepared <- candidate_call("run.validate", candidate_prepare(options))
  prepared$prompt <- prompt
  prepared$session <- session
  if (!is.null(session_id)) prepared$session_id <- session_id
  supported <- names(formals(agent_run))
  for (name in setdiff(names(prepared), supported)) prepared[[name]] <- NULL
  candidate_call("run.execute", do.call(agent_run, prepared))
}

candidate_runner <- function(options) {
  force(options)
  frozen <- NULL
  if (inherits(options, "praxo_candidate_options")) {
    frozen <- list(
      policy = options$policy,
      scope = options$scope,
      allowed_tools = options$allowed_tools,
      allow_no_policy = options$allow_no_policy,
      allow_all_tools = options$allow_all_tools,
      require_policy = options$require_policy,
      require_tool_scope = options$require_tool_scope,
      registered_snapshot = options$registered_snapshot,
      tools = candidate_registry(options$tools),
      deadline = options$deadline,
      outcome_ledger = options$outcome_ledger,
      lifecycle = options$lifecycle
    )
  }
  function(prompt, session = NULL, session_id = NULL) {
    source <- options
    if (!is.null(frozen)) {
      source <- new.env(parent = emptyenv())
      for (name in ls(options, all.names = TRUE)) {
        source[[name]] <- options[[name]]
      }
      class(source) <- class(options)
      for (name in names(frozen)) source[[name]] <- frozen[[name]]
    }
    candidate_run(source, prompt, session, session_id)
  }
}
