deny_all <- function(action) list(allowed = FALSE, reason = "deny all")
deny_model_calls <- 0L
deny_model <- function(request) {
  deny_model_calls <<- deny_model_calls + 1L
  response(message(roles$assistant, "done"))
}
denied <- tryCatch(
  agent_run(deny_model, "go", policy = deny_all, require_policy = TRUE),
  error = function(error) error
)
stopifnot(inherits(denied, "praxo_error"), identical(denied$code, "AGENT_POLICY_DENIED"))
stopifnot(deny_model_calls == 0L)

for (bad in c("truX", "falsX", "nulX", "\"unterminated", "\"\\q\"", "01", "[1,]")) {
  parsed <- tryCatch(json_parse(bad), error = function(error) error)
  stopifnot(inherits(parsed, "error"))
}
stopifnot(identical(json_parse('"ok"'), "ok"))
stopifnot(identical(json_parse("true"), TRUE))
stopifnot(json_equals(json_parse("[1,2]"), json_parse("[1,2]")))
stopifnot(!json_equals(json_parse("[1]"), json_parse("[2]")))
stopifnot(!json_equals(json_parse("[1]"), json_parse('{"0":1}')))
stopifnot(!json_equals(TRUE, 1))

stopifnot(path_within("/tmp/allowed", "/tmp/allowed/secret"))
stopifnot(!path_within("/tmp/allowed", "/tmp/allowed-sibling/secret"))
case_sensitive <- .Platform$OS.type != "windows" &&
  !identical(tryCatch(Sys.info()[["sysname"]], error = function(error) ""), "Darwin")
if (case_sensitive) {
  stopifnot(!path_within("/tmp/allowed", "/tmp/ALLOWED/secret"))
} else {
  stopifnot(path_within("/tmp/allowed", "/tmp/ALLOWED/secret"))
}

curl_timeout_args <- function(adapter) {
  if (exists(".curl_timeout_args", mode = "function")) {
    return(.curl_timeout_args(adapter))
  }
  getFromNamespace(".curl_timeout_args", "praxocore")(adapter)
}
stopifnot(identical(
  curl_timeout_args(openai_compatible("https://example.com", "model", timeout = 30)),
  c("--max-time", "30", "--connect-timeout", "10")
))
stopifnot(identical(
  curl_timeout_args(openai_compatible("https://example.com", "model", timeout = 0)),
  character()
))
