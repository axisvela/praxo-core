file_args <- grep("^--file=", commandArgs(FALSE), value = TRUE)
suite_dir <- if (length(file_args)) {
  dirname(normalizePath(sub("^--file=", "", file_args[[1]]), winslash = "/"))
} else {
  normalizePath(getwd(), winslash = "/")
}
fixture_root <- Sys.getenv("PRAXO_SPEC_ROOT", unset = "")
if (nzchar(fixture_root)) {
  if (!file.exists(file.path(fixture_root, "contract-0.4.0", "governance.json"))) {
    stop("SPEC 0.4.0 fixtures not found at PRAXO_SPEC_ROOT", call. = FALSE)
  }
  fixture_root <- normalizePath(fixture_root, winslash = "/")
} else {
  candidates <- c(file.path(suite_dir, "..", "..", "spec"),
                  file.path(suite_dir, "..", "..", "..", "spec"))
  matches <- candidates[file.exists(file.path(candidates, "contract-0.4.0", "governance.json"))]
  if (!length(matches)) {
    cat("SPEC 0.4.0 test skipped: repository spec fixtures not available in installed package\n")
    quit(save = "no", status = 0)
  }
  fixture_root <- normalizePath(matches[[1]], winslash = "/")
}
src_dir <- file.path(suite_dir, "..", "R")
src_files <- if (dir.exists(src_dir)) list.files(src_dir, "\\.R$", full.names = TRUE) else character(0)
if (identical(Sys.getenv("PRAXO_INSTALLED_ONLY"), "1")) {
  library(praxocore, lib.loc = Sys.getenv("PRAXO_LIBRARY"))
  expected_library <- normalizePath(Sys.getenv("PRAXO_LIBRARY"), winslash = "/")
  stopifnot(startsWith(normalizePath(find.package("praxocore"), winslash = "/"),
                      paste0(expected_library, "/")))
} else if (length(src_files) > 0) {
  for (file in src_files) source(file)
} else {
  library(praxocore)
}
read_data <- function(path) rawToChar(readBin(path, "raw", n = file.info(path)$size))
fixture <- function(name) json_parse(read_data(file.path(fixture_root, "contract-0.4.0", name)))
capture_error <- function(expr) tryCatch({ force(expr); NULL }, error = function(error) error)
check <- function(condition, label) if (!isTRUE(condition)) stop(label, call. = FALSE)
equal <- function(left, right, label) check(json_equals(left, right), label)
allow <- function(action) list(allowed = TRUE)
deny_tool <- function(action) list(allowed = action$kind != "tool.invoke", reason = "denied")
stopifnot(identical(spec_version(), "0.5.0"), identical(sdk_version(), "0.28.1"))
for (file in c("spec04_governance.R", "spec04_config.R", "spec04_delegation.R",
               "spec04_lifecycle.R")) source(file.path(suite_dir, "spec04", file))
cat("SPEC04: governance 11 common; seam skipped 1 unsupported Go hook;",
    "config manifest 40; config cases 8; delegation traces 17\n")
