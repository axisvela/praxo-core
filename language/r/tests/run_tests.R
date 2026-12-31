args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
if (requireNamespace("praxocore", quietly = TRUE)) {
  library(praxocore)
} else {
  root <- normalizePath(file.path(test_dir, "..", "..", ".."))
  source(file.path(root, "language", "r", "R", "json.R"))
  source(file.path(root, "language", "r", "R", "toolcall.R"))
  source(file.path(root, "language", "r", "R", "jsonschema.R"))
  source(file.path(root, "language", "r", "R", "plugin.R"))
  source(file.path(root, "language", "r", "R", "execution.R"))
  source(file.path(root, "language", "r", "R", "core.R"))
  source(file.path(root, "language", "r", "R", "agent.R"))
  source(file.path(root, "language", "r", "R", "stream.R"))
  source(file.path(root, "language", "r", "R", "retriever.R"))
  source(file.path(root, "language", "r", "R", "delegation.R"))
  source(file.path(root, "language", "r", "R", "openaicompat.R"))
  source(file.path(root, "language", "r", "R", "anthropic.R"))
  source(file.path(root, "language", "r", "R", "gemini.R"))
  source(file.path(root, "language", "r", "R", "harmovela.R"))
  source(file.path(root, "language", "r", "R", "otel.R"))
  source(file.path(root, "language", "r", "R", "mcp.R"))
  source(file.path(root, "language", "r", "R", "kelivela.R"))
  for (file in c("config_parse.R", "config_schema.R", "config_legacy.R",
                 "config04.R", "delegation04.R", "delegation04_agent.R",
                 "correlation_core.R", "correlation_state.R",
                 "correlation_propagation.R", "correlation_mapping.R",
                 "lifecycle.R", "otel_lifecycle.R")) {
    source(file.path(root, "language", "r", "R", file))
  }
}
if (!exists("candidate_run", mode = "function")) {
  candidate_dir <- file.path(test_dir, "..", "R")
  if (file.exists(file.path(candidate_dir, "candidate.R"))) {
    source(file.path(candidate_dir, "candidate_errors.R"))
    source(file.path(candidate_dir, "candidate.R"))
  }
}
if (!exists("fake_mcp_response", mode = "function")) {
  source(file.path(test_dir, "helpers", "fake_mcp_server.R"))
}

for (file in c("core_loop_tests.R", "core_streaming_tests.R", "core_adapter_tests.R")) {
  source(file.path(test_dir, "helpers", file))
}
