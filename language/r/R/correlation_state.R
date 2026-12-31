correlation_start_run = function(parent = NULL, run_id, session_id = NULL, host = NULL) {
  run_text <- .correlation_validate_id(run_id)
  if (.correlation_is_null(parent)) parent <- NULL
  if (.correlation_is_null(session_id)) session_id <- NULL
  if (.correlation_is_null(host)) host <- NULL
  host_data <- if (is.null(host)) list() else host
  if (is.list(host_data) && !is_json_null(host_data) && length(host_data) == 0L) {
    host_data <- list()
  } else if (!.correlation_is_object(host_data)) {
    .correlation_invalid("host context must be an object")
  }
  if (length(setdiff(names(host_data), names(.correlation_host_fields))) > 0L) {
    .correlation_invalid("host context contains non-host keys")
  }
  host_refs <- list()
  for (key in names(host_data)) {
    host_refs[[key]] <- correlation_validate_ref(
      host_data[[key]], .correlation_host_fields[[key]], FALSE
    )
  }
  if (is.null(parent)) {
    result <- list(runId = run_text, rootRunId = run_text)
    if (!is.null(session_id)) result <- .correlation_put(result, "sessionId", session_id)
  } else {
    p <- .correlation_copy_valid(parent)
    if (!.correlation_has(p, "runId")) .correlation_invalid("parent run has no runId")
    if (identical(p[["runId"]], run_text)) {
      .correlation_invalid("spawn runId must differ from parent runId")
    }
    root <- .correlation_get(p, "rootRunId", NULL)
    if (is.null(root) || identical(root, "")) root <- p[["runId"]]
    result <- list(runId = run_text, rootRunId = root, parentRunId = p[["runId"]])
    for (key in c("scopeRef", "correlationRef", "processRef", "sessionRef")) {
      if (.correlation_has(p, key)) {
        result <- .correlation_put(result, key, .correlation_copy(p[[key]]))
      }
    }
    if (is.null(session_id) && .correlation_has(p, "sessionId")) {
      result <- .correlation_put(result, "sessionId", p[["sessionId"]])
    }
    if (!is.null(session_id)) {
      result <- .correlation_put(result, "sessionId", session_id)
    }
  }
  for (key in names(host_refs)) {
    result <- .correlation_put(result, key, host_refs[[key]])
  }
  correlation_validate(result)
}
correlation_start_action = function(snapshot, action_id) {
  result <- .correlation_copy_valid(snapshot)
  result$actionId <- .correlation_validate_id(action_id)
  result$attemptId <- NULL
  correlation_validate(result)
}
correlation_start_attempt = function(snapshot, attempt_id) {
  result <- .correlation_copy_valid(snapshot)
  if (!.correlation_has(result, "actionId")) .correlation_invalid("attempt requires actionId")
  attempt_text <- .correlation_validate_id(attempt_id)
  if (.correlation_has(result, "attemptId") &&
      identical(result[["attemptId"]], attempt_text)) {
    .correlation_invalid("attemptId must be fresh per dispatch")
  }
  result$attemptId <- attempt_text
  correlation_validate(result)
}
correlation_authorize_retry = function(data) {
  if (!.correlation_is_object(data)) .correlation_invalid("retry input must be an object")
  certainty <- .correlation_get(data, "effectCertainty")
  if (!is.character(certainty) || length(certainty) != 1L || is.na(certainty) ||
      !(certainty %in% c("not-started", "proven-no-effect", "committed", "unknown"))) {
    .correlation_invalid("unknown effectCertainty")
  }
  for (key in c("idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent")) {
    if (.correlation_has(data, key)) {
      item <- data[[key]]
      if (!is.logical(item) || length(item) != 1L || is.na(item)) {
        .correlation_invalid(paste0(key, " must be boolean"))
      }
    }
  }
  idempotent <- isTRUE(.correlation_get(data, "idempotent", FALSE))
  has_key <- isTRUE(.correlation_get(data, "hasIdempotencyKey", FALSE))
  reconciled <- isTRUE(.correlation_get(data, "reconciled", FALSE))
  absent <- isTRUE(.correlation_get(data, "effectConfirmedAbsent", FALSE))
  if (certainty == "committed") {
    return(list(allowRetry = FALSE, reason = "committed-effect"))
  }
  if (certainty %in% c("not-started", "proven-no-effect")) {
    return(list(allowRetry = TRUE, reason = "no-effect-evidence"))
  }
  if (reconciled && absent) {
    return(list(allowRetry = TRUE, reason = "reconciled-absent"))
  }
  if (idempotent && has_key) {
    return(list(allowRetry = TRUE, reason = "idempotency-key"))
  }
  list(allowRetry = FALSE, reason = "unknown-effect-no-idempotency")
}
correlation_resume_run = function(previous, new_run_id, checkpoint_ref = NULL,
                                  relation = "resume-of", host_scope_ref = NULL) {
  p <- .correlation_copy_valid(previous)
  if (!.correlation_has(p, "runId")) .correlation_invalid("previous run has no runId")
  new_text <- .correlation_validate_id(new_run_id)
  if (identical(new_text, p[["runId"]])) {
    .correlation_invalid("resume must mint a new runId")
  }
  if (!is.character(relation) || length(relation) != 1L || is.na(relation) ||
      !(relation %in% c("resume-of", "retry-of"))) {
    .correlation_invalid("resume relation must be resume-of or retry-of")
  }
  if (.correlation_is_null(checkpoint_ref)) checkpoint_ref <- NULL
  if (.correlation_is_null(host_scope_ref)) host_scope_ref <- NULL
  result <- list(runId = new_text, rootRunId = new_text)
  links <- list(list(
    type = relation,
    target = list(source = "praxo-core", type = "run", id = p[["runId"]], verified = TRUE)
  ))
  if (!is.null(checkpoint_ref)) {
    cref <- correlation_validate_ref(checkpoint_ref, "checkpoint", FALSE)
    result$checkpointRef <- cref
    links[[length(links) + 1L]] <- list(type = relation, target = cref)
  }
  result$causalLinks <- links
  for (key in c("sessionId", "correlationRef", "processRef")) {
    if (.correlation_has(p, key)) {
      result <- .correlation_put(result, key, .correlation_copy(p[[key]]))
    }
  }
  if (!is.null(host_scope_ref)) {
    result$scopeRef <- correlation_validate_ref(host_scope_ref, "scope", FALSE)
  }
  correlation_validate(result)
}
correlation_add_causal_link = function(snapshot, link, untrusted = FALSE) {
  result <- .correlation_copy_valid(snapshot)
  item <- correlation_validate_link(link, isTRUE(untrusted))
  links <- if (.correlation_has(result, "causalLinks")) result[["causalLinks"]] else list()
  key <- .correlation_link_key(item)
  if (length(links) > 0L) {
    for (existing in links) {
      if (identical(.correlation_link_key(existing), key)) {
        return(correlation_validate(result))
      }
    }
  }
  if (length(links) >= 16L) .correlation_invalid("causalLinks limit reached")
  result$causalLinks <- c(links, list(item))
  correlation_validate(result)
}
correlation_add_domain_ref = function(snapshot, ref, untrusted = FALSE) {
  result <- .correlation_copy_valid(snapshot)
  item <- correlation_validate_ref(ref, NULL, isTRUE(untrusted))
  refs <- if (.correlation_has(result, "domainRefs")) result[["domainRefs"]] else list()
  key <- .correlation_ref_key(item)
  if (length(refs) > 0L) {
    for (index in seq_along(refs)) {
      existing <- refs[[index]]
      if (identical(.correlation_ref_key(existing), key)) {
        existing$verified <- isTRUE(existing$verified) && isTRUE(item$verified)
        refs[[index]] <- existing
        result$domainRefs <- refs
        return(correlation_validate(result))
      }
    }
  }
  if (length(refs) >= 32L) .correlation_invalid("domainRefs limit reached")
  result$domainRefs <- c(refs, list(item))
  correlation_validate(result)
}
.correlation_merge_ref_pair = function(a, b) {
  merged <- .correlation_copy(b)
  merged$verified <- isTRUE(a$verified) && isTRUE(b$verified)
  merged
}
correlation_resolve_context = function(explicit = NULL, ambient = NULL,
                                       untrusted_explicit = FALSE) {
  if (.correlation_is_null(explicit)) explicit <- NULL
  if (.correlation_is_null(ambient)) ambient <- NULL
  if (is.null(explicit) && is.null(ambient)) .correlation_invalid("no context provided")
  a <- if (is.null(ambient)) NULL else .correlation_copy_valid(ambient)
  e <- if (is.null(explicit)) NULL else {
    correlation_validate(explicit, isTRUE(untrusted_explicit))
  }
  if (is.null(e)) return(.correlation_copy(a))
  if (is.null(a)) return(.correlation_copy(e))
  for (key in c("runId", "rootRunId", "sessionId", "parentRunId")) {
    if (.correlation_has(a, key) && .correlation_has(e, key) &&
        !identical(a[[key]], e[[key]])) {
      .correlation_conflict(paste0("explicit and ambient disagree on ", key))
    }
  }
  ref_fields <- names(.correlation_ref_fields)
  for (key in ref_fields) {
    if (.correlation_has(a, key) && .correlation_has(e, key) &&
        !identical(.correlation_ref_key(a[[key]]), .correlation_ref_key(e[[key]]))) {
      .correlation_conflict(paste0("explicit and ambient disagree on ", key))
    }
  }
  merged <- .correlation_copy(a)
  for (key in c("runId", "rootRunId", "sessionId", "parentRunId")) {
    if (!.correlation_has(merged, key) && .correlation_has(e, key)) {
      merged <- .correlation_put(merged, key, e[[key]])
    }
  }
  for (key in c("actionId", "attemptId")) {
    if (.correlation_has(e, key)) {
      merged <- .correlation_put(merged, key, e[[key]])
    } else if (.correlation_has(a, key)) {
      merged <- .correlation_put(merged, key, a[[key]])
    }
  }
  for (key in ref_fields) {
    if (.correlation_has(a, key) && .correlation_has(e, key)) {
      merged <- .correlation_put(merged, key, .correlation_merge_ref_pair(
        a[[key]], e[[key]]
      ))
    } else if (.correlation_has(e, key)) {
      merged <- .correlation_put(merged, key, .correlation_copy(e[[key]]))
    }
  }
  domain_keys <- list()
  domain_order <- character()
  for (ref in .correlation_get(a, "domainRefs", list())) {
    key <- .correlation_ref_key(ref)
    if (!(key %in% domain_order)) domain_order <- c(domain_order, key)
    domain_keys[[key]] <- .correlation_copy(ref)
  }
  for (ref in .correlation_get(e, "domainRefs", list())) {
    key <- .correlation_ref_key(ref)
    if (key %in% domain_order) {
      existing <- domain_keys[[key]]
      existing$verified <- isTRUE(existing$verified) || isTRUE(ref$verified)
      domain_keys[[key]] <- existing
    } else {
      domain_order <- c(domain_order, key)
      domain_keys[[key]] <- .correlation_copy(ref)
    }
  }
  if (length(domain_order) > 0L) {
    merged$domainRefs <- unname(lapply(domain_order, function(key) domain_keys[[key]]))
  }
  links <- list()
  link_order <- character()
  combined <- c(.correlation_get(a, "causalLinks", list()),
                .correlation_get(e, "causalLinks", list()))
  for (link in combined) {
    key <- .correlation_link_key(link)
    if (!(key %in% link_order)) link_order <- c(link_order, key)
    links[[key]] <- .correlation_copy(link)
  }
  if (length(link_order) > 0L) {
    merged$causalLinks <- unname(lapply(link_order, function(key) links[[key]]))
  }
  correlation_validate(merged)
}
correlation_project = function(snapshot, include_scope_ref = FALSE,
                               include_domain_refs = FALSE) {
  snap <- .correlation_copy_valid(snapshot)
  result <- list(specVersion = correlation_supported_contract)
  for (key in .correlation_string_fields) {
    if (.correlation_has(snap, key)) result <- .correlation_put(result, key, snap[[key]])
  }
  for (key in c("correlationRef", "sessionRef", "processRef", "checkpointRef")) {
    if (.correlation_has(snap, key)) {
      result <- .correlation_put(result, key, correlation_project_ref(snap[[key]]))
    }
  }
  if (isTRUE(include_scope_ref) && .correlation_has(snap, "scopeRef")) {
    result$scopeRef <- correlation_project_ref(snap[["scopeRef"]])
  }
  if (isTRUE(include_domain_refs) && .correlation_has(snap, "domainRefs")) {
    result$domainRefs <- lapply(snap[["domainRefs"]], correlation_project_ref)
  }
  if (.correlation_has(snap, "causalLinks")) {
    result$causalLinks <- lapply(snap[["causalLinks"]], function(link) {
      list(type = link$type, target = correlation_project_ref(link$target))
    })
  }
  result
}
correlation_new_id = function() {
  bytes <- vapply(seq_len(16L), function(index) {
    value <- floor(stats::runif(1L, 0, 16)) * 16 + floor(stats::runif(1L, 0, 16))
    if (index == 7L) value <- bitwOr(bitwAnd(value, 0x0f), 0x40)
    if (index == 9L) value <- bitwOr(bitwAnd(value, 0x3f), 0x80)
    sprintf("%02x", as.integer(value))
  }, character(1))
  paste0(paste(bytes[1:4], collapse = ""), "-",
         paste(bytes[5:6], collapse = ""), "-",
         paste(bytes[7:8], collapse = ""), "-",
         paste(bytes[9:10], collapse = ""), "-",
         paste(bytes[11:16], collapse = ""))
}
