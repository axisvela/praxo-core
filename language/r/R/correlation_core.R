correlation_supported_contract = "0.5.0"
correlation_profile_name = "execution-correlation"
correlation_invalid_code = "AGENT_CORRELATION_INVALID"
correlation_conflict_code = "AGENT_CORRELATION_CONFLICT"

.correlation_source_re = "^[a-z0-9][a-z0-9._-]{0,63}$"
.correlation_ref_type_re = "^[a-z][a-zA-Z0-9]{0,63}$"
.correlation_id_re = "^[A-Za-z0-9._:-]{1,128}$"
.correlation_uuid_re = "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
.correlation_ref_types = c(
  "scope", "correlation", "session", "process", "checkpoint", "run", "event",
  "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
  "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
  "operation", "twin", "assertion", "snapshot", "sandbox", "external"
)
.correlation_causal_edges = list(
  "triggered-by" = c("event", "operation", "process"),
  "retry-of" = c("run", "operation"),
  "resume-of" = c("run", "checkpoint"),
  "compensates" = c("effect", "operation"),
  "authorized-by" = "policyDecision",
  "approved-by" = "approval",
  "human-decided-by" = "humanDecision",
  "evaluated-by" = "policyEvaluation",
  "observes" = c("effect", "receipt", "assertion"),
  "links-run" = "run"
)
.correlation_snapshot_fields = c(
  "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
  "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks"
)
.correlation_string_fields = c(
  "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"
)
.correlation_ref_fields = list(
  scopeRef = "scope",
  correlationRef = "correlation",
  sessionRef = "session",
  processRef = "process",
  checkpointRef = "checkpoint"
)
.correlation_host_fields = list(
  scopeRef = "scope",
  correlationRef = "correlation",
  sessionRef = "session",
  processRef = "process"
)
.correlation_world_kinds = c(
  "observed", "reported", "derived", "inferred", "predicted", "simulated"
)
.correlation_basis_statuses = c("ready", "stale", "unknown", "conflicted")
.correlation_real_basis = c("observed", "reported", "derived")

.correlation_invalid = function(detail = "") {
  praxo_error(correlation_invalid_code, detail)
}
.correlation_conflict = function(detail = "") {
  praxo_error(correlation_conflict_code, detail)
}
.correlation_has = function(x, key) {
  is.list(x) && !is_json_null(x) && !is.null(names(x)) && key %in% names(x)
}
.correlation_get = function(x, key, default = NULL) {
  if (.correlation_has(x, key)) x[[key]] else default
}
.correlation_put = function(x, key, value) {
  x[key] <- list(value)
  x
}
.correlation_is_object = function(x) {
  is.list(x) && !is_json_null(x) && !is.null(names(x))
}
.correlation_is_array = function(x) {
  is.list(x) && !is_json_null(x) && is.null(names(x))
}
.correlation_is_null = function(x) {
  is.null(x) || is_json_null(x)
}
.correlation_has_control = function(value) {
  if (!is.character(value) || length(value) != 1L || is.na(value)) return(FALSE)
  codes <- utf8ToInt(enc2utf8(value))
  any(codes < 32L | codes == 127L)
}
.correlation_fullmatch = function(pattern, value) {
  if (!is.character(value) || length(value) != 1L || is.na(value)) return(FALSE)
  match <- regexpr(pattern, value, perl = TRUE)
  match == 1L && attr(match, "match.length") == nchar(value, type = "chars")
}
.correlation_copy = function(value) {
  if (is_json_null(value)) return(value)
  if (is.list(value)) {
    out <- lapply(value, .correlation_copy)
    if (!is.null(names(value))) names(out) <- names(value)
    return(out)
  }
  value
}
.correlation_canonical = function(value) {
  if (is.null(value) || is_json_null(value)) return("null")
  if (!is.list(value)) return(json_encode(value))
  if (!is.null(names(value))) {
    keys <- sort(names(value))
    parts <- vapply(keys, function(key) {
      paste0(json_encode(key), ":", .correlation_canonical(value[[key]]))
    }, character(1))
    return(paste0("{", paste0(parts, collapse = ","), "}"))
  }
  parts <- vapply(value, .correlation_canonical, character(1))
  paste0("[", paste0(parts, collapse = ","), "]")
}
.correlation_byte_len = function(value) {
  text <- if (is.character(value) && length(value) == 1L) value else .correlation_canonical(value)
  nchar(enc2utf8(text), type = "bytes")
}
.correlation_ref_key = function(ref) {
  version <- if (.correlation_has(ref, "version")) ref[["version"]] else ""
  paste(ref$source, ref$type, ref$id, version, sep = "\u001f")
}
.correlation_link_key = function(link) {
  paste(link$type, .correlation_ref_key(link$target), sep = "\u001f")
}
.correlation_validate_id = function(value) {
  if (!is.character(value) || length(value) != 1L || is.na(value)) {
    .correlation_invalid("id must be a non-empty trimmed string")
  }
  if (!nzchar(value) || !identical(value, trimws(value))) {
    .correlation_invalid("id must be a non-empty trimmed string")
  }
  if (nchar(value, type = "chars") > 128L || .correlation_has_control(value)) {
    .correlation_invalid("id exceeds length or contains control characters")
  }
  if (!.correlation_fullmatch(.correlation_id_re, value)) {
    .correlation_invalid("id format rejected")
  }
  value
}
.correlation_validate_session_id = function(value) {
  if (!is.character(value) || length(value) != 1L || is.na(value)) {
    .correlation_invalid("sessionId invalid")
  }
  if (!nzchar(value) || nchar(value, type = "chars") > 128L ||
      !identical(value, trimws(value)) || .correlation_has_control(value)) {
    .correlation_invalid("sessionId invalid")
  }
  value
}
correlation_project_ref = function(ref) {
  result <- list(source = ref$source, type = ref$type, id = ref$id)
  if (.correlation_has(ref, "version")) result$version <- ref$version
  result
}
correlation_validate_ref = function(value, expected_types = NULL, untrusted = FALSE) {
  if (!.correlation_is_object(value)) .correlation_invalid("ref must be an object")
  allowed <- c("source", "type", "id", "version", "verified")
  if (length(setdiff(names(value), allowed)) > 0L) {
    .correlation_invalid("ref contains unknown fields")
  }
  source <- .correlation_get(value, "source")
  rtype <- .correlation_get(value, "type")
  rid <- .correlation_get(value, "id")
  if (!is.character(source) || length(source) != 1L || is.na(source) ||
      !.correlation_fullmatch(.correlation_source_re, source)) {
    .correlation_invalid("ref source invalid")
  }
  if (!is.character(rtype) || length(rtype) != 1L || is.na(rtype) ||
      !(rtype %in% .correlation_ref_types) ||
      !.correlation_fullmatch(.correlation_ref_type_re, rtype)) {
    .correlation_invalid("ref type not in frozen enum")
  }
  if (!is.null(expected_types) && !(rtype %in% expected_types)) {
    .correlation_invalid("ref type not allowed for this field or edge")
  }
  if (!is.character(rid) || length(rid) != 1L || is.na(rid) || !nzchar(rid) ||
      !identical(rid, trimws(rid)) || nchar(rid, type = "chars") > 256L ||
      .correlation_has_control(rid)) {
    .correlation_invalid("ref id invalid")
  }
  result <- list(source = source, type = rtype, id = rid)
  if (.correlation_has(value, "version")) {
    version <- value[["version"]]
    if (!is.character(version) || length(version) != 1L || is.na(version) ||
        !nzchar(version) || nchar(version, type = "chars") > 64L ||
        .correlation_has_control(version)) {
      .correlation_invalid("ref version invalid")
    }
    result$version <- version
  }
  verified <- if (.correlation_has(value, "verified")) value[["verified"]] else FALSE
  if (!is.logical(verified) || length(verified) != 1L || is.na(verified)) {
    .correlation_invalid("ref verified must be a boolean")
  }
  result$verified <- if (isTRUE(untrusted)) FALSE else verified
  result
}
correlation_validate_link = function(value, untrusted = FALSE) {
  if (!.correlation_is_object(value)) {
    .correlation_invalid("causal link must have exactly type and target")
  }
  if (length(names(value)) != 2L || !all(names(value) %in% c("type", "target")) ||
      !all(c("type", "target") %in% names(value))) {
    .correlation_invalid("causal link must have exactly type and target")
  }
  ltype <- value[["type"]]
  if (!is.character(ltype) || length(ltype) != 1L || is.na(ltype) ||
      !(ltype %in% names(.correlation_causal_edges))) {
    .correlation_invalid("causal edge type not in frozen enum")
  }
  target <- correlation_validate_ref(
    value[["target"]], .correlation_causal_edges[[ltype]], isTRUE(untrusted)
  )
  list(type = ltype, target = target)
}
correlation_validate = function(value, untrusted = FALSE) {
  if (!.correlation_is_object(value)) .correlation_invalid("snapshot must be an object")
  if (length(setdiff(names(value), .correlation_snapshot_fields)) > 0L) {
    .correlation_invalid("snapshot contains unknown fields")
  }
  result <- list()
  for (key in .correlation_string_fields) {
    if (.correlation_has(value, key)) {
      item <- value[[key]]
      validated <- if (identical(key, "sessionId")) {
        .correlation_validate_session_id(item)
      } else {
        .correlation_validate_id(item)
      }
      result <- .correlation_put(result, key, validated)
    }
  }
  if (.correlation_has(result, "runId") && .correlation_has(result, "parentRunId") &&
      identical(result[["runId"]], result[["parentRunId"]])) {
    .correlation_invalid("run cannot be its own parent")
  }
  for (key in names(.correlation_ref_fields)) {
    if (.correlation_has(value, key)) {
      raw <- value[[key]]
      if (.correlation_is_null(raw)) {
        .correlation_invalid(paste0(key, " must be omitted when absent, not null"))
      }
      result <- .correlation_put(result, key, correlation_validate_ref(
        raw, .correlation_ref_fields[[key]], isTRUE(untrusted)
      ))
    }
  }
  if (.correlation_has(value, "domainRefs")) {
    raw <- value[["domainRefs"]]
    if (!.correlation_is_array(raw) || length(raw) > 32L) {
      .correlation_invalid("domainRefs exceeds limit")
    }
    merged <- list()
    order <- character()
    for (item in raw) {
      ref <- correlation_validate_ref(item, NULL, isTRUE(untrusted))
      key <- .correlation_ref_key(ref)
      if (!(key %in% order)) {
        order <- c(order, key)
        merged[key] <- list(ref)
      }
    }
    if (length(order) > 0L) {
      result <- .correlation_put(result, "domainRefs", unname(merged[order]))
    }
  }
  if (.correlation_has(value, "causalLinks")) {
    raw <- value[["causalLinks"]]
    if (!.correlation_is_array(raw) || length(raw) > 16L) {
      .correlation_invalid("causalLinks exceeds limit")
    }
    merged <- list()
    order <- character()
    for (item in raw) {
      link <- correlation_validate_link(item, isTRUE(untrusted))
      key <- .correlation_link_key(link)
      if (!(key %in% order)) {
        order <- c(order, key)
        merged[key] <- list(link)
      }
    }
    if (length(order) > 0L) {
      result <- .correlation_put(result, "causalLinks", unname(merged[order]))
    }
  }
  if (.correlation_byte_len(result) > 4096L) {
    .correlation_invalid("snapshot exceeds byte budget")
  }
  .correlation_copy(result)
}
correlation_validate_untrusted = function(value) {
  correlation_validate(value, TRUE)
}
.correlation_copy_valid = function(value) {
  .correlation_copy(correlation_validate(value))
}
