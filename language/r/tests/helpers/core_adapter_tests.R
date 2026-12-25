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
