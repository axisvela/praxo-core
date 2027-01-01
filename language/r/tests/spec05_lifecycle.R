args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
candidates <- c(normalizePath(file.path(test_dir, "..", "..", ".."), winslash = "/", mustWork = FALSE),
                normalizePath(file.path(test_dir, "..", ".."), winslash = "/", mustWork = FALSE))
roots <- candidates[file.exists(file.path(candidates, "language", "r", "R", "json.R"))]
if (length(roots)) {
  root <- roots[[1]]
  cor_dir <- file.path(root, "language", "r", "R")
  for (file in c("json.R", "core.R", "execution.R", "correlation_core.R",
                 "correlation_state.R", "correlation_propagation.R",
                 "lifecycle.R", "otel.R", "otel_lifecycle.R", "agent.R")) {
    source(file.path(cor_dir, file))
  }
} else if (requireNamespace("praxocore", quietly = TRUE)) {
  library(praxocore)
} else {
  cat("SPEC 0.5.0 lifecycle tests skipped: source tree unavailable\n")
  quit(save = "no", status = 0)
}

check <- function(condition, message) {
  if (!isTRUE(condition)) stop(paste0("SPEC05 lifecycle: ", message), call. = FALSE)
}

span_list <- function(bodies) {
  spans <- list()
  for (body in bodies) {
    payload <- json_parse(body)
    if (is.null(payload$resourceSpans)) next
    for (resource in payload$resourceSpans) {
      for (scope in resource$scopeSpans) {
        for (span in scope$spans) {
          spans[[length(spans) + 1L]] <- span
        }
      }
    }
  }
  spans
}

metric_names <- function(bodies) {
  names <- character()
  for (body in bodies) {
    payload <- json_parse(body)
    if (is.null(payload$resourceMetrics)) next
    for (resource in payload$resourceMetrics) {
      for (scope in resource$scopeMetrics) {
        for (metric in scope$metrics) {
          names <- c(names, metric$name)
        }
      }
    }
  }
  names
}

attrs_of <- function(span) {
  keys <- vapply(span$attributes, function(item) item$key, character(1))
  values <- vapply(span$attributes, function(item) item$value$stringValue,
                   character(1))
  names(values) <- keys
  values
}

make_tools <- function() {
  list(list(
    name = "echo",
    description = "Echo",
    invoke = function(arguments) {
      Sys.sleep(0.005)
      "ok"
    }
  ))
}

make_model <- function(fail = FALSE) {
  calls <- 0L
  function(request_value) {
    calls <<- calls + 1L
    if (fail) praxo_error("AGENT_MODEL_FAILED", "model failed")
    Sys.sleep(0.005)
    if (calls == 1L) {
      response(message = message(roles$assistant, "", tool_calls = list(
        tool_call("call-1", "echo", list(value = "x"))
      )))
    } else {
      response(message = message(roles$assistant, "done"))
    }
  }
}

events <- list()
observer <- function(event) events[[length(events) + 1L]] <<- event
policy_allow <- function(action) list(allowed = TRUE, reason = "")
result <- agent_run(make_model(), "go", tools = make_tools(),
                    policy = policy_allow, session_id = "session-1",
                    lifecycle = observer)
check(identical(result$output, "done"), "agent output")
counts <- list()
for (event in events) {
  key <- paste0(event$kind, ":", event$phase, ":", event$outcome)
  counts[[key]] <- (counts[[key]] %||% 0L) + 1L
  check(identical(event$run_id, result$runId), "event run id")
  check(identical(event$root_run_id, result$runId), "event root run id")
  check(identical(event$session_id, "session-1"), "event session")
}
for (key in c("run:start:", "run:end:completed",
              "modelAction:start:", "modelAction:end:completed",
              "modelAttempt:start:", "modelAttempt:end:completed",
              "toolAction:start:", "toolAction:end:completed",
              "toolAttempt:start:", "toolAttempt:end:completed",
              "policy:start:", "policy:end:completed")) {
  check((counts[[key]] %||% 0L) > 0L, paste0("missing ", key))
}
policy_actions <- vapply(Filter(function(event) {
  identical(event$kind, "policy") && identical(event$phase, "start") &&
    nzchar(event$action_id)
}, events), function(event) event$action_id, character(1))
action_ids <- unique(vapply(Filter(function(event) {
  event$kind %in% c("modelAction", "toolAction") && event$phase == "start"
}, events), function(event) event$action_id, character(1)))
check(length(policy_actions) > 0L, "policy action ids")
check(all(policy_actions %in% action_ids), "policy action matches action")
attempts <- Filter(function(event) {
  event$kind %in% c("modelAttempt", "toolAttempt") && event$phase == "start"
}, events)
check(length(attempts) >= 2L &&
      all(vapply(attempts, function(event) nzchar(event$attempt_id), logical(1))),
      "attempt ids")

check(inherits(tryCatch(otel_lifecycle(), error = function(e) e), "praxo_error"),
      "missing lifecycle provider")
error <- tryCatch(otel_lifecycle(mode = "legacy",
  transport = function(url, body) list(status = 200L, body = "")),
  error = function(e) e)
check(inherits(error, "praxo_error") &&
      identical(error$code, "OTEL_LIFECYCLE_MODE"), "lifecycle mode")

trace_bodies <- character()
metric_bodies <- character()
adapter <- otel_lifecycle(
  transport = function(url, body) {
    trace_bodies <<- c(trace_bodies, body)
    list(status = 200L, body = "")
  },
  metrics_transport = function(url, body) {
    metric_bodies <<- c(metric_bodies, body)
    list(status = 200L, body = "")
  },
  service_name = "praxo-test")
result <- agent_run(make_model(), "go", tools = make_tools(),
                    policy = policy_allow, session_id = "session-1",
                    lifecycle = adapter)
check(identical(result$output, "done"), "otel agent output")
spans <- span_list(trace_bodies)
by_name <- list()
for (span in spans) {
  by_name[[span$name]] <- c(by_name[[span$name]] %||% list(), list(span))
}
for (name in unlist(lifecycle_span_names, use.names = FALSE)) {
  check(!is.null(by_name[[name]]), paste0("missing span ", name))
}
run_span <- by_name[["agent.run"]][[1L]]
model_action <- by_name[["model.generate"]][[1L]]
model_attempt <- by_name[["model.attempt"]][[1L]]
tool_action <- by_name[["tool.invoke"]][[1L]]
tool_attempt <- by_name[["tool.attempt"]][[1L]]
check(identical(model_action$parentSpanId, run_span$spanId), "model parent")
check(identical(model_attempt$parentSpanId, model_action$spanId), "model attempt parent")
check(identical(tool_action$parentSpanId, run_span$spanId), "tool parent")
check(identical(tool_attempt$parentSpanId, tool_action$spanId), "tool attempt parent")
check(nchar(run_span$traceId) == 32L && nchar(run_span$spanId) == 16L, "span ids")
for (span in spans) {
  check(as.numeric(span$endTimeUnixNano) >= as.numeric(span$startTimeUnixNano),
        "span timestamps")
  attrs <- attrs_of(span)
  for (key in c("praxo.session.id", "praxo.run.id", "praxo.root_run.id",
                "praxo.action.id", "praxo.attempt.id")) {
    check(!(key %in% names(attrs)), paste0("privacy leaked ", key))
  }
}
check(identical(attrs_of(run_span)[["praxo.outcome"]], "completed"), "run outcome")
check(run_span$status$code == 1L, "run status ok")
check(as.numeric(tool_action$endTimeUnixNano) >
      as.numeric(tool_action$startTimeUnixNano), "tool duration")
names <- metric_names(metric_bodies)
for (name in lifecycle_metrics) check(name %in% names, paste0("missing metric ", name))
check(!(lifecycle_legacy_failure_metric %in% names), "legacy failure metric")

denied_events <- list()
denied_result <- tryCatch(agent_run(make_model(), "go", tools = make_tools(),
  policy = function(action) list(allowed = FALSE, reason = "blocked"),
  session_id = "session-1", lifecycle = function(event) {
    denied_events[[length(denied_events) + 1L]] <<- event
  }), error = function(e) e)
check(inherits(denied_result, "praxo_error") &&
      identical(denied_result$code, "AGENT_POLICY_DENIED"), "policy denied")
run_end <- Filter(function(event) {
  event$kind == "run" && event$phase == "end"
}, denied_events)[[1L]]
check(identical(run_end$outcome, "policy-denied"), "policy denied outcome")
check(identical(run_end$error$code, "AGENT_POLICY_DENIED") &&
      identical(run_end$error$category, "governance"), "policy denied error")

opt_bodies <- character()
opt_adapter <- otel_lifecycle(
  transport = function(url, body) {
    opt_bodies <<- c(opt_bodies, body)
    list(status = 200L, body = "")
  },
  include_correlation_ids = TRUE)
tryCatch(agent_run(make_model(), "go", tools = make_tools(),
  policy = function(action) list(allowed = FALSE, reason = "blocked"),
  session_id = "session-1", lifecycle = opt_adapter), error = function(e) NULL)
opt_spans <- span_list(opt_bodies)
opt_run <- Filter(function(span) span$name == "agent.run", opt_spans)[[1L]]
opt_attrs <- attrs_of(opt_run)
check(identical(opt_attrs[["praxo.outcome"]], "policy-denied"), "opt outcome")
check(nzchar(opt_attrs[["praxo.run.id"]] %||% ""), "opt run id")
check(identical(opt_attrs[["praxo.session.id"]], "session-1"), "opt session")
check(opt_run$status$code == 0L, "policy denied unset status")
policy_span <- Filter(function(span) span$name == "policy.evaluate", opt_spans)[[1L]]
check(identical(attrs_of(policy_span)[["praxo.error.code"]],
                "AGENT_POLICY_DENIED"), "policy error code")

remote_trace <- "0102030405060708090a0b0c0d0e0f10"
remote_span <- "0102030405060708"
remote_traceparent <- paste0("00-", remote_trace, "-", remote_span, "-01")
link_bodies <- character()
link_adapter <- otel_lifecycle(
  transport = function(url, body) {
    link_bodies <<- c(link_bodies, body)
    list(status = 200L, body = "")
  },
  parent_traceparent = remote_traceparent,
  parent_tracestate = "vendor=value",
  links = function(event) {
    if (identical(event$kind, "run")) {
      list(list(traceId = remote_trace, spanId = "1112131415161718"))
    } else list()
  })
link_adapter$observe(lifecycle_event("run", "start", run_id = "run-link",
  root_run_id = "run-link", session_id = "s-1", at = 100.0,
  traceparent = remote_traceparent, tracestate = "vendor=value"))
link_adapter$observe(lifecycle_event("run", "end", run_id = "run-link",
  root_run_id = "run-link", session_id = "s-1", at = 100.5,
  outcome = "completed"))
link_span <- span_list(link_bodies)[[1L]]
check(identical(link_span$traceId, remote_trace), "propagated trace id")
check(identical(link_span$parentSpanId, remote_span), "propagated parent span")
check(length(link_span$links) == 1L &&
      identical(link_span$links[[1L]]$spanId, "1112131415161718"), "span link")
headers <- otel_lifecycle_headers(link_adapter)
check(startsWith(headers$traceparent, paste0("00-", remote_trace, "-")),
      "injected headers")
check(identical(headers$tracestate, "vendor=value"), "injected tracestate")
extracted <- otel_lifecycle_extract(headers)
check(identical(extracted$traceId, remote_trace), "extracted trace")
injected <- otel_lifecycle_inject(remote_trace, remote_span, "00", "vendor=value")
check(identical(injected$traceparent,
                paste0("00-", remote_trace, "-", remote_span, "-00")),
      "inject traceparent")
check(identical(injected$tracestate, "vendor=value"), "inject tracestate")
check(inherits(tryCatch(otel_lifecycle_extract(list(
  traceparent = "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01")),
  error = function(e) e), "praxo_error"), "reject uppercase traceparent")

nonblocking_bodies <- character()
nonblocking <- otel_lifecycle(transport = function(url, body) {
  nonblocking_bodies <<- c(nonblocking_bodies, body)
  list(status = 500L, body = "down")
})
nonblocking_result <- agent_run(make_model(), "go", tools = make_tools(),
  policy = policy_allow, session_id = "session-1", lifecycle = nonblocking)
check(identical(nonblocking_result$output, "done"), "nonblocking result")
check(nonblocking$exportFailures > 0L, "nonblocking export failures")

legacy_bodies <- character()
legacy_sink <- otel_sink("http://otel.test/v1/traces",
  transport = function(url, body) {
    legacy_bodies <<- c(legacy_bodies, body)
    list(status = 200L, body = "")
  })
dedup_bodies <- character()
dedup_adapter <- otel_lifecycle(transport = function(url, body) {
  dedup_bodies <<- c(dedup_bodies, body)
  list(status = 200L, body = "")
})
dedup_result <- agent_run(make_model(), "go", tools = make_tools(),
  events = legacy_sink, policy = policy_allow, session_id = "session-1",
  lifecycle = dedup_adapter)
check(identical(dedup_result$output, "done"), "dedup result")
legacy_names <- vapply(span_list(legacy_bodies), function(span) span$name, character(1))
dedup_names <- vapply(span_list(dedup_bodies), function(span) span$name, character(1))
check("praxo.run.started" %in% legacy_names, "legacy span retained")
check("agent.run" %in% dedup_names, "lifecycle span emitted")
check(length(intersect(legacy_names, dedup_names)) == 0L, "no duplicate spans")
cat("SPEC 0.5.0 R lifecycle-v1 OTel passed\n")
