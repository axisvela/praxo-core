.praxo_deadline_state <- new.env(parent = emptyenv())
.praxo_deadline_state$active <- FALSE
.praxo_deadline_state$owned <- FALSE
.praxo_deadline_state$deadline_at <- NA_real_

.praxo_correlation_state <- new.env(parent = emptyenv())
.praxo_correlation_state$current <- NULL
.praxo_run_identity <- new.env(parent = emptyenv())
.praxo_run_identity$sequence <- 0L

current_correlation <- function() .praxo_correlation_state$current

.praxo_correlation_enter <- function(run_id, session_id) {
  parent <- current_correlation()
  previous <- parent
  if (is.null(parent)) {
    correlation <- list(
      runId = run_id,
      rootRunId = run_id,
      parentRunId = "",
      sessionId = session_id
    )
  } else {
    root <- parent$rootRunId %||% ""
    if (!nzchar(root)) root <- run_id
    correlation <- list(
      runId = run_id,
      rootRunId = root,
      parentRunId = parent$runId %||% "",
      sessionId = session_id
    )
  }
  .praxo_correlation_state$current <- correlation
  previous
}

.praxo_correlation_leave <- function(previous) {
  .praxo_correlation_state$current <- previous
  invisible(NULL)
}

.praxo_new_run_id <- function() {
  .praxo_run_identity$sequence <- .praxo_run_identity$sequence + 1L
  paste0("run-", Sys.getpid(), "-", format(Sys.time(), "%s%OS6"), "-",
         .praxo_run_identity$sequence)
}

execution_now <- function() as.numeric(Sys.time())

deadline_enter <- function(timeout) {
  now <- execution_now()
  previous <- list(
    active = .praxo_deadline_state$active,
    owned = .praxo_deadline_state$owned,
    deadline_at = .praxo_deadline_state$deadline_at
  )
  candidate <- now + timeout
  if (isTRUE(previous$active) && !is.na(previous$deadline_at) &&
      previous$deadline_at < candidate) {
    candidate <- previous$deadline_at
  }
  .praxo_deadline_state$active <- TRUE
  .praxo_deadline_state$owned <- TRUE
  .praxo_deadline_state$deadline_at <- candidate
  previous
}

deadline_leave <- function(previous) {
  if (is.null(previous) || !is.list(previous)) {
    .praxo_deadline_state$active <- FALSE
    .praxo_deadline_state$owned <- FALSE
    .praxo_deadline_state$deadline_at <- NA_real_
    return(invisible(NULL))
  }
  .praxo_deadline_state$active <- isTRUE(previous$active)
  .praxo_deadline_state$owned <- isTRUE(previous$owned)
  .praxo_deadline_state$deadline_at <- if (is.null(previous$deadline_at)) {
    NA_real_
  } else {
    previous$deadline_at
  }
  invisible(NULL)
}

deadline_active <- function() isTRUE(.praxo_deadline_state$active)

deadline_current <- function() {
  if (!deadline_active()) return(NULL)
  .praxo_deadline_state$deadline_at
}

deadline_remaining <- function() {
  if (!deadline_active()) return(NULL)
  max(0, .praxo_deadline_state$deadline_at - execution_now())
}

deadline_expired <- function() {
  deadline_active() && execution_now() >= .praxo_deadline_state$deadline_at
}

deadline_owned <- function() {
  deadline_active() && isTRUE(.praxo_deadline_state$owned)
}

execution_states <- c("succeeded", "failed", "cancelled")
execution_effect_certainty_values <- c("committed", "no-effect", "unknown")

.outcome_field <- function(record, camel, snake) {
  value <- record[[camel]]
  if (is.null(value)) value <- record[[snake]]
  value
}

outcome_record_validate <- function(record) {
  if (!is.list(record)) {
    stop("execution: outcome record must be a list", call. = FALSE)
  }
  run_id <- .outcome_field(record, "runId", "run_id")
  if (!(is.character(run_id) && length(run_id) == 1L && !is.na(run_id) &&
        nzchar(trimws(run_id)))) {
    stop("execution: outcome run id required", call. = FALSE)
  }
  state <- record$state
  if (!(is.character(state) && length(state) == 1L && !is.na(state) &&
        state %in% execution_states)) {
    stop("execution: invalid state", call. = FALSE)
  }
  reason <- record$reason
  if (!(is.character(reason) && length(reason) == 1L && !is.na(reason) &&
        nzchar(trimws(reason)))) {
    stop("execution: reason code required", call. = FALSE)
  }
  certainty <- .outcome_field(record, "effectCertainty", "effect_certainty")
  if (!(is.character(certainty) && length(certainty) == 1L && !is.na(certainty) &&
        certainty %in% execution_effect_certainty_values)) {
    stop("execution: invalid effect certainty", call. = FALSE)
  }
  retry <- .outcome_field(record, "retryAuthorized", "retry_authorized")
  if (!(is.logical(retry) && length(retry) == 1L && !is.na(retry))) {
    stop("execution: retry_authorized must be boolean", call. = FALSE)
  }
  if (isTRUE(retry) && identical(certainty, "unknown")) {
    stop("execution: retry requires known effect certainty", call. = FALSE)
  }
  invisible(TRUE)
}

outcome_record <- function(run_id, session_id, state, reason,
                           effect_certainty = "unknown",
                           retry_authorized = FALSE) {
  record <- list(
    run_id = run_id,
    session_id = session_id,
    state = state,
    reason = reason,
    effect_certainty = effect_certainty,
    retry_authorized = retry_authorized,
    runId = run_id,
    sessionId = session_id,
    effectCertainty = effect_certainty,
    retryAuthorized = retry_authorized
  )
  outcome_record_validate(record)
  record
}

memory_outcome_ledger <- function() {
  state <- new.env(parent = emptyenv())
  state$records <- list()
  state$order <- character()
  state$record_outcome <- function(record) {
    outcome_record_validate(record)
    key <- .outcome_field(record, "runId", "run_id")
    if (!(key %in% state$order)) state$order <- c(state$order, key)
    records <- state$records
    records[[key]] <- record
    state$records <- records
    invisible(NULL)
  }
  state$load_outcome <- function(run_id) {
    state$records[[run_id]]
  }
  state$all_records <- function() {
    lapply(state$order, function(id) state$records[[id]])
  }
  class(state) <- c("praxo_memory_outcome_ledger", "praxo_outcome_ledger",
                    "environment")
  state
}

outcome_ledger_record <- function(ledger, record) {
  if (is.function(ledger)) {
    ledger(record)
    return(invisible(NULL))
  }
  if (is.environment(ledger) || is.list(ledger)) {
    recorder <- ledger$record_outcome
    if (is.function(recorder)) {
      recorder(record)
      return(invisible(NULL))
    }
  }
  stop("agent: outcome ledger must provide record_outcome", call. = FALSE)
}

.outcome_condition_code <- function(error) {
  if (inherits(error, "praxo_error") && is.character(error$code) &&
      length(error$code) == 1L) {
    return(error$code)
  }
  ""
}

secondary_errors <- function(error) {
  if (is.null(error)) return(list())
  value <- NULL
  if (is.list(error)) value <- error$secondary_errors
  if (is.null(value)) value <- attr(error, "secondary_errors", exact = TRUE)
  if (is.null(value)) return(list())
  if (is.list(value)) value else list(value)
}

attach_secondary <- function(primary, secondary) {
  if (is.null(primary) || is.null(secondary) || identical(primary, secondary)) {
    return(primary)
  }
  existing <- secondary_errors(primary)
  duplicate <- any(vapply(existing, function(item) {
    identical(item, secondary) ||
      (identical(.outcome_condition_code(item), .outcome_condition_code(secondary)) &&
       identical(tryCatch(conditionMessage(item), error = function(e) ""),
                 tryCatch(conditionMessage(secondary), error = function(e) "")))
  }, logical(1)))
  if (!duplicate) {
    existing[[length(existing) + 1L]] <- secondary
    if (is.list(primary)) {
      primary$secondary_errors <- existing
    }
    attr(primary, "secondary_errors") <- existing
  }
  primary
}
