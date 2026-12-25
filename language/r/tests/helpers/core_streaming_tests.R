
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

