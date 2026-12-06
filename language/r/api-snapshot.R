args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- sub("^--file=", "", script_arg[1])
script_dir <- dirname(script)
root <- normalizePath(file.path(script_dir, "..", ".."))

candidate_mode <- "--candidate" %in% commandArgs(trailingOnly = TRUE)
if (candidate_mode) {
  source(file.path(script_dir, "R", "candidate.R"))
  version <- candidate_version
  spec <- candidate_target_spec_version
  header <- paste0("# PRAXO-CORE R Candidate API ", version)
  spec_header <- paste0("# TARGET_SPEC_VERSION ", spec)
} else {
  version <- sub("^Version:\\s*", "",
                 grep("^Version:", readLines(file.path(script_dir, "DESCRIPTION")), value = TRUE)[1])
  source(file.path(script_dir, "conformance", "contract.R"))
  spec <- praxo_contract_version
  header <- paste0("# PRAXO-CORE R API ", version)
  spec_header <- paste0("# SPEC_VERSION ", spec)
}

files <- sort(list.files(file.path(script_dir, "R"), pattern = "\\.R$", full.names = TRUE))
candidate_files <- grepl("^candidate(_|\\.)", basename(files))
files <- if (candidate_mode) files[candidate_files] else files[!candidate_files]
symbols <- character()
for (file in files) {
  lines <- readLines(file, warn = FALSE, encoding = "UTF-8")
  matches <- regmatches(
    lines,
    regexec("^([A-Za-z_.][A-Za-z0-9_.]*)\\s*<-", lines)
  )
  for (match in matches) {
    if (length(match) == 2L) symbols <- c(symbols, match[2L])
  }
}
symbols <- sort(unique(symbols))

content <- paste(
  c(
    header,
    spec_header,
    "",
    symbols,
    ""
  ),
  collapse = "\n"
)

normalize <- function(text) gsub("\r\n", "\n", text, fixed = TRUE)
check <- "--check" %in% commandArgs(trailingOnly = TRUE)
target <- file.path(script_dir, "api", if (candidate_mode) paste0("candidate-", version, ".txt") else paste0(version, ".txt"))

if (check) {
  if (!file.exists(target)) {
    cat("missing snapshot: ", target, "\n", file = stderr())
    quit(status = 1)
  }
  if (!identical(normalize(readChar(target, file.info(target)$size, useBytes = TRUE)), normalize(content))) {
    cat("snapshot is stale: ", target, "\n", file = stderr())
    quit(status = 1)
  }
  cat("snapshot is current: ", target, "\n")
} else {
  dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
  writeChar(content, target, eos = NULL)
  cat("wrote ", target, "\n")
}
