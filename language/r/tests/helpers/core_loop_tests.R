
expect_code <- function(expr, code) {
  error <- tryCatch({ force(expr); NULL }, error = function(e) e)
  stopifnot(inherits(error, "praxo_error"), identical(error$code, code))
}

call <- toolcall_parse('{"name":"echo","input":{"text":"hi"}}')
stopifnot(!is.null(call), identical(call$name, "echo"), identical(call$input$text, "hi"))
stopifnot(identical(
  toolcall_strip('hello<tool_call name="echo">{"text":"hi"}</tool_call>world'),
  "helloworld"
))
schema <- json_parse('{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}')
errors <- schema_validate(schema, json_parse("{}"))
stopifnot(length(errors) == 1L, identical(errors[[1]]$path, "$.name"))
manifest <- plugin_parse_manifest('{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},"health":{},"isolation":"process"}')
stopifnot(identical(manifest$id, "com.example.echo"))

integer_schema <- json_parse('{"type":"integer"}')
stopifnot(length(schema_validate(integer_schema, 2.5)) == 1L)
untyped_enum <- json_parse('{"enum":["a",null,{"x":1},[1]]}')
stopifnot(length(schema_validate(untyped_enum, "a")) == 0L)
stopifnot(length(schema_validate(untyped_enum, json_parse("null"))) == 0L)
stopifnot(length(schema_validate(untyped_enum, json_parse('{"x":1.0}'))) == 0L)
stopifnot(length(schema_validate(untyped_enum, json_parse('[1.0]'))) == 0L)
stopifnot(length(schema_validate(untyped_enum, "b")) == 1L)
stopifnot(length(schema_validate(json_parse('{"enum":[]}'), "b")) == 0L)
number_enum <- json_parse('{"type":"number","enum":[1]}')
stopifnot(length(schema_validate(number_enum, 1.0)) == 0L)
stopifnot(length(schema_validate(number_enum, TRUE)) == 1L)
stopifnot(length(schema_validate(json_parse('{"type":"object","enum":[{"x":1}]}'), json_parse('{"x":1.0}'))) == 0L)
unicode_schema <- json_parse('{"type":"string","minLength":2,"maxLength":2}')
stopifnot(length(schema_validate(unicode_schema, "你好")) == 0L)
stopifnot(length(schema_validate(unicode_schema, "你")) == 1L)

spec_parameters <- json_parse('{"type":"object","properties":{"value":{"type":"string"}}}')
spec_tool <- list(
  name = "custom",
  description = "Custom",
  parameters = spec_parameters,
  risk = "read",
  invoke = function(arguments) arguments
)
spec_value <- tool_spec_for(spec_tool)
stopifnot(identical(spec_value$name, "custom"))
stopifnot(identical(spec_value$description, "Custom"))
stopifnot(identical(spec_value$risk, "read"))
stopifnot(identical(spec_value$parameters$type, "object"))
explicit_tool <- list(
  name = "explicit",
  description = "Explicit",
  invoke = function(arguments) arguments,
  spec = function() {
    tool_spec("explicit", "Explicit",
              json_parse('{"type":"object","required":["value"]}'), "write")
  }
)
explicit_value <- tool_spec_for(explicit_tool)
stopifnot(identical(explicit_value$name, "explicit"))
stopifnot(identical(explicit_value$risk, "write"))
stopifnot(identical(explicit_value$parameters$required[[1L]], "value"))
plain_value <- tool_spec_for(list(name = "plain", description = "Plain",
                                  invoke = function(arguments) arguments))
stopifnot(identical(plain_value$name, "plain"))
stopifnot(is.null(plain_value$risk))
stopifnot(is.null(plain_value$parameters))

limit <- call_limit(1L, 1L)
stopifnot(is.null(call_limit_model(limit)))
expect_code(call_limit_model(limit), "AGENT_MODEL_CALL_LIMIT")
stopifnot(is.null(call_limit_tool(limit)))
expect_code(call_limit_tool(limit), "AGENT_TOOL_CALL_LIMIT")

first_run <- call_limit(1L, 0L)
second_run <- call_limit(1L, 0L)
stopifnot(is.null(call_limit_model(first_run)))
stopifnot(is.null(call_limit_model(second_run)))
expect_code(call_limit_model(first_run), "AGENT_MODEL_CALL_LIMIT")

history <- list(messages = list(list(
  content = "email a@b.com",
  toolCalls = list(list(arguments = list(
    email = "a@b.com",
    nested = list(ssn = "123-45-6789")
  )))
)))
redacted <- redact_value(history)
stopifnot(identical(
  redacted$messages[[1L]]$toolCalls[[1L]]$arguments$email,
  "[REDACTED:email]"
))
stopifnot(identical(
  redacted$messages[[1L]]$toolCalls[[1L]]$arguments$nested$ssn,
  "[REDACTED:ssn]"
))
stopifnot(identical(
  history$messages[[1L]]$toolCalls[[1L]]$arguments$email,
  "a@b.com"
))

pii_delivered <- NULL
pii_sink <- pii_redacted_sink(list(emit = function(event) pii_delivered <<- event))
pii_event <- list(
  type = "tool.call",
  sessionId = "s1",
  runId = "run-1",
  data = list(email = "a@b.com", nested = list(ssn = "123-45-6789"))
)
sink_emit(pii_sink, pii_event)
stopifnot(identical(pii_delivered$type, "tool.call"))
stopifnot(identical(pii_delivered$sessionId, "s1"))
stopifnot(identical(pii_delivered$runId, "run-1"))
stopifnot(identical(pii_delivered$data$email, "[REDACTED:email]"))
stopifnot(identical(pii_delivered$data$nested$ssn, "[REDACTED:ssn]"))
stopifnot(identical(pii_event$data$email, "a@b.com"))
stopifnot(identical(
  redact_event_value(list(email = "a@b.com")),
  list(email = "[REDACTED:email]")
))
deep_pii <- list(email = "a@b.com")
for (index in 1:34) deep_pii <- list(nested = deep_pii)
bounded_pii_data <- list(
  deep_pii,
  list(items = lapply(1:4096, function(index) "x")),
  list(value = strrep("x", 1048577L))
)
for (bounded_data in bounded_pii_data) {
  bounded_called <- FALSE
  bounded_sink <- pii_redacted_sink(list(emit = function(event) {
    bounded_called <<- TRUE
  }))
  expect_code(
    sink_emit(bounded_sink, list(type = "tool.call", sessionId = "s1",
                                 runId = "run-1", data = bounded_data)),
    "POLICY_ERROR"
  )
  stopifnot(!bounded_called)
}

allow <- checkpoint_allowlist()
checkpoint_register(allow, "spec.payload")
encoded <- checkpoint_marshal(allow, "spec.payload", list(value = "x"))
decoded <- checkpoint_unmarshal(allow, encoded)
stopifnot(identical(decoded$value, "x"))

capacity <- context_budget(2L, 0L)
compacted <- compact_context(capacity, list(message(roles$system, strrep("x", 1000L))))
stopifnot(identical(compacted[[2L]], FALSE))


tool_response <- function(name, arguments) {
  response(message(roles$assistant, "", tool_calls = list(tool_call("c1", name, arguments))))
}

done_response <- response(message(roles$assistant, "done"))

record_policy <- function(deny_tool = FALSE) {
  actions <- list()
  list(
    actions = function() actions,
    hook = function(action) {
      actions[[length(actions) + 1L]] <<- action
      if (deny_tool && identical(action$kind, "tool.invoke")) {
        return(list(allowed = FALSE, reason = "blocked"))
      }
      list(allowed = TRUE, reason = "ok")
    }
  )
}

make_echo_tools <- function(invoked) {
  list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      invoked$items <- c(invoked$items, list(arguments))
      arguments
    }
  ))
}

arguments_test <- function() {
  invoked <- new.env(parent = emptyenv())
  invoked$items <- list()
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) tool_response("echo", list(text = "hi")) else done_response
  }
  policy <- record_policy()
  middleware <- list(list(before_tool = function(call) {
    call$arguments <- list(text = "mutated")
    call
  }))
  result <- agent_run(model, "go", tools = make_echo_tools(invoked),
                      policy = policy$hook, middleware = middleware)
  stopifnot(identical(result$output, "done"))
  stopifnot(identical(invoked$items[[1L]]$text, "mutated"))
  actions <- Filter(function(action) identical(action$kind, "tool.invoke"), policy$actions())
  stopifnot(length(actions) == 2L)
  stopifnot(identical(actions[[1L]]$arguments$text, "hi"))
  stopifnot(identical(actions[[2L]]$arguments$text, "mutated"))
}

final_name_test <- function() {
  echo_invoked <- new.env(parent = emptyenv())
  echo_invoked$items <- list()
  other_invoked <- new.env(parent = emptyenv())
  other_invoked$items <- list()
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) tool_response("echo", list(text = "hi")) else done_response
  }
  tools <- c(
    make_echo_tools(echo_invoked),
    list(list(name = "other", description = "Other", invoke = function(arguments) {
      other_invoked$items <- c(other_invoked$items, list(arguments))
      arguments
    }))
  )
  policy <- record_policy()
  middleware <- list(list(before_tool = function(call) {
    call$name <- "other"
    call
  }))
  agent_run(model, "go", tools = tools, policy = policy$hook, middleware = middleware)
  stopifnot(length(echo_invoked$items) == 0L)
  stopifnot(length(other_invoked$items) == 1L)
  names <- vapply(
    Filter(function(action) identical(action$kind, "tool.invoke"), policy$actions()),
    function(action) action$toolName,
    character(1)
  )
  stopifnot(identical(names, c("echo", "other")))

  denied_invoked <- new.env(parent = emptyenv())
  denied_invoked$items <- list()
  step <- 0L
  denied_model <- function(request) {
    step <<- step + 1L
    if (step == 1L) tool_response("echo", list()) else done_response
  }
  denied <- tryCatch({
    agent_run(denied_model, "go", tools = make_echo_tools(denied_invoked),
              allowed_tools = "echo",
              middleware = list(list(before_tool = function(call) {
                call$name <- "other"
                call
              })))
    NULL
  }, error = function(error) error)
  stopifnot(identical(denied$code, "AGENT_TOOL_NOT_ALLOWED"))
  stopifnot(length(denied_invoked$items) == 0L)
}

unchanged_test <- function() {
  invoked <- new.env(parent = emptyenv())
  invoked$items <- list()
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) tool_response("echo", list(text = "hi")) else done_response
  }
  policy <- record_policy()
  agent_run(model, "go", tools = make_echo_tools(invoked), policy = policy$hook,
            middleware = list(list(before_tool = function(call) call)))
  actions <- Filter(function(action) identical(action$kind, "tool.invoke"), policy$actions())
  stopifnot(length(actions) == 1L)
}

initial_denial_test <- function() {
  invoked <- new.env(parent = emptyenv())
  invoked$items <- list()
  before_tool_calls <- 0L
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) tool_response("echo", list()) else done_response
  }
  policy <- record_policy(deny_tool = TRUE)
  error <- tryCatch({
    agent_run(model, "go", tools = make_echo_tools(invoked), policy = policy$hook,
              middleware = list(list(before_tool = function(call) {
                before_tool_calls <<- before_tool_calls + 1L
                call
              })))
    NULL
  }, error = function(error) error)
  stopifnot(identical(error$code, "AGENT_POLICY_DENIED"))
  stopifnot(before_tool_calls == 0L, length(invoked$items) == 0L)
}

run_id_test <- function() {
  model <- function(request) done_response
  first <- agent_run(model, "go")
  second <- agent_run(model, "go")
  stopifnot(!identical(first$runId, second$runId))
}

correlation_test <- function() {
  stopifnot(is.null(current_correlation()))
  child_seen <- NULL
  parent_seen <- NULL
  parent_after <- NULL
  policy_seen <- list()
  middleware_seen <- list()
  model_middleware_seen <- list()
  tool_seen <- list()
  step <- 0L
  child_model <- function(request) {
    child_seen <<- current_correlation()
    done_response
  }
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) {
      parent_seen <<- current_correlation()
      child <- agent_run(child_model, "child", session_id = "child-session")
      stopifnot(identical(child$output, "done"))
      parent_after <<- current_correlation()
      return(tool_response("echo", list(text = "hi")))
    }
    done_response
  }
  tools <- list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      tool_seen[[length(tool_seen) + 1L]] <<- current_correlation()
      arguments
    }
  ))
  policy <- function(action) {
    policy_seen[[length(policy_seen) + 1L]] <<- current_correlation()
    list(allowed = TRUE, reason = "ok")
  }
  middleware <- list(list(
    before_run = function(state) {
      middleware_seen[[length(middleware_seen) + 1L]] <<- current_correlation()
    },
    before_tool = function(call) {
      middleware_seen[[length(middleware_seen) + 1L]] <<- current_correlation()
      call
    },
    after_run = function(result, error) {
      middleware_seen[[length(middleware_seen) + 1L]] <<- current_correlation()
    }
  ))
  model_middleware <- list(function(next_call) {
    function(request) {
      model_middleware_seen[[length(model_middleware_seen) + 1L]] <<- current_correlation()
      next_call(request)
    }
  })
  result <- agent_run(model, "go", tools = tools, policy = policy,
                      middleware = middleware,
                      model_middleware = model_middleware,
                      session_id = "parent-session")
  stopifnot(is.null(current_correlation()))
  parent_correlation <- list(
    runId = result$runId,
    rootRunId = result$runId,
    parentRunId = "",
    sessionId = "parent-session"
  )
  stopifnot(identical(parent_seen, parent_correlation))
  stopifnot(identical(parent_after, parent_correlation))
  stopifnot(length(policy_seen) > 0L &&
    all(vapply(policy_seen, identical, logical(1), parent_correlation)))
  stopifnot(length(middleware_seen) == 3L &&
    all(vapply(middleware_seen, identical, logical(1), parent_correlation)))
  stopifnot(length(model_middleware_seen) > 0L &&
    all(vapply(model_middleware_seen, identical, logical(1), parent_correlation)))
  stopifnot(length(tool_seen) == 1L &&
    all(vapply(tool_seen, identical, logical(1), parent_correlation)))
  stopifnot(!is.null(child_seen))
  stopifnot(!identical(child_seen$runId, parent_correlation$runId))
  stopifnot(identical(child_seen$rootRunId, parent_correlation$runId))
  stopifnot(identical(child_seen$parentRunId, parent_correlation$runId))
  stopifnot(identical(child_seen$sessionId, "child-session"))
  failed_seen <- NULL
  error <- tryCatch({
    agent_run(function(request) {
      failed_seen <<- current_correlation()
      stop("model boom")
    }, "go", session_id = "error-session")
    NULL
  }, error = function(caught) caught)
  stopifnot(inherits(error, "simpleError"), !is.null(failed_seen))
  stopifnot(is.null(current_correlation()))
}

lifecycle_startup_test <- function() {
  calls <- character()
  events <- character()
  sink <- list(emit = function(event) events <<- c(events, event$type))
  middleware <- list(
    list(
      before_run = function(state) calls <<- c(calls, "first.before"),
      after_run = function(result, error) calls <<- c(calls, "first.after")
    ),
    list(
      before_run = function(state) {
        calls <<- c(calls, "second.before")
        stop("startup failed")
      },
      after_run = function(result, error) calls <<- c(calls, "second.after")
    ),
    list(
      before_run = function(state) calls <<- c(calls, "third.before"),
      after_run = function(result, error) calls <<- c(calls, "third.after")
    )
  )
  error <- tryCatch({
    agent_run(function(request) done_response, "go", events = sink, middleware = middleware)
    NULL
  }, error = function(error) error)
  stopifnot(grepl("startup failed", conditionMessage(error), fixed = TRUE))
  stopifnot(identical(calls, c("first.before", "second.before", "first.after", "second.after")))
  stopifnot(length(events) == 0L)
}

lifecycle_startup_event_test <- function() {
  calls <- character()
  events <- character()
  sink <- list(emit = function(event) {
    events <<- c(events, event$type)
    if (identical(event$type, "run.started")) stop("sink unavailable")
  })
  middleware <- list(list(
    before_run = function(state) calls <<- c(calls, "acquire"),
    after_run = function(result, error) calls <<- c(calls, "release:error")
  ))
  error <- tryCatch({
    agent_run(function(request) done_response, "go", events = sink, middleware = middleware)
    NULL
  }, error = function(error) error)
  stopifnot(grepl("sink unavailable", conditionMessage(error), fixed = TRUE))
  stopifnot(identical(calls, c("acquire", "release:error")))
  stopifnot(identical(events, c("run.started", "run.failed")))
}

lifecycle_continue_test <- function() {
  calls <- character()
  middleware <- list(
    list(after_run = function(result, error) {
      calls <<- c(calls, "first.after")
      stop("cleanup failed")
    }),
    list(after_run = function(result, error) calls <<- c(calls, "second.after"))
  )
  failing_model <- function(request) stop("run failed")
  error <- tryCatch({
    agent_run(failing_model, "go", middleware = middleware)
    NULL
  }, error = function(error) error)
  stopifnot(grepl("run failed", conditionMessage(error), fixed = TRUE))
  stopifnot(identical(calls, c("first.after", "second.after")))
}

lifecycle_failclosed_test <- function() {
  calls <- character()
  events <- character()
  sink <- list(emit = function(event) events <<- c(events, event$type))
  middleware <- list(
    list(after_run = function(result, error) {
      calls <<- c(calls, "first.after")
      stop("cleanup failed")
    }),
    list(after_run = function(result, error) calls <<- c(calls, "second.after"))
  )
  error <- tryCatch({
    agent_run(function(request) done_response, "go", events = sink, middleware = middleware)
    NULL
  }, error = function(error) error)
  stopifnot(grepl("cleanup failed", conditionMessage(error), fixed = TRUE))
  stopifnot(identical(calls, c("first.after", "second.after")))
  stopifnot(identical(events, c("run.started", "run.failed")))
}

policy_decision_strict_test <- function() {
  capture_error <- function(expr) {
    tryCatch({ force(expr); NULL }, error = function(error) error)
  }
  error_decision <- simpleError("not a decision")
  error_decision$allowed <- TRUE
  malformed <- list(
    "false", 1, 0, list(), list(allowed = "false"),
    list(allowed = "true"), list(allowed = 1), list(allowed = NULL),
    list(allowed = TRUE, reason = 7), simpleError("not a decision"),
    error_decision
  )
  for (decision in malformed) {
    for (kind in c("model.generate", "tool.invoke")) {
      invoked <- new.env(parent = emptyenv())
      invoked$items <- list()
      calls <- 0L
      step <- 0L
      model <- function(request) {
        calls <<- calls + 1L
        step <<- step + 1L
        if (step == 1L) tool_response("echo", list(text = "original")) else done_response
      }
      policy <- function(action) {
        if (identical(action$kind, kind)) return(decision)
        list(allowed = TRUE, reason = "ok")
      }
      error <- capture_error(agent_run(model, "go", tools = make_echo_tools(invoked),
                                       policy = policy))
      stopifnot(inherits(error, "praxo_error"),
                identical(error$code, "AGENT_POLICY_FAILED"))
      stopifnot(length(invoked$items) == 0L)
      stopifnot(calls == if (identical(kind, "model.generate")) 0L else 1L)
    }
  }
  calls <- 0L
  error <- capture_error(agent_run(function(request) {
    calls <<- calls + 1L
    done_response
  }, "go", policy = function(action) list(allowed = FALSE, reason = "no")))
  stopifnot(identical(error$code, "AGENT_POLICY_DENIED"), calls == 0L)
  error <- capture_error(agent_run(function(request) {
    calls <<- calls + 1L
    done_response
  }, "go", policy = function(action) stop("policy backend")))
  stopifnot(identical(error$code, "AGENT_POLICY_FAILED"), calls == 0L)
  for (edit in c("middleware", "hitl")) {
    invoked <- new.env(parent = emptyenv())
    invoked$items <- list()
    step <- 0L
    model <- function(request) {
      step <<- step + 1L
      if (step == 1L) tool_response("echo", list(text = "original")) else done_response
    }
    policy <- function(action) {
      if (identical(action$kind, "tool.invoke") &&
          identical(action$arguments$text, "changed")) {
        return(list(allowed = "false"))
      }
      list(allowed = TRUE)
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
    error <- capture_error(do.call(agent_run, c(list(
      model = model, prompt = "go", tools = make_echo_tools(invoked), policy = policy
    ), extra)))
    stopifnot(inherits(error, "praxo_error"),
              identical(error$code, "AGENT_POLICY_FAILED"),
              length(invoked$items) == 0L)
  }
}

run_id_test()
correlation_test()
policy_decision_strict_test()
arguments_test()
final_name_test()
unchanged_test()
initial_denial_test()
lifecycle_startup_test()
lifecycle_startup_event_test()
lifecycle_continue_test()
lifecycle_failclosed_test()

