args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- sub("^--file=", "", script_arg[1])
test_dir <- dirname(normalizePath(script))
pkg_dir <- normalizePath(file.path(test_dir, ".."))
lib <- tempfile("praxocore-lib-")
dir.create(lib)
on.exit(unlink(lib, recursive = TRUE), add = TRUE)

has_source <- file.exists(file.path(pkg_dir, "DESCRIPTION"))
if (has_source) {
  install <- system2(
    file.path(R.home("bin"), "R"),
    c("CMD", "INSTALL", "--no-multiarch", "--no-docs", "--no-byte-compile",
      "-l", shQuote(lib), shQuote(pkg_dir)),
    stdout = TRUE, stderr = TRUE
  )
  install_status <- attr(install, "status")
  if (!is.null(install_status) && install_status != 0L) {
    cat(install, sep = "\n")
    stop("R CMD INSTALL failed")
  }
}

consumer <- tempfile(fileext = ".R")
writeLines(c(
  "lib <- commandArgs(trailingOnly = TRUE)[1L]",
  ".libPaths(c(lib, .libPaths()))",
  "suppressPackageStartupMessages(library(praxocore))",
  "stopifnot(requireNamespace(\"praxocore\", quietly = TRUE))",
  "installed <- normalizePath(find.package(\"praxocore\"))",
  "cat(\"installed:\", installed, \"\\n\")",
  "allow <- candidate_options(",
  "  function(request) response(message(roles$assistant, \"ok\")),",
  "  policy = function(action) list(allowed = TRUE, reason = \"ok\"),",
  "  scope = character()",
  ")",
  "result <- candidate_run(allow, \"go\")",
  "stopifnot(identical(result$output, \"ok\"))",
  "deny <- candidate_options(",
  "  function(request) response(message(roles$assistant, \"unexpected\")),",
  "  policy = function(action) list(allowed = FALSE, reason = \"denied\"),",
  "  scope = character()",
  ")",
  "error <- tryCatch({ candidate_run(deny, \"go\"); NULL },",
  "                  error = function(caught) caught)",
  "stopifnot(inherits(error, \"praxo_candidate_error\"))",
  "stopifnot(identical(error$code, \"AGENT_POLICY_DENIED\"))",
  "cat(\"R packaged consumer allow and deny passed\\n\")"
), consumer)

output <- system2(
  file.path(R.home("bin"), "R"),
  c("--vanilla", "--slave", "-f", shQuote(consumer), "--args", shQuote(lib)),
  stdout = TRUE, stderr = TRUE
)
output_status <- attr(output, "status")
cat(output, sep = "\n")
if (!is.null(output_status) && output_status != 0L) {
  stop("packaged consumer failed")
}
cat("R packaged consumer passed\n")
