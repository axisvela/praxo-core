.correlation_propagation_version = "0.5.0"
.correlation_propagation_kind = "praxo/correlation"
.correlation_mcp_meta_key = "praxo.correlation/0.5.0"
.correlation_traceparent_re = "^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$"
.correlation_tracestate_key_re = "^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$"
.correlation_tracestate_value_re = "^[\\x20-\\x2b\\x2d-\\x3c\\x3e-\\x7e]+$"
.correlation_envelope_keys = c(
  "kind", "version", "runId", "rootRunId", "sessionId",
  "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks"
)
.correlation_zero_hex = function(value) {
  nzchar(value) && grepl("^0+$", value, perl = TRUE)
}
correlation_validate_traceparent = function(value) {
  if (!is.character(value) || length(value) != 1L || is.na(value) ||
      nchar(value, type = "chars") > 55L) {
    .correlation_invalid("traceparent must be a string of at most 55 characters")
  }
  if (!.correlation_fullmatch(.correlation_traceparent_re, value)) {
    .correlation_invalid("traceparent must be strict lowercase version 00")
  }
  groups <- regmatches(value, regexec(.correlation_traceparent_re, value, perl = TRUE))[[1]]
  trace_id <- groups[2L]
  span_id <- groups[3L]
  flags <- groups[4L]
  if (.correlation_zero_hex(trace_id)) {
    .correlation_invalid("traceparent trace-id must not be all zero")
  }
  if (.correlation_zero_hex(span_id)) {
    .correlation_invalid("traceparent parent-id must not be all zero")
  }
  sampled <- bitwAnd(strtoi(flags, 16L), 1L) == 1L
  list(version = "00", traceId = trace_id, spanId = span_id,
       flags = flags, sampled = sampled)
}
correlation_format_traceparent = function(trace_id, span_id, flags = "01") {
  if (!is.character(trace_id) || length(trace_id) != 1L || is.na(trace_id) ||
      !.correlation_fullmatch("^[0-9a-f]{32}$", trace_id)) {
    .correlation_invalid("trace-id must be 32 lowercase hex characters")
  }
  if (.correlation_zero_hex(trace_id)) {
    .correlation_invalid("trace-id must not be all zero")
  }
  if (!is.character(span_id) || length(span_id) != 1L || is.na(span_id) ||
      !.correlation_fullmatch("^[0-9a-f]{16}$", span_id)) {
    .correlation_invalid("span-id must be 16 lowercase hex characters")
  }
  if (.correlation_zero_hex(span_id)) {
    .correlation_invalid("span-id must not be all zero")
  }
  if (!is.character(flags) || length(flags) != 1L || is.na(flags) ||
      !.correlation_fullmatch("^[0-9a-f]{2}$", flags)) {
    .correlation_invalid("trace flags must be 2 lowercase hex characters")
  }
  value <- paste0("00-", trace_id, "-", span_id, "-", flags)
  correlation_validate_traceparent(value)
  value
}
.correlation_split_csv = function(text) {
  parts <- strsplit(paste0(text, ",x"), ",", fixed = TRUE)[[1]]
  parts[-length(parts)]
}
correlation_validate_tracestate = function(value) {
  if (.correlation_is_null(value)) return(list())
  if (!is.character(value) || length(value) != 1L || is.na(value)) {
    .correlation_invalid("tracestate must be a string")
  }
  if (.correlation_has_control(value)) {
    .correlation_invalid("tracestate contains control characters")
  }
  if (nchar(enc2utf8(value), type = "bytes") > 512L) {
    .correlation_invalid("tracestate exceeds byte limit")
  }
  if (!nzchar(trimws(value))) {
    .correlation_invalid("tracestate must not be empty when present")
  }
  members <- .correlation_split_csv(value)
  if (length(members) > 32L) {
    .correlation_invalid("tracestate exceeds member limit")
  }
  seen <- character()
  parsed <- list()
  for (member in members) {
    text <- trimws(member)
    if (!grepl("=", text, fixed = TRUE)) {
      .correlation_invalid("tracestate member missing '='")
    }
    index <- regexpr("=", text, fixed = TRUE)[1L]
    key <- substr(text, 1L, index - 1L)
    val <- substr(text, index + 1L, nchar(text, type = "chars"))
    if (!.correlation_fullmatch(.correlation_tracestate_key_re, key)) {
      .correlation_invalid("tracestate key invalid")
    }
    if (key %in% seen) .correlation_invalid("duplicate tracestate key")
    if (!nzchar(val) ||
        !.correlation_fullmatch(.correlation_tracestate_value_re, val) ||
        startsWith(val, " ") || endsWith(val, " ")) {
      .correlation_invalid("tracestate value invalid")
    }
    seen <- c(seen, key)
    parsed[[length(parsed) + 1L]] <- list(key = key, value = val)
  }
  parsed
}
.correlation_format_tracestate = function(parsed) {
  paste(vapply(parsed, function(item) paste0(item$key, "=", item$value), character(1)),
        collapse = ",")
}
correlation_encode_observation = function(trace_id = NULL, span_id = NULL,
                                          flags = "01", tracestate = NULL,
                                          traceparent = NULL) {
  if (.correlation_is_null(trace_id)) trace_id <- NULL
  if (.correlation_is_null(span_id)) span_id <- NULL
  if (.correlation_is_null(tracestate)) tracestate <- NULL
  if (.correlation_is_null(traceparent)) traceparent <- NULL
  if (!is.null(traceparent)) {
    parsed <- correlation_validate_traceparent(traceparent)
    if (!is.null(trace_id) || !is.null(span_id)) {
      .correlation_invalid("provide traceparent or trace_id/span_id, not both")
    }
    trace_id <- parsed$traceId
    span_id <- parsed$spanId
    flags <- parsed$flags
  }
  traceparent_value <- correlation_format_traceparent(trace_id, span_id, flags)
  headers <- list(traceparent = traceparent_value)
  if (!is.null(tracestate)) {
    parsed_state <- correlation_validate_tracestate(tracestate)
    if (length(parsed_state) > 0L) {
      headers$tracestate <- .correlation_format_tracestate(parsed_state)
    }
  }
  headers
}
correlation_decode_observation = function(headers) {
  if (!.correlation_is_object(headers)) .correlation_invalid("headers must be an object")
  lowered <- list()
  for (key in names(headers)) {
    value <- headers[[key]]
    if (!is.character(value) || length(value) != 1L || is.na(value)) {
      .correlation_invalid("header names and values must be strings")
    }
    if (.correlation_has_control(value)) {
      .correlation_invalid("header value contains control characters")
    }
    lowered <- .correlation_put(lowered, tolower(key), value)
  }
  if (!.correlation_has(lowered, "traceparent")) {
    .correlation_invalid("traceparent header is required")
  }
  parsed <- correlation_validate_traceparent(lowered[["traceparent"]])
  raw_state <- .correlation_get(lowered, "tracestate", NULL)
  parsed_state <- if (is.null(raw_state)) list() else correlation_validate_tracestate(raw_state)
  normalized <- if (length(parsed_state) > 0L) .correlation_format_tracestate(parsed_state) else NULL
  list(traceId = parsed$traceId, spanId = parsed$spanId, flags = parsed$flags,
       sampled = parsed$sampled, tracestate = normalized)
}
correlation_encode_envelope = function(snapshot) {
  validated <- correlation_validate(snapshot)
  if (!.correlation_has(validated, "runId") || !.correlation_has(validated, "rootRunId")) {
    .correlation_invalid("propagated snapshot requires runId and rootRunId")
  }
  envelope <- list(
    kind = .correlation_propagation_kind,
    version = .correlation_propagation_version,
    runId = validated[["runId"]],
    rootRunId = validated[["rootRunId"]]
  )
  if (.correlation_has(validated, "sessionId")) {
    envelope$sessionId <- validated[["sessionId"]]
  }
  for (key in c("correlationRef", "sessionRef", "processRef", "checkpointRef")) {
    if (.correlation_has(validated, key)) {
      envelope <- .correlation_put(envelope, key,
                                   correlation_project_ref(validated[[key]]))
    }
  }
  if (.correlation_has(validated, "domainRefs")) {
    if (length(validated[["domainRefs"]]) > 8L) {
      .correlation_invalid("domainRefs exceeds propagation limit")
    }
    envelope$domainRefs <- lapply(validated[["domainRefs"]], correlation_project_ref)
  }
  if (.correlation_has(validated, "causalLinks")) {
    if (length(validated[["causalLinks"]]) > 8L) {
      .correlation_invalid("causalLinks exceeds propagation limit")
    }
    envelope$causalLinks <- lapply(validated[["causalLinks"]], function(link) {
      list(type = link$type, target = correlation_project_ref(link$target))
    })
  }
  if (.correlation_byte_len(envelope) > 4096L) {
    .correlation_invalid("envelope exceeds byte budget")
  }
  envelope
}
correlation_decode_envelope = function(value) {
  if (!.correlation_is_object(value)) .correlation_invalid("envelope must be an object")
  if (length(setdiff(names(value), .correlation_envelope_keys)) > 0L) {
    .correlation_invalid("envelope contains unknown fields")
  }
  kind <- .correlation_get(value, "kind")
  version <- .correlation_get(value, "version")
  if (!is.character(kind) || length(kind) != 1L || is.na(kind) ||
      !is.character(version) || length(version) != 1L || is.na(version) ||
      !identical(kind, .correlation_propagation_kind) ||
      !identical(version, .correlation_propagation_version)) {
    .correlation_invalid("envelope kind or version mismatch")
  }
  if (.correlation_byte_len(value) > 4096L) {
    .correlation_invalid("envelope exceeds byte budget")
  }
  snapshot <- list()
  for (key in c("runId", "rootRunId", "sessionId")) {
    if (.correlation_has(value, key)) {
      snapshot <- .correlation_put(snapshot, key, value[[key]])
    }
  }
  if (!.correlation_has(snapshot, "runId") || !.correlation_has(snapshot, "rootRunId")) {
    .correlation_invalid("envelope requires runId and rootRunId")
  }
  for (key in c("correlationRef", "sessionRef", "processRef", "checkpointRef")) {
    if (.correlation_has(value, key)) {
      snapshot <- .correlation_put(snapshot, key, value[[key]])
    }
  }
  limits <- list(domainRefs = 8L, causalLinks = 8L)
  for (key in names(limits)) {
    if (.correlation_has(value, key)) {
      raw <- value[[key]]
      if (!.correlation_is_array(raw) || length(raw) > limits[[key]]) {
        .correlation_invalid(paste0("envelope ", key, " exceeds propagation limit"))
      }
      snapshot <- .correlation_put(snapshot, key, .correlation_copy(raw))
    }
  }
  validated <- correlation_validate(snapshot, TRUE)
  for (key in c("correlationRef", "sessionRef", "processRef", "checkpointRef")) {
    if (.correlation_has(validated, key)) validated[[key]]$verified <- FALSE
  }
  if (.correlation_has(validated, "domainRefs")) {
    refs <- validated[["domainRefs"]]
    for (index in seq_along(refs)) refs[[index]]$verified <- FALSE
    validated$domainRefs <- refs
  }
  if (.correlation_has(validated, "causalLinks")) {
    links <- validated[["causalLinks"]]
    for (index in seq_along(links)) {
      links[[index]]$target$verified <- FALSE
    }
    validated$causalLinks <- links
  }
  validated
}
correlation_encode_worker = function(snapshot) {
  envelope <- correlation_encode_envelope(snapshot)
  encoded <- .correlation_canonical(envelope)
  if (.correlation_byte_len(encoded) > 4096L) {
    .correlation_invalid("worker envelope exceeds byte budget")
  }
  encoded
}
correlation_decode_worker = function(payload) {
  if (!is.character(payload) || length(payload) != 1L || is.na(payload)) {
    .correlation_invalid("worker payload must be a JSON string")
  }
  if (.correlation_byte_len(payload) > 4096L) {
    .correlation_invalid("worker envelope exceeds byte budget")
  }
  data <- tryCatch(json_parse(payload), error = function(error) {
    .correlation_invalid("worker payload is not valid JSON")
  })
  correlation_decode_envelope(data)
}
correlation_encode_mcp_meta = function(snapshot) {
  result <- list()
  result[[.correlation_mcp_meta_key]] <- correlation_encode_envelope(snapshot)
  result
}
correlation_decode_mcp_meta = function(meta) {
  if (!.correlation_is_object(meta)) .correlation_invalid("MCP _meta must be an object")
  if (!(.correlation_mcp_meta_key %in% names(meta))) {
    .correlation_invalid("MCP _meta missing correlation entry")
  }
  correlation_decode_envelope(meta[[.correlation_mcp_meta_key]])
}
correlation_adopt_context = function(incoming, local_run_id, session_id = NULL,
                                     host_scope_ref = NULL) {
  inc <- correlation_validate(incoming, TRUE)
  if (!.correlation_has(inc, "runId")) {
    .correlation_invalid("propagated context has no runId")
  }
  run_id <- .correlation_validate_id(local_run_id)
  if (identical(run_id, inc[["runId"]])) {
    .correlation_invalid("adopted runId must differ from propagated runId")
  }
  if (.correlation_is_null(session_id)) session_id <- NULL
  if (.correlation_is_null(host_scope_ref)) host_scope_ref <- NULL
  result <- list(runId = run_id, rootRunId = run_id)
  if (!is.null(session_id)) {
    result <- .correlation_put(result, "sessionId", session_id)
  } else if (.correlation_has(inc, "sessionId")) {
    result <- .correlation_put(result, "sessionId", inc[["sessionId"]])
  }
  for (key in c("correlationRef", "sessionRef", "processRef", "checkpointRef")) {
    if (.correlation_has(inc, key)) {
      ref <- correlation_project_ref(inc[[key]])
      ref$verified <- FALSE
      result <- .correlation_put(result, key, ref)
    }
  }
  if (!is.null(host_scope_ref)) {
    result$scopeRef <- correlation_validate_ref(host_scope_ref, "scope", FALSE)
  }
  if (.correlation_has(inc, "domainRefs")) {
    refs <- list()
    incoming_refs <- inc[["domainRefs"]]
    count <- min(length(incoming_refs), 8L)
    if (count > 0L) {
      for (index in seq_len(count)) {
        ref <- correlation_project_ref(incoming_refs[[index]])
        ref$verified <- FALSE
        refs[[length(refs) + 1L]] <- ref
      }
    }
    result <- .correlation_put(result, "domainRefs", refs)
  }
  links <- list()
  for (link in .correlation_get(inc, "causalLinks", list())) {
    target <- correlation_project_ref(link$target)
    target$verified <- FALSE
    links[[length(links) + 1L]] <- list(type = link$type, target = target)
  }
  new_link <- list(
    type = "links-run",
    target = list(source = "praxo-core", type = "run",
                  id = inc[["runId"]], verified = FALSE)
  )
  duplicate <- any(vapply(links, function(item) {
    identical(.correlation_link_key(item), .correlation_link_key(new_link))
  }, logical(1)))
  if (!duplicate) links[[length(links) + 1L]] <- new_link
  if (length(links) > 0L) {
    if (length(links) > 16L) {
      .correlation_invalid("adopted causalLinks exceed snapshot limit")
    }
    result$causalLinks <- links
  }
  correlation_validate(result)
}
correlation_adopt_worker_context = function(payload, local_run_id, session_id = NULL,
                                            host_scope_ref = NULL) {
  correlation_adopt_context(correlation_decode_worker(payload), local_run_id,
                            session_id, host_scope_ref)
}
correlation_adopt_mcp_context = function(meta, local_run_id, session_id = NULL,
                                         host_scope_ref = NULL) {
  correlation_adopt_context(correlation_decode_mcp_meta(meta), local_run_id,
                            session_id, host_scope_ref)
}
