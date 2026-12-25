script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
suite_dir <- dirname(normalizePath(script, winslash = "/"))
fixture_root <- Sys.getenv("PRAXO_SPEC_ROOT", unset = "")
if (!nzchar(fixture_root)) fixture_root <- file.path(suite_dir, "..", "..", "..", "spec")
if (identical(Sys.getenv("PRAXO_INSTALLED_ONLY"), "1")) {
  library(praxocore, lib.loc = Sys.getenv("PRAXO_LIBRARY"))
  expected_library <- normalizePath(Sys.getenv("PRAXO_LIBRARY"), winslash = "/")
  stopifnot(startsWith(normalizePath(find.package("praxocore"), winslash = "/"),
                      paste0(expected_library, "/")))
} else {
  for (file in list.files(file.path(suite_dir, "..", "R"), "\\.R$", full.names = TRUE)) source(file)
}
read_data <- function(path) rawToChar(readBin(path, "raw", n = file.info(path)$size))
fixture <- function(name) json_parse(read_data(file.path(fixture_root, "contract-0.4.0", name)))
capture_error <- function(expr) tryCatch({ force(expr); NULL }, error = function(error) error)
check <- function(condition, label) if (!isTRUE(condition)) stop(label, call. = FALSE)
equal <- function(left, right, label) check(json_equals(left, right), label)
allow <- function(action) list(allowed = TRUE)
deny_tool <- function(action) list(allowed = action$kind != "tool.invoke", reason = "denied")
stopifnot(identical(spec_version(), "0.4.0"), identical(sdk_version(), "0.26.0"))
for (file in c("spec04_governance.R", "spec04_config.R", "spec04_delegation.R",
               "spec04_lifecycle.R")) source(file.path(suite_dir, file))
cat("SPEC04: governance 11 common; seam skipped 1 unsupported Go hook;",
    "config manifest 40; config cases 8; delegation traces 17\n")
