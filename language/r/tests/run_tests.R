args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
if (requireNamespace("praxocore", quietly = TRUE)) {
  library(praxocore)
} else {
  root <- normalizePath(file.path(test_dir, "..", "..", ".."))
  source(file.path(root, "language", "r", "R", "json.R"))
  source(file.path(root, "language", "r", "R", "toolcall.R"))
  source(file.path(root, "language", "r", "R", "jsonschema.R"))
  source(file.path(root, "language", "r", "R", "plugin.R"))
  source(file.path(root, "language", "r", "R", "execution.R"))
  source(file.path(root, "language", "r", "R", "core.R"))
  source(file.path(root, "language", "r", "R", "retriever.R"))
  source(file.path(root, "language", "r", "R", "delegation.R"))
  source(file.path(root, "language", "r", "R", "openaicompat.R"))
  source(file.path(root, "language", "r", "R", "anthropic.R"))
  source(file.path(root, "language", "r", "R", "gemini.R"))
  source(file.path(root, "language", "r", "R", "harmovela.R"))
  source(file.path(root, "language", "r", "R", "otel.R"))
  source(file.path(root, "language", "r", "R", "mcp.R"))
  source(file.path(root, "language", "r", "R", "kelivela.R"))
}
if (!exists("candidate_run", mode = "function")) {
  candidate_dir <- file.path(test_dir, "..", "R")
  if (file.exists(file.path(candidate_dir, "candidate.R"))) {
    source(file.path(candidate_dir, "candidate_errors.R"))
    source(file.path(candidate_dir, "candidate.R"))
  }
}
if (!exists("fake_mcp_response", mode = "function")) {
  source(file.path(test_dir, "helpers", "fake_mcp_server.R"))
}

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

run_id_test()
arguments_test()
final_name_test()
unchanged_test()
initial_denial_test()
lifecycle_startup_test()
lifecycle_startup_event_test()
lifecycle_continue_test()
lifecycle_failclosed_test()


model_cancel_test <- function() {
  cancelled <- FALSE
  calls <- character()
  events <- character()
  sink <- list(emit = function(event) events <<- c(events, event$type))
  model <- function(request) {
    cancelled <<- TRUE
    done_response
  }
  error <- tryCatch({
    agent_run(model, "go", events = sink, cancellation = function() cancelled,
              middleware = list(list(after_run = function(result, error) {
                calls <<- c(calls, "after")
              })))
    NULL
  }, error = function(error) error)
  stopifnot(identical(error$code, "AGENT_CANCELLED"))
  stopifnot(identical(calls, "after"))
  stopifnot(identical(events, c("run.started", "run.failed")))
}

tool_cancel_test <- function() {
  cancelled <- FALSE
  effects <- 0L
  calls <- character()
  tools <- list(
    list(name = "cancel", description = "Cancel", invoke = function(arguments) {
      cancelled <<- TRUE
      NULL
    }),
    list(name = "effect", description = "Effect", invoke = function(arguments) {
      effects <<- effects + 1L
      NULL
    })
  )
  step <- 0L
  model <- function(request) {
    step <<- step + 1L
    if (step == 1L) {
      response(message(roles$assistant, "", tool_calls = list(
        tool_call("c1", "cancel", list()),
        tool_call("c2", "effect", list())
      )))
    } else {
      done_response
    }
  }
  error <- tryCatch({
    agent_run(model, "go", tools = tools, cancellation = function() cancelled,
              middleware = list(list(after_run = function(result, error) {
                calls <<- c(calls, "after")
              })))
    NULL
  }, error = function(error) error)
  stopifnot(identical(error$code, "AGENT_CANCELLED"))
  stopifnot(effects == 0L, identical(calls, "after"))
}

stream_callback_test <- function() {
  calls <- character()
  events <- character()
  sink <- list(emit = function(event) events <<- c(events, event$type))
  streaming_model <- function(request, on_delta) {
    on_delta("x")
    done_response
  }
  error <- tryCatch({
    agent_run(function(request) done_response, "go", events = sink,
              streaming_model = streaming_model,
              on_delta = function(delta) stop("callback failed"),
              middleware = list(list(after_run = function(result, error) {
                calls <<- c(calls, "after")
              })))
    NULL
  }, error = function(error) error)
  stopifnot(grepl("callback failed", conditionMessage(error), fixed = TRUE))
  stopifnot(identical(calls, "after"))
  stopifnot(identical(events, c("run.started", "run.failed")))
}

sse_parser_test <- function() {
  truncated <- 'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n'
  error <- tryCatch(parse_sse_stream(truncated), error = function(error) error)
  stopifnot(identical(error$code, "MODEL_STREAM"))
  half <- 'data: {"choices":[{"delta":{"content":"hi"}}]}\n\ndata: {"choices"'
  error <- tryCatch(parse_sse_stream(half), error = function(error) error)
  stopifnot(identical(error$code, "MODEL_STREAM"))
  complete <- 'data: {"choices":[{"delta":{"content":"hi"}}]}\n\ndata: [DONE]\n\n'
  response <- parse_sse_stream(complete)
  stopifnot(identical(response$message$content, "hi"))
}

model_cancel_test()
tool_cancel_test()
stream_callback_test()
sse_parser_test()


parallel_tools_test <- function() {
  step <- 0L
  second_messages <- new.env(parent = emptyenv())
  second_messages$value <- list()
  model <- function(request) {
    if (step == 0L) {
      step <<- 1L
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("a1", "a", list()),
        tool_call("b1", "b", list())
      ))))
    }
    second_messages$value <- request$messages
    done_response
  }
  tools <- list(
    list(name = "a", description = "A", invoke = function(arguments) {
      Sys.sleep(0.2)
      list(name = "a")
    }),
    list(name = "b", description = "B", invoke = function(arguments) {
      Sys.sleep(0.2)
      list(name = "b")
    })
  )
  started <- Sys.time()
  result <- agent_run(model, "go", tools = tools, max_parallel_tools = 2L)
  elapsed <- as.numeric(difftime(Sys.time(), started, units = "secs"))
  stopifnot(identical(result$output, "done"))
  if (.Platform$OS.type != "windows") {
    stopifnot(elapsed < 0.35)
  }
  tool_messages <- Filter(function(item) identical(item$role, roles$tool),
                          second_messages$value)
  names <- vapply(tool_messages, function(item) {
    value <- json_parse(item$content)
    value$name
  }, character(1))
  stopifnot(identical(names, c("a", "b")))
}

hitl_approve_test <- function() {
  calls <- 0L
  step <- 0L
  model <- function(request) {
    if (step == 0L) {
      step <<- 1L
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("c1", "echo", list(value = "original"))
      ))))
    }
    response(message(roles$assistant, "done"))
  }
  tools <- list(list(name = "echo", description = "Echo", invoke = function(arguments) {
    calls <<- calls + 1L
    arguments
  }))
  result <- agent_run(model, "go", tools = tools, interrupt_on = "echo",
                      on_interrupt_decision = function(interrupt) {
                        interrupt_decision(interrupt_approve)
                      })
  stopifnot(identical(result$output, "done"), calls == 1L)

  step <- 0L
  calls <- 0L
  expect_code(agent_run(model, "go", tools = tools, interrupt_on = "echo",
                        on_interrupt_decision = function(interrupt) {
                          interrupt_decision(interrupt_reject, reason = "no")
                        }), "AGENT_APPROVAL_DENIED")
  stopifnot(calls == 0L)

  step <- 0L
  calls <- 0L
  expect_code(agent_run(model, "go", tools = tools, interrupt_on = "echo"),
              "AGENT_INTERRUPT_UNHANDLED")
  stopifnot(calls == 0L)

  step <- 0L
  calls <- 0L
  actions <- list()
  policy <- function(action) {
    if (identical(action$kind, "tool.invoke")) {
      actions[[length(actions) + 1L]] <<- action
    }
    list(allowed = TRUE, reason = "")
  }
  agent_run(model, "go", tools = tools, policy = policy, interrupt_on = "echo",
            on_interrupt_decision = function(interrupt) {
              interrupt_decision(interrupt_edit, list(value = "edited"))
            })
  stopifnot(calls == 1L, length(actions) == 2L)
  stopifnot(identical(actions[[2L]]$arguments$value, "edited"))

  step <- 0L
  types <- character()
  events <- list(emit = function(event) types <<- c(types, event$type))
  agent_run(model, "go", tools = tools, events = events, interrupt_on = "echo",
            on_interrupt_decision = function(interrupt) {
              interrupt_decision(interrupt_approve)
            })
  stopifnot(sum(types == "tool.interrupt") == 1L)
}

hitl_approve_test()

parallel_tools_test()

openai_compatible_test <- function() {
  captured <- new.env(parent = emptyenv())
  transport <- function(path, payload) {
    captured$path <- path
    captured$payload <- payload
    json_parse(paste0(
      '{"choices":[{"message":{"role":"assistant","content":"hello",',
      '"tool_calls":[{"id":"call-1","type":"function","function":',
      '{"name":"echo","arguments":"{\\"text\\":\\"hi\\"}"}}]},',
      '"finish_reason":"tool_calls"}],',
      '"usage":{"prompt_tokens":7,"completion_tokens":3}}'
    ))
  }
  adapter <- openai_compatible("https://example.test/v1/", "test-model",
                               api_key = "secret", transport = transport)
  request_value <- request(
    messages = list(
      message(roles$system, "sys"),
      message(roles$user, "hi"),
      message(roles$assistant, "",
              tool_calls = list(tool_call("call-1", "echo", list(text = "hi")))),
      message(roles$tool, '{"ok":true}', tool_id = "call-1")
    ),
    tools = list(tool_spec("echo", "Echo")),
    tool_choice = "auto"
  )
  result <- openai_compatible_generate(adapter, request_value)
  stopifnot(identical(captured$path, "/chat/completions"))
  payload <- captured$payload
  stopifnot(identical(payload$model, "test-model"))
  stopifnot(identical(payload$tool_choice, "auto"))
  stopifnot(identical(payload$messages[[3L]]$tool_calls[[1L]][["function"]]$name, "echo"))
  stopifnot(identical(payload$messages[[3L]]$tool_calls[[1L]][["function"]]$arguments,
                      '{"text":"hi"}'))
  stopifnot(identical(payload$messages[[4L]]$tool_call_id, "call-1"))
  stopifnot(identical(payload$tools[[1L]][["function"]]$name, "echo"))
  stopifnot(identical(payload$tools[[1L]][["function"]]$parameters$type, "object"))
  stopifnot(identical(result$message$content, "hello"))
  stopifnot(identical(result$message$toolCalls[[1L]]$id, "call-1"))
  stopifnot(identical(result$message$toolCalls[[1L]]$name, "echo"))
  stopifnot(identical(result$message$toolCalls[[1L]]$arguments$text, "hi"))
  stopifnot(identical(result$usage$inputTokens, 7L))
  stopifnot(identical(result$usage$outputTokens, 3L))
  stopifnot(identical(result$finishReason, "tool_calls"))

  model <- openai_compatible_model(adapter)
  stopifnot(identical(model(request_value)$message$content, "hello"))

  invalid <- function(path, payload) json_parse(paste0(
    '{"choices":[{"message":{"content":"","tool_calls":[{"id":"call-1",',
    '"function":{"name":"echo","arguments":"not json"}}]}}]}'
  ))
  expect_code(
    openai_compatible_generate(
      openai_compatible("https://example.test/v1", "m", transport = invalid),
      request_value
    ),
    "PROVIDER_JSON"
  )
  expect_code(
    openai_compatible_generate(openai_compatible("", "m"), request_value),
    "PROVIDER_HTTP"
  )
}

openai_compatible_test()

openai_compatible_streaming_test <- function() {
  captured <- new.env(parent = emptyenv())
  stream_transport <- function(path, payload) {
    captured$path <- path
    captured$payload <- payload
    chunks <- list(
      list(choices = list(list(delta = list(content = "he")))),
      list(choices = list(list(delta = list(content = "llo")))),
      list(choices = list(list(delta = list(tool_calls = list(list(
        index = 0L, id = "call-1",
        `function` = list(name = "ec", arguments = '{"text":')
      )))))),
      list(
        choices = list(list(delta = list(tool_calls = list(list(
          index = 0L,
          `function` = list(name = "ho", arguments = '"hi"}')
        ))))),
        usage = list(prompt_tokens = 4L, completion_tokens = 2L)
      ),
      list(choices = list(list(finish_reason = "tool_calls")))
    )
    paste(c(
      vapply(chunks, function(chunk) paste0("data: ", json_encode(chunk)), character(1)),
      "data: [DONE]"
    ), collapse = "\n\n")
  }
  adapter <- openai_compatible("https://example.test/v1", "test-model",
                               api_key = "secret",
                               stream_transport = stream_transport)
  request_value <- request(messages = list(message(roles$user, "hi")))
  deltas <- character()
  result <- openai_compatible_streaming_model(adapter)(
    request_value,
    function(delta) deltas <<- c(deltas, delta)
  )
  stopifnot(isTRUE(captured$payload$stream))
  stopifnot(identical(captured$path, "/chat/completions"))
  stopifnot(identical(deltas, c("he", "llo")))
  stopifnot(identical(result$message$content, "hello"))
  stopifnot(identical(result$message$toolCalls[[1L]]$id, "call-1"))
  stopifnot(identical(result$message$toolCalls[[1L]]$name, "echo"))
  stopifnot(identical(result$message$toolCalls[[1L]]$arguments$text, "hi"))
  stopifnot(identical(result$usage$inputTokens, 4L))
  stopifnot(identical(result$usage$outputTokens, 2L))
  stopifnot(identical(result$finishReason, "tool_calls"))

  text_adapter <- openai_compatible(
    "https://example.test/v1", "test-model",
    transport = function(path, payload) stream_transport(path, payload)
  )
  stopifnot(identical(
    openai_compatible_streaming_model(text_adapter)(request_value)$message$content,
    "hello"
  ))

  expect_code(
    openai_compatible_streaming_model(openai_compatible(
      "https://example.test/v1", "m",
      transport = function(path, payload) list()
    ))(request_value),
    "PROVIDER_HTTP"
  )
  expect_code(
    openai_compatible_streaming_model(openai_compatible("", "m"))(request_value),
    "PROVIDER_HTTP"
  )

  plain <- function(path, payload) paste(c(
    paste0("data: ", json_encode(list(
      choices = list(list(delta = list(content = "ok")))
    ))),
    paste0("data: ", json_encode(list(
      choices = list(list(finish_reason = "stop"))
    ))),
    "data: [DONE]"
  ), collapse = "\n\n")
  plain_adapter <- openai_compatible(
    "https://example.test/v1", "m",
    stream_transport = plain
  )
  run <- agent_run(
    function(request) stop("non-stream model should not run"),
    "go",
    streaming_model = openai_compatible_streaming_model(plain_adapter),
    on_delta = function(delta) invisible(NULL)
  )
  stopifnot(identical(run$output, "ok"))
}

openai_compatible_streaming_test()

anthropic_streaming_test <- function() {
  chunks <- list(
    list(type = "message_start", message = list(
      usage = list(input_tokens = 4L, cache_read_input_tokens = 1L)
    )),
    list(type = "content_block_start", index = 0L,
         content_block = list(type = "text", text = "")),
    list(type = "content_block_delta", index = 0L,
         delta = list(type = "text_delta", text = "he")),
    list(type = "content_block_delta", index = 0L,
         delta = list(type = "text_delta", text = "llo")),
    list(type = "content_block_start", index = 1L,
         content_block = list(type = "tool_use", id = "call-1",
                              name = "echo", input = list())),
    list(type = "content_block_delta", index = 1L,
         delta = list(type = "input_json_delta", partial_json = '{"text":')),
    list(type = "content_block_delta", index = 1L,
         delta = list(type = "input_json_delta", partial_json = '"hi"}')),
    list(type = "message_delta",
         delta = list(stop_reason = "tool_use"),
         usage = list(output_tokens = 2L)),
    list(type = "message_stop")
  )
  body <- paste(vapply(chunks, function(chunk) {
    paste0("data: ", json_encode(chunk))
  }, character(1)), collapse = "\n\n")
  adapter <- anthropic("https://example.test", "claude-test", api_key = "ak",
                       stream_transport = function(path, payload) {
                         stopifnot(identical(path, "/v1/messages"))
                         stopifnot(isTRUE(payload$stream))
                         body
                       })
  request_value <- request(messages = list(message(roles$user, "hi")))
  deltas <- character()
  result <- anthropic_streaming_model(adapter)(
    request_value,
    function(delta) deltas <<- c(deltas, delta)
  )
  stopifnot(identical(deltas, c("he", "llo")))
  stopifnot(identical(result$message$content, "hello"))
  stopifnot(identical(result$message$toolCalls[[1L]]$id, "call-1"))
  stopifnot(identical(result$message$toolCalls[[1L]]$name, "echo"))
  stopifnot(identical(result$message$toolCalls[[1L]]$arguments$text, "hi"))
  stopifnot(identical(result$usage$inputTokens, 4L))
  stopifnot(identical(result$usage$outputTokens, 2L))
  stopifnot(identical(result$usage$cachedTokens, 1L))
  stopifnot(identical(result$finishReason, "tool_use"))
}

anthropic_streaming_test()

harmovela_test <- function() {
  captured <- new.env(parent = emptyenv())
  transport <- function(path, envelope) {
    captured$path <- path
    captured$envelope <- envelope
    list(status = 201L, body = "")
  }
  sink <- harmovela_sink("http://harmovela.test/aep/api/", transport = transport)
  event <- list(
    type = "tool.call",
    sessionId = "s1",
    runId = "run-123",
    data = list(name = "echo")
  )
  sink$emit(event)
  stopifnot(identical(captured$path, "/events"))
  envelope <- captured$envelope
  stopifnot(identical(envelope$spec_version, "0.2"))
  stopifnot(grepl("^run-123-[0-9]+$", envelope$id))
  stopifnot(identical(envelope$type, "tool.call"))
  stopifnot(identical(envelope$source, "praxo-core"))
  stopifnot(grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{9}Z$",
                  envelope$created_at))
  stopifnot(identical(envelope$payload$name, "echo"))
  stopifnot(identical(envelope$payload$session_id, "s1"))
  stopifnot(identical(envelope$payload$run_id, "run-123"))

  custom <- harmovela_sink("http://harmovela.test", source = "custom",
                           spec_version = "0.3", transport = transport)
  merged <- list(
    type = "tool.call",
    sessionId = "s1",
    data = list(name = "echo", session_id = "event-side", run_id = "old")
  )
  custom$emit(merged)
  envelope <- captured$envelope
  stopifnot(identical(envelope$source, "custom"))
  stopifnot(identical(envelope$spec_version, "0.3"))
  stopifnot(startsWith(envelope$id, "s1-"))
  stopifnot(identical(envelope$payload$session_id, "s1"))
  stopifnot(identical(envelope$payload$run_id, "old"))

  for (status in c(200L, 201L, 204L, 299L)) {
    accepted <- harmovela_sink("http://harmovela.test",
                               transport = function(path, envelope) {
                                 list(status = status, body = "")
                               })
    accepted$emit(event)
  }

  failing <- harmovela_sink(
    "http://harmovela.test",
    transport = function(path, envelope) {
      list(status = 503L, body = paste(rep("service down ", 100L), collapse = ""))
    }
  )
  error <- tryCatch({ failing$emit(event); NULL }, error = function(error) error)
  stopifnot(inherits(error, "praxo_error"), identical(error$code, "HARMOVELA_HTTP"))
  stopifnot(grepl("503", conditionMessage(error), fixed = TRUE))
  stopifnot(grepl("service down", conditionMessage(error), fixed = TRUE))
  stopifnot(nchar(conditionMessage(error)) <= 600L)
}

harmovela_test()

otel_test <- function() {
  captured <- new.env(parent = emptyenv())
  transport <- function(url, body) {
    captured$url <- url
    captured$body <- body
    list(status = 200L, body = "")
  }
  sink <- otel_sink("http://otel.test/v1/traces",
                    service_name = "praxo-test",
                    transport = transport,
                    allowed_data_keys = "name")
  event <- list(
    type = "tool.call",
    sessionId = "s1",
    runId = "run-123",
    data = list(name = "echo", secret = "hidden"),
    at = "2026-11-10T07:00:00Z"
  )
  sink$emit(event)
  stopifnot(identical(captured$url, "http://otel.test/v1/traces"))
  payload <- json_parse(captured$body)
  span <- payload$resourceSpans[[1L]]$scopeSpans[[1L]]$spans[[1L]]
  stopifnot(identical(span$name, "praxo.tool.call"))
  stopifnot(nchar(span$traceId) == 32L, nchar(span$spanId) == 16L)
  stopifnot(identical(span$startTimeUnixNano, span$endTimeUnixNano))
  keys <- vapply(span$attributes, function(item) item$key, character(1L))
  values <- vapply(span$attributes, function(item) item$value$stringValue,
                   character(1L))
  names(values) <- keys
  stopifnot(identical(values[["praxo.event.type"]], "tool.call"))
  stopifnot(!("praxo.session.id" %in% keys))
  stopifnot(!("praxo.run.id" %in% keys))
  stopifnot(identical(values[["praxo.event.data.name"]], "echo"))
  stopifnot(!("praxo.event.data.secret" %in% keys))

  sink$emit(event)
  second <- json_parse(captured$body)
  second_span <- second$resourceSpans[[1L]]$scopeSpans[[1L]]$spans[[1L]]
  stopifnot(identical(span$traceId, second_span$traceId))
  stopifnot(identical(span$spanId, second_span$spanId))

  correlated <- new.env(parent = emptyenv())
  correlated_sink <- otel_sink(
    "http://otel.test/v1/traces",
    include_correlation_ids = TRUE,
    transport = function(url, body) {
      correlated$body <- body
      list(status = 200L, body = "")
    }
  )
  correlated_sink$emit(event)
  correlated_payload <- json_parse(correlated$body)
  correlated_span <- correlated_payload$resourceSpans[[1L]]$scopeSpans[[1L]]$spans[[1L]]
  correlated_keys <- vapply(correlated_span$attributes,
                            function(item) item$key, character(1L))
  correlated_values <- vapply(correlated_span$attributes,
                              function(item) item$value$stringValue,
                              character(1L))
  names(correlated_values) <- correlated_keys
  stopifnot(identical(correlated_values[["praxo.session.id"]], "s1"))
  stopifnot(identical(correlated_values[["praxo.run.id"]], "run-123"))

  failing <- otel_sink("http://otel.test/v1/traces",
                       transport = function(url, body) {
                         list(status = 503L, body = "down")
                       })
  error <- tryCatch({ failing$emit(event); NULL }, error = function(error) error)
  stopifnot(inherits(error, "praxo_error"), identical(error$code, "OTEL_HTTP"))

  metric_captured <- new.env(parent = emptyenv())
  metrics <- otel_metrics(
    "http://otel.test/v1/metrics",
    service_name = "praxo-test",
    transport = function(url, body) {
      metric_captured$url <- url
      metric_captured$body <- body
      list(status = 200L, body = "")
    }
  )
  metrics$record_failure(list(code = "AGENT_MAX_STEPS",
                              category = "resource",
                              operation = "run.execute"))
  stopifnot(identical(metric_captured$url,
                      "http://otel.test/v1/metrics"))
  metric_payload <- json_parse(metric_captured$body)
  metric <- metric_payload$resourceMetrics[[1L]]$scopeMetrics[[1L]]$metrics[[1L]]
  stopifnot(identical(metric$name, "praxo.execution.failures"))
  stopifnot(identical(metric$unit, "{failure}"))
  stopifnot(metric$sum$aggregationTemporality == 2)
  stopifnot(identical(metric$sum$isMonotonic, TRUE))
  metric_point <- metric$sum$dataPoints[[1L]]
  stopifnot(identical(metric_point$asInt, "1"))
  stopifnot(identical(metric_point$startTimeUnixNano,
                      metric_point$timeUnixNano))
  metric_attributes <- vapply(metric_point$attributes, function(item) {
    item$value$stringValue
  }, character(1L))
  names(metric_attributes) <- vapply(metric_point$attributes,
                                     function(item) item$key, character(1L))
  stopifnot(identical(metric_attributes, c(
    code = "AGENT_MAX_STEPS",
    category = "resource",
    operation = "run.execute"
  )))

  rejected_called <- FALSE
  rejecting_metrics <- otel_metrics(
    "http://otel.test/v1/metrics",
    transport = function(url, body) {
      rejected_called <<- TRUE
      list(status = 200L, body = "")
    }
  )
  expect_code(
    rejecting_metrics$record_failure(list(
      code = "AGENT_MAX_STEPS",
      category = "resource",
      operation = "run.execute",
      run_id = "run-123"
    )),
    "AGENT_INVALID_OPTIONS"
  )
  expect_code(
    rejecting_metrics$record_failure(list(
      code = "AGENT_MAX_STEPS",
      category = "resource",
      operation = ""
    )),
    "AGENT_INVALID_OPTIONS"
  )
  stopifnot(!rejected_called)

  failing_metrics <- otel_metrics(
    "http://otel.test/v1/metrics",
    transport = function(url, body) {
      list(status = 503L, body = paste(rep("unavailable ", 60L), collapse = ""))
    }
  )
  metric_error <- tryCatch({
    failing_metrics$record_failure(list(
      code = "AGENT_MAX_STEPS",
      category = "resource",
      operation = "run.execute"
    ))
    NULL
  }, error = function(error) error)
  stopifnot(inherits(metric_error, "praxo_error"),
            identical(metric_error$code, "OTEL_HTTP"))
}

otel_test()

retriever_test <- function() {
  document_value <- document("doc-1", "hello:3",
                             metadata = list(source = "test"), score = 0.5)
  wire <- document_wire(document_value)
  stopifnot(identical(wire$id, "doc-1"))
  stopifnot(identical(wire$metadata$source, "test"))
  stopifnot(identical(wire$score, 0.5))
  retriever <- func_retriever(function(query, limit) {
    list(document("doc-1", paste0(query, ":", limit)))
  })
  documents <- retriever_retrieve(retriever, "hello", 3)
  stopifnot(length(documents) == 1L)
  stopifnot(identical(documents[[1L]]$content, "hello:3"))
}

session_test <- function() {
  history <- session("history", messages = list(
    message(roles$user, "first"),
    message(roles$assistant, "hello")
  ))
  seen <- NULL
  model <- function(request) {
    seen <<- request
    response(message(roles$assistant, "done"))
  }
  result <- agent_run(model, "second", session = history)
  stopifnot(identical(result$output, "done"))
  stopifnot(identical(seen$messages[[1L]]$content, "first"))
  stopifnot(identical(seen$messages[[2L]]$content, "hello"))
  stopifnot(identical(seen$messages[[3L]]$content, "second"))
  stopifnot(length(result$messages) == 4L)
  stopifnot(identical(result$messages[[3L]]$content, "second"))
  stopifnot(identical(result$messages[[4L]]$content, "done"))
}

session_test()

retriever_test()

delegation_test <- function() {
  request <- subagent_request("parent", "child", "do work", mode = "fork")
  task <- subagent_run(function(value) subagent_result(output = "done"),
                       request)
  stopifnot(identical(task$status, "completed"))
  stopifnot(identical(task$output, "done"))
  stopifnot(identical(task$mode, "fork"))
  failed <- subagent_run(function(value) stop("boom"), request)
  stopifnot(identical(failed$status, "failed"))
  stopifnot(grepl("boom", failed$error, fixed = TRUE))
  error <- tryCatch({
    subagent_run(function(value) NULL,
                 subagent_request("", "child", "x"))
    NULL
  }, error = function(value) value)
  stopifnot(inherits(error, "praxo_error"))
  stopifnot(identical(error$code, "SUBAGENT_INVALID"))
}

delegation_test()

expect_code(agent_run(function(request) done_response, "go",
                      require_policy = TRUE),
            "AGENT_INVALID_OPTIONS")
expect_code(agent_run(function(request) done_response, "go",
                      require_tool_scope = TRUE),
            "AGENT_INVALID_OPTIONS")
allowed <- agent_run(
  function(request) done_response,
  "go",
  policy = record_policy()$hook,
  allowed_tools = "echo",
  require_policy = TRUE,
  require_tool_scope = TRUE
)
stopifnot(identical(allowed$output, "done"))

source(file.path(test_dir, "helpers", "mcp_tests.R"))
source(file.path(test_dir, "helpers", "provider_tests.R"))
source(file.path(test_dir, "helpers", "boundary_tests.R"))
source(file.path(test_dir, "helpers", "scientific_regressions.R"))
source(file.path(test_dir, "helpers", "kelivela_tests.R"))
source(file.path(test_dir, "helpers", "candidate_tests.R"))
source(file.path(test_dir, "helpers", "execution_tests.R"))
source(file.path(test_dir, "helpers", "stream_tests.R"))
source(file.path(test_dir, "helpers", "jsonschema_tests.R"))
runExecutionRequirementTests()
source(file.path(test_dir, "portable_config.R"))

cat("R core tests passed\n")
