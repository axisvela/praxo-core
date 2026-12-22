args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 1L || !nzchar(args[[1L]])) {
  quit(save = "no", status = 0L)
}
base_url <- sub("/+$", "", args[[1L]])

args_all <- commandArgs(trailingOnly = FALSE)
script_arg <- args_all[grep("^--file=", args_all)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1L]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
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

expect_code <- function(expr, code, status = NULL) {
  error <- tryCatch({ force(expr); NULL }, error = function(caught) caught)
  stopifnot(inherits(error, "praxo_error"), identical(error$code, code))
  if (!is.null(status)) {
    stopifnot(grepl(status, conditionMessage(error), fixed = TRUE))
  }
  invisible(error)
}

request_value <- request(messages = list(message(roles$user, "hi")))
success_base <- paste0(base_url, "/success")
redirect_base <- paste0(base_url, "/redirect")
stall_base <- paste0(base_url, "/stall")

openai_success <- openai_compatible(success_base, "test-model",
                                    api_key = "key", timeout = 2)
stopifnot(identical(
  openai_compatible_generate(openai_success, request_value)$message$content,
  "ok"
))
openai_deltas <- character()
openai_stream <- openai_compatible_streaming_model(openai_success)(
  request_value,
  function(delta) openai_deltas <<- c(openai_deltas, delta)
)
stopifnot(identical(openai_stream$message$content, "ok"))
stopifnot(identical(openai_deltas, c("o", "k")))

openai_redirect <- openai_compatible(redirect_base, "test-model",
                                     api_key = "key", timeout = 2)
expect_code(openai_compatible_generate(openai_redirect, request_value),
            "PROVIDER_HTTP", "302")
expect_code(openai_compatible_streaming_model(openai_redirect)(request_value),
            "PROVIDER_HTTP", "302")

openai_stall <- openai_compatible(stall_base, "test-model",
                                  api_key = "key", timeout = 0.3)
expect_code(openai_compatible_generate(openai_stall, request_value),
            "PROVIDER_HTTP")
expect_code(openai_compatible_streaming_model(openai_stall)(request_value),
            "PROVIDER_HTTP")

anthropic_success <- anthropic(success_base, "claude-test",
                               api_key = "key", timeout = 2)
stopifnot(identical(
  anthropic_generate(anthropic_success, request_value)$message$content,
  "ok"
))
anthropic_deltas <- character()
anthropic_stream <- anthropic_streaming_model(anthropic_success)(
  request_value,
  function(delta) anthropic_deltas <<- c(anthropic_deltas, delta)
)
stopifnot(identical(anthropic_stream$message$content, "ok"))
stopifnot(identical(anthropic_deltas, c("o", "k")))

anthropic_redirect <- anthropic(redirect_base, "claude-test",
                                api_key = "key", timeout = 2)
expect_code(anthropic_generate(anthropic_redirect, request_value),
            "PROVIDER_HTTP", "302")
expect_code(anthropic_streaming_model(anthropic_redirect)(request_value),
            "PROVIDER_HTTP", "302")

anthropic_stall <- anthropic(stall_base, "claude-test",
                             api_key = "key", timeout = 0.3)
expect_code(anthropic_generate(anthropic_stall, request_value),
            "PROVIDER_HTTP")
expect_code(anthropic_streaming_model(anthropic_stall)(request_value),
            "PROVIDER_HTTP")

gemini_success <- gemini(success_base, "gemini-test",
                         api_key = "key", timeout = 2)
stopifnot(identical(
  gemini_generate(gemini_success, request_value)$message$content,
  "ok"
))
gemini_deltas <- character()
gemini_stream <- gemini_streaming_model(gemini_success)(
  request_value,
  function(delta) gemini_deltas <<- c(gemini_deltas, delta)
)
stopifnot(identical(gemini_stream$message$content, "ok"))
stopifnot(identical(gemini_deltas, c("o", "k")))

gemini_redirect <- gemini(redirect_base, "gemini-test",
                          api_key = "key", timeout = 2)
expect_code(gemini_generate(gemini_redirect, request_value),
            "PROVIDER_HTTP", "302")
expect_code(gemini_streaming_model(gemini_redirect)(request_value),
            "PROVIDER_HTTP", "302")

gemini_stall <- gemini(stall_base, "gemini-test",
                       api_key = "key", timeout = 0.3)
expect_code(gemini_generate(gemini_stall, request_value), "PROVIDER_HTTP")
expect_code(gemini_streaming_model(gemini_stall)(request_value),
            "PROVIDER_HTTP")

event <- list(type = "tool.call", sessionId = "s1", runId = "run-1",
              data = list(name = "echo"))

harmovela_success <- harmovela_sink(success_base, timeout = 2)
stopifnot(is.null(harmovela_success$emit(event)))
expect_code(harmovela_sink(redirect_base, timeout = 2)$emit(event),
            "HARMOVELA_HTTP", "302")
expect_code(harmovela_sink(stall_base, timeout = 0.3)$emit(event),
            "HARMOVELA_HTTP")

otel_success <- otel_sink(paste0(success_base, "/v1/traces"), timeout = 2)
stopifnot(is.null(otel_success$emit(event)))
otel_metrics_success <- otel_metrics(paste0(success_base, "/v1/metrics"),
                                     timeout = 2)
stopifnot(is.null(otel_metrics_success$record_failure(list(
  code = "AGENT_MAX_STEPS", category = "resource",
  operation = "run.execute"
))))
expect_code(
  otel_sink(paste0(redirect_base, "/v1/traces"), timeout = 2)$emit(event),
  "OTEL_HTTP", "302"
)
expect_code(
  otel_metrics(paste0(redirect_base, "/v1/metrics"), timeout = 2)$record_failure(list(
    code = "AGENT_MAX_STEPS", category = "resource",
    operation = "run.execute"
  )),
  "OTEL_HTTP", "302"
)
expect_code(
  otel_sink(paste0(stall_base, "/v1/traces"), timeout = 0.3)$emit(event),
  "OTEL_HTTP"
)
expect_code(
  otel_metrics(paste0(stall_base, "/v1/metrics"), timeout = 0.3)$record_failure(list(
    code = "AGENT_MAX_STEPS", category = "resource",
    operation = "run.execute"
  )),
  "OTEL_HTTP"
)

kelivela_success <- kelivela_config(
  success_base, "token", "template", "1",
  transport = kelivela_curl_transport,
  idempotency_key = function() "key"
)
stopifnot(is.list(kelivela_request(kelivela_success, "GET", "/info",
                                   key = "key")))
kelivela_redirect <- kelivela_config(
  redirect_base, "token", "template", "1",
  transport = kelivela_curl_transport,
  idempotency_key = function() "key"
)
expect_code(kelivela_request(kelivela_redirect, "GET", "/info"),
            "KELIVELA_HTTP", "302")

cat("R default HTTP loopback driver passed\n")
