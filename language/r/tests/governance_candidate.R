args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
root <- normalizePath(file.path(test_dir, "..", "..", ".."))
if (requireNamespace("praxocore", quietly = TRUE)) {
  library(praxocore)
} else {
  for (name in c("json.R", "toolcall.R", "jsonschema.R", "plugin.R", "execution.R", "core.R",
                 "retriever.R", "delegation.R", "openaicompat.R", "anthropic.R",
                 "gemini.R", "harmovela.R", "otel.R", "mcp.R", "kelivela.R")) {
    source(file.path(root, "language", "r", "R", name))
  }
}

fixture_path <- file.path(root, "spec", "testdata", "governance-candidate.json")
if (!file.exists(fixture_path)) {
  fixture_path <- system.file("testdata", "governance-candidate.json", package = "praxocore")
}
if (!nzchar(fixture_path) || !file.exists(fixture_path)) {
  cat("governance-candidate fixture unavailable; skipping\n")
  quit(save = "no", status = 0)
}
fixture <- json_parse(paste(readLines(fixture_path, warn = FALSE), collapse = "\n"))
vectors <- fixture$vectors
stopifnot(length(vectors) > 0L)

supported_seams <- character()
seam_reason <- function(seam) {
  if (identical(seam, "on-tool-call")) {
    return("r has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization")
  }
  NULL
}

seams <- fixture$seams %||% list()
required <- unique(unlist(lapply(vectors, function(vector) {
  if (is.null(vector$requiresSeam)) character() else vector$requiresSeam
})))
for (seam in required) {
  stopifnot(seam %in% names(seams))
  if (!(seam %in% supported_seams)) {
    stopifnot(!is.null(seam_reason(seam)))
  }
}

run_vector <- function(vector) {
  id <- vector$id
  invoked <- new.env(parent = emptyenv())
  invoked$items <- list()
  tools <- lapply(vector$tools, function(name) {
    force(name)
    list(
      name = name,
      description = name,
      invoke = function(arguments) {
        invoked$items <- c(invoked$items, list(arguments))
        arguments
      }
    )
  })

  steps <- vector$script
  step_index <- 0L
  model <- function(request) {
    step_index <<- step_index + 1L
    step <- steps[[step_index]]
    calls <- lapply(step$toolCalls %||% list(), function(call) {
      tool_call(call$id %||% "", call$name, call$arguments %||% list())
    })
    response(message(roles$assistant, step$content %||% "", tool_calls = calls))
  }

  policy_spec <- vector$policy %||% list()
  allow_argument <- policy_spec$allowArgument
  allow_values <- unlist(policy_spec$allowValues %||% list(), use.names = FALSE)
  deny_tools <- unlist(policy_spec$denyTools %||% list(), use.names = FALSE)
  policy <- function(action) {
    if (identical(action$kind, "model.generate")) {
      return(list(allowed = TRUE, reason = "ok"))
    }
    if (!identical(action$kind, "tool.invoke")) {
      return(list(allowed = FALSE, reason = "unsupported action"))
    }
    if (action$toolName %in% deny_tools) {
      return(list(allowed = FALSE, reason = "candidate deny"))
    }
    if (!is.null(allow_argument)) {
      value <- (action$arguments %||% list())[[allow_argument]]
      if (!is.null(value) && value %in% allow_values) {
        return(list(allowed = TRUE, reason = "ok"))
      }
      return(list(allowed = FALSE, reason = "candidate value denied"))
    }
    list(allowed = TRUE, reason = "ok")
  }

  middleware <- list()
  patch <- vector$beforeToolPatch
  if (!is.null(patch)) {
    middleware <- list(list(before_tool = function(call) {
      for (key in names(patch)) {
        call$arguments[[key]] <- patch[[key]]
      }
      call
    }))
  }

  sink_events <- list()
  events <- list(emit = function(event) {
    sink_events[[length(sink_events) + 1L]] <<- event
  })

  interrupt_action <- vector$interrupt
  on_decision <- NULL
  interrupt_arguments <- vector$interruptArguments
  if (!is.null(interrupt_action)) {
    on_decision <- function(request) {
      if (identical(interrupt_action, "approve")) {
        return(interrupt_decision(interrupt_approve))
      }
      if (identical(interrupt_action, "edit")) {
        return(interrupt_decision(interrupt_edit,
                                 arguments = interrupt_arguments %||% list()))
      }
      if (identical(interrupt_action, "reject")) {
        return(interrupt_decision(interrupt_reject, reason = "candidate reject"))
      }
      if (identical(interrupt_action, "respond")) {
        return(interrupt_decision(interrupt_respond, response = "human answer"))
      }
      stop("unknown interrupt")
    }
  }
  interrupt_on <- character()
  if (!is.null(interrupt_action)) {
    interrupt_on <- vector$interruptTool %||% vector$tools[[1L]]
  }

  result <- NULL
  error <- tryCatch({
    result <- agent_run(
      model, "go", tools = tools, policy = policy, middleware = middleware,
      events = events, max_steps = vector$maxSteps %||% 8L,
      interrupt_on = interrupt_on, on_interrupt_decision = on_decision
    )
    NULL
  }, error = function(caught) caught)

  expect <- vector$expect
  if (isTRUE(expect$error)) {
    stopifnot(!is.null(error))
    if (!is.null(expect$errorContains)) {
      stopifnot(grepl(expect$errorContains, conditionMessage(error), fixed = TRUE))
    }
  } else {
    stopifnot(is.null(error))
  }
  if (!is.null(expect$output)) {
    stopifnot(!is.null(result) && identical(result$output, expect$output))
  }
  stopifnot(length(invoked$items) == (expect$toolInvocations %||% 0L))
  if (!is.null(expect$events)) {
    actual <- vapply(sink_events, function(event) event$type, character(1))
    stopifnot(identical(actual, unlist(expect$events, use.names = FALSE)))
  }
}

passed <- 0L
for (vector in vectors) {
  seam <- vector$requiresSeam
  if (!is.null(seam) && !(seam %in% supported_seams)) {
    next
  }
  run_vector(vector)
  passed <- passed + 1L
}
cat(sprintf("r governance candidate ok (%d, skipped %d)\n",
            passed, length(vectors) - passed))
