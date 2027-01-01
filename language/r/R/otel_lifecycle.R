otel_lifecycle = function(mode = "lifecycle-v1", transport = NULL,
                          endpoint = "http://127.0.0.1:4318/v1/traces",
                          metrics_endpoint = "http://127.0.0.1:4318/v1/metrics",
                          service_name = "praxo-core",
                          include_correlation_ids = FALSE,
                          links = NULL, metrics_transport = NULL, clock = NULL,
                          parent_traceparent = NULL, parent_tracestate = NULL) {
  if (is.null(transport) || !is.function(transport)) {
    praxo_error("OTEL_LIFECYCLE_TRACER_REQUIRED",
                "otel: lifecycle tracer provider is required")
  }
  mode_text <- if (!is.character(mode) || length(mode) != 1L || is.na(mode) ||
                   !nzchar(mode)) "lifecycle-v1" else mode
  if (!identical(mode_text, "lifecycle-v1")) {
    praxo_error("OTEL_LIFECYCLE_MODE",
                "otel: lifecycle mode must be lifecycle-v1")
  }
  adapter <- new.env(parent = emptyenv())
  adapter$mode <- mode_text
  adapter$endpoint <- if (!nzchar(endpoint %||% "")) {
    "http://127.0.0.1:4318/v1/traces"
  } else endpoint
  adapter$metricsEndpoint <- if (!nzchar(metrics_endpoint %||% "")) {
    "http://127.0.0.1:4318/v1/metrics"
  } else metrics_endpoint
  adapter$serviceName <- if (!nzchar(service_name %||% "")) {
    "praxo-core"
  } else service_name
  adapter$includeCorrelationIds <- isTRUE(include_correlation_ids)
  adapter$links <- links
  adapter$transport <- transport
  adapter$metricsTransport <- metrics_transport
  adapter$clock <- clock %||% function() as.numeric(Sys.time())
  adapter$parentTraceparent <- parent_traceparent
  adapter$parentTracestate <- parent_tracestate
  adapter$active <- list()
  adapter$sequence <- 0L
  adapter$lastTraceId <- ""
  adapter$lastSpanId <- ""
  adapter$lastTracestate <- NULL
  adapter$exportFailures <- 0L
  adapter$observe <- function(event) otel_lifecycle_observe(adapter, event)
  adapter$observe_lifecycle <- adapter$observe
  class(adapter) <- c("praxo_otel_lifecycle", "environment")
  adapter
}

otel_lifecycle_key = function(event) {
  kind <- as.character(event$kind)[[1L]]
  action_id <- if (identical(kind, "run")) "" else as.character(event$action_id %||% "")[[1L]]
  attempt_id <- if (kind %in% c("run", "modelAction", "toolAction")) {
    ""
  } else {
    as.character(event$attempt_id %||% "")[[1L]]
  }
  run_id <- as.character(event$run_id %||% "")[[1L]]
  list(kind = kind, run_id = run_id, action_id = action_id,
       attempt_id = attempt_id,
       key = paste0("k:", kind, "|", run_id, "|", action_id, "|", attempt_id))
}

otel_lifecycle_nanos = function(adapter, at = NULL) {
  if (is.null(at)) at <- as.numeric(adapter$clock())
  sprintf("%.0f", round(as.numeric(at) * 1e9))
}

otel_lifecycle_span_name = function(kind) {
  name <- lifecycle_span_names[[kind]]
  if (is.null(name)) "execution.unknown" else name
}

otel_lifecycle_new_trace_id = function(adapter, seed) {
  adapter$sequence <- adapter$sequence + 1L
  key <- paste(seed, adapter$sequence, as.numeric(Sys.time()), sep = "|")
  trace_id <- paste0(
    otel_hex32(otel_hash32(paste0("a:", key), 2166136261)),
    otel_hex32(otel_hash32(paste0("b:", key), 3307539480)),
    otel_hex32(otel_hash32(paste0("c:", key), 1540483477)),
    otel_hex32(otel_hash32(paste0("d:", key), 2807494644))
  )
  if (identical(trace_id, paste(rep("0", 32L), collapse = ""))) {
    trace_id <- paste0("1", substr(trace_id, 2L, 32L))
  }
  trace_id
}

otel_lifecycle_new_span_id = function(adapter, seed) {
  adapter$sequence <- adapter$sequence + 1L
  key <- paste(seed, adapter$sequence, as.numeric(Sys.time()), sep = "|")
  span_id <- paste0(
    otel_hex32(otel_hash32(paste0("s1:", key), 2166136261)),
    otel_hex32(otel_hash32(paste0("s2:", key), 3307539480))
  )
  if (identical(span_id, paste(rep("0", 16L), collapse = ""))) {
    span_id <- paste0("1", substr(span_id, 2L, 16L))
  }
  span_id
}

otel_lifecycle_parent = function(adapter, key_info) {
  candidates <- list()
  kind <- key_info$kind
  run_id <- key_info$run_id
  action_id <- key_info$action_id
  add <- function(kind_name, action) {
    candidate <- list(kind = kind_name, run_id = run_id,
                      action_id = action, attempt_id = "")
    candidates[[length(candidates) + 1L]] <<- candidate
  }
  if (identical(kind, "modelAttempt")) {
    add("modelAction", action_id)
  } else if (identical(kind, "toolAttempt")) {
    add("toolAction", action_id)
  } else if (identical(kind, "policy")) {
    add("modelAction", action_id)
    add("toolAction", action_id)
    add("run", "")
  } else if (kind %in% c("modelAction", "toolAction")) {
    add("run", "")
  }
  for (candidate in candidates) {
    candidate_key <- paste0("k:", candidate$kind, "|", candidate$run_id, "|",
                            candidate$action_id, "|", candidate$attempt_id)
    if (!is.null(adapter$active[[candidate_key]])) {
      active <- adapter$active[[candidate_key]]
      return(list(traceId = active$traceId, spanId = active$spanId))
    }
  }
  NULL
}

otel_lifecycle_attributes = function(adapter, event) {
  attributes <- list(
    otel_attribute("praxo.lifecycle.kind", event$kind),
    otel_attribute("praxo.lifecycle.mode", "lifecycle-v1")
  )
  if (isTRUE(adapter$includeCorrelationIds)) {
    add <- function(key, value) {
      if (!is.null(value) && nzchar(value)) {
        attributes[[length(attributes) + 1L]] <<- otel_attribute(key, value)
      }
    }
    add("praxo.session.id", event$session_id)
    add("praxo.run.id", event$run_id)
    add("praxo.root_run.id", event$root_run_id)
    add("praxo.parent_run.id", event$parent_run_id)
    add("praxo.action.id", event$action_id)
    add("praxo.attempt.id", event$attempt_id)
  }
  attributes
}

otel_lifecycle_links = function(adapter, event) {
  if (!is.function(adapter$links)) return(list())
  value <- tryCatch(adapter$links(event), error = function(caught) list())
  if (!is.list(value) || length(value) == 0L) return(list())
  links <- list()
  for (item in value) {
    if (!is.list(item)) next
    trace_id <- as.character(item$traceId %||% item$trace_id %||% "")[[1L]]
    span_id <- as.character(item$spanId %||% item$span_id %||% "")[[1L]]
    if (nchar(trace_id) != 32L || nchar(span_id) != 16L) next
    link <- list(traceId = trace_id, spanId = span_id)
    state <- item$traceState %||% item$tracestate
    if (!is.null(state) && nzchar(as.character(state)[[1L]])) {
      link$traceState <- as.character(state)[[1L]]
    }
    links[[length(links) + 1L]] <- link
  }
  links
}

otel_lifecycle_export = function(adapter, transport, endpoint, body) {
  tryCatch({
    response <- transport(endpoint, body)
    status <- as.integer(response$status %||% 0L)
    if (is.na(status) || status < 200L || status >= 300L) {
      adapter$exportFailures <- adapter$exportFailures + 1L
    }
  }, error = function(caught) {
    adapter$exportFailures <- adapter$exportFailures + 1L
  })
  invisible(NULL)
}

otel_lifecycle_trace_payload = function(adapter, span) {
  list(resourceSpans = list(list(
    resource = list(attributes = list(
      otel_attribute("service.name", adapter$serviceName)
    )),
    scopeSpans = list(list(
      scope = list(name = "praxo-core"),
      spans = list(span)
    ))
  )))
}

otel_lifecycle_metric_payload = function(adapter, name, attributes, value,
                                         kind = "counter") {
  stamp <- otel_lifecycle_nanos(adapter)
  if (identical(kind, "histogram")) {
    point <- list(
      attributes = attributes,
      startTimeUnixNano = stamp,
      timeUnixNano = stamp,
      count = "1",
      sum = as.numeric(value),
      bucketCounts = list("1"),
      explicitBounds = list()
    )
    metric <- list(
      name = name,
      description = "Lifecycle observation metric",
      unit = "s",
      histogram = list(
        dataPoints = list(point),
        aggregationTemporality = 2L
      )
    )
  } else {
    point <- list(
      attributes = attributes,
      startTimeUnixNano = stamp,
      timeUnixNano = stamp,
      asInt = as.character(as.integer(value))
    )
    metric <- list(
      name = name,
      description = "Lifecycle observation metric",
      unit = "{count}",
      sum = list(
        dataPoints = list(point),
        aggregationTemporality = 2L,
        isMonotonic = TRUE
      )
    )
  }
  list(resourceMetrics = list(list(
    resource = list(attributes = list(
      otel_attribute("service.name", adapter$serviceName)
    )),
    scopeMetrics = list(list(
      scope = list(name = "praxo-core"),
      metrics = list(metric)
    ))
  )))
}

otel_lifecycle_record_metrics = function(adapter, active, event) {
  transport <- adapter$metricsTransport %||% adapter$transport
  attributes <- list()
  add <- function(key, value) {
    if (!is.null(value) && nzchar(as.character(value)[[1L]])) {
      attributes[[length(attributes) + 1L]] <<-
        otel_attribute(key, as.character(value)[[1L]])
    }
  }
  if (identical(event$kind, "run")) {
    add("outcome", event$outcome)
    if (!is.null(event$error)) {
      add("code", event$error$code)
      add("category", event$error$category)
      add("operation", event$error$operation)
    }
    body <- json_encode(otel_lifecycle_metric_payload(
      adapter, "praxo.execution.runs", attributes, 1L))
    otel_lifecycle_export(adapter, transport, adapter$metricsEndpoint, body)
    elapsed <- max(0, as.numeric(event$at) - as.numeric(active$startedAt))
    body <- json_encode(otel_lifecycle_metric_payload(
      adapter, "praxo.execution.run.duration", attributes, elapsed,
      kind = "histogram"))
    otel_lifecycle_export(adapter, transport, adapter$metricsEndpoint, body)
  } else if (event$kind %in% c("modelAttempt", "toolAttempt")) {
    add("kind", event$kind)
    add("outcome", event$outcome)
    body <- json_encode(otel_lifecycle_metric_payload(
      adapter, "praxo.execution.attempts", attributes, 1L))
    otel_lifecycle_export(adapter, transport, adapter$metricsEndpoint, body)
  }
  invisible(NULL)
}

otel_lifecycle_start = function(adapter, event) {
  key_info <- otel_lifecycle_key(event)
  trace_id <- ""
  parent_span_id <- ""
  tracestate_value <- NULL
  if (identical(event$kind, "run")) {
    incoming_tp <- event$traceparent %||% adapter$parentTraceparent
    incoming_ts <- event$tracestate %||% adapter$parentTracestate
    if (!is.null(incoming_tp)) {
      parsed <- correlation_validate_traceparent(incoming_tp)
      trace_id <- parsed$traceId
      parent_span_id <- parsed$spanId
      if (!is.null(incoming_ts)) {
        parsed_state <- correlation_validate_tracestate(incoming_ts)
        if (length(parsed_state) > 0L) {
          tracestate_value <- paste(vapply(parsed_state, function(item) {
            paste0(item$key, "=", item$value)
          }, character(1)), collapse = ",")
        }
      }
    } else {
      trace_id <- otel_lifecycle_new_trace_id(adapter, paste0("run:", event$run_id))
    }
  } else {
    parent <- otel_lifecycle_parent(adapter, key_info)
    if (!is.null(parent)) {
      trace_id <- parent$traceId
      parent_span_id <- parent$spanId
    } else {
      run_key <- paste0("k:run|", event$run_id, "||")
      if (!is.null(adapter$active[[run_key]])) {
        trace_id <- adapter$active[[run_key]]$traceId
      } else {
        trace_id <- otel_lifecycle_new_trace_id(
          adapter, paste0(event$kind, ":", event$run_id))
      }
    }
  }
  span_id <- otel_lifecycle_new_span_id(adapter, key_info$key)
  start_ns <- otel_lifecycle_nanos(adapter, event$at)
  span <- list(
    traceId = trace_id,
    spanId = span_id,
    name = otel_lifecycle_span_name(event$kind),
    kind = 1L,
    startTimeUnixNano = start_ns,
    attributes = otel_lifecycle_attributes(adapter, event)
  )
  if (nzchar(parent_span_id)) span$parentSpanId <- parent_span_id
  links <- otel_lifecycle_links(adapter, event)
  if (length(links) > 0L) span$links <- links
  adapter$active[[key_info$key]] <- list(
    traceId = trace_id, spanId = span_id,
    startNs = start_ns, startedAt = as.numeric(event$at),
    span = span, event = event, tracestate = tracestate_value
  )
  if (identical(event$kind, "run")) {
    adapter$lastTraceId <- trace_id
    adapter$lastSpanId <- span_id
    adapter$lastTracestate <- tracestate_value
  }
  invisible(NULL)
}

otel_lifecycle_end = function(adapter, event) {
  key_info <- otel_lifecycle_key(event)
  active <- adapter$active[[key_info$key]]
  if (is.null(active)) return(invisible(NULL))
  adapter$active[[key_info$key]] <- NULL
  span <- active$span
  end_ns <- otel_lifecycle_nanos(adapter, event$at)
  if (as.numeric(end_ns) < as.numeric(active$startNs)) end_ns <- active$startNs
  span$endTimeUnixNano <- end_ns
  attributes <- span$attributes
  attributes[[length(attributes) + 1L]] <-
    otel_attribute("praxo.outcome", event$outcome)
  if (!is.null(event$error)) {
    attributes[[length(attributes) + 1L]] <-
      otel_attribute("praxo.error.code", event$error$code)
    attributes[[length(attributes) + 1L]] <-
      otel_attribute("praxo.error.category", event$error$category)
    attributes[[length(attributes) + 1L]] <-
      otel_attribute("praxo.error.operation", event$error$operation)
  }
  span$attributes <- attributes
  status_code <- if (identical(event$outcome, "completed")) 1L
    else if (event$outcome %in% c("failed", "timeout", "cancelled")) 2L
    else 0L
  status_message <- ""
  if (status_code == 2L) {
    if (!is.null(event$error) && nzchar(event$error$code %||% "")) {
      status_message <- event$error$code
    } else if (identical(event$outcome, "cancelled")) {
      status_message <- "AGENT_CANCELLED"
    } else if (identical(event$outcome, "timeout")) {
      status_message <- "AGENT_DEADLINE_EXCEEDED"
    } else {
      status_message <- "EXECUTION_FAILED"
    }
  }
  span$status <- if (nzchar(status_message)) {
    list(code = status_code, message = status_message)
  } else list(code = status_code)
  body <- json_encode(otel_lifecycle_trace_payload(adapter, span))
  otel_lifecycle_export(adapter, adapter$transport, adapter$endpoint, body)
  otel_lifecycle_record_metrics(adapter, active, event)
  invisible(NULL)
}

otel_lifecycle_observe = function(adapter, event) {
  if (identical(event$phase, "start")) return(otel_lifecycle_start(adapter, event))
  if (identical(event$phase, "end")) return(otel_lifecycle_end(adapter, event))
  invisible(NULL)
}

otel_lifecycle_headers = function(adapter) {
  if (!nzchar(adapter$lastTraceId)) return(list())
  headers <- list(
    traceparent = correlation_format_traceparent(
      adapter$lastTraceId, adapter$lastSpanId, "01")
  )
  if (!is.null(adapter$lastTracestate) && nzchar(adapter$lastTracestate)) {
    parsed <- correlation_validate_tracestate(adapter$lastTracestate)
    if (length(parsed) > 0L) {
      headers$tracestate <- paste(vapply(parsed, function(item) {
        paste0(item$key, "=", item$value)
      }, character(1)), collapse = ",")
    }
  }
  headers
}

otel_lifecycle_inject = function(trace_id, span_id, flags = "01", tracestate = NULL) {
  correlation_encode_observation(trace_id, span_id, flags, tracestate)
}

otel_lifecycle_extract = function(headers) {
  correlation_decode_observation(headers)
}
