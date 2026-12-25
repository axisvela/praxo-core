args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- sub("^--file=", "", script_arg[1])
root <- normalizePath(file.path(dirname(script), "..", "..", ".."))

source(file.path(root, "language", "r", "R", "json.R"))
source(file.path(root, "language", "r", "R", "toolcall.R"))
source(file.path(root, "language", "r", "R", "jsonschema.R"))
source(file.path(root, "language", "r", "R", "plugin.R"))
source(file.path(root, "language", "r", "R", "execution.R"))
source(file.path(root, "language", "r", "R", "core.R"))
source(file.path(root, "language", "r", "R", "agent.R"))
source(file.path(root, "language", "r", "R", "stream.R"))
source(file.path(root, "language", "r", "conformance", "core.R"))
source(file.path(root, "language", "r", "conformance", "contract.R"))

read_text <- function(path) {
  paste(readLines(path, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
}

check <- function(condition, message) {
  if (!isTRUE(condition)) stop(message, call. = FALSE)
}

run_toolcall <- function(input, expect) {
  operation <- json_string(input, "operation", "")
  content <- json_string(input, "content", "")
  if (identical(operation, "strip")) {
    got <- toolcall_strip(content)
    check(identical(got, json_string(expect, "text", "")), paste0("strip: got ", got))
    return(invisible(NULL))
  }
  call <- toolcall_parse(content)
  if (isTRUE(json_bool(expect, "nil", FALSE))) {
    check(is.null(call), "expected nil")
    return(invisible(NULL))
  }
  check(!is.null(call), "expected a tool call")
  check(identical(call$name, json_string(expect, "name", "")), paste0("name: got ", call$name))
  expected <- json_get(expect, "input", list())
  check(json_equals(call$input, expected), "input mismatch")
}

run_jsonschema <- function(input, expect) {
  errors <- schema_validate(json_get(input, "schema", list()), json_get(input, "data", NULL))
  paths <- sort(vapply(errors, function(error) error$path, character(1)))
  expected <- sort(unlist(json_array(expect, "errorPaths"), use.names = FALSE))
  if (length(expected) == 0L) expected <- character()
  check(identical(length(errors) == 0L, isTRUE(json_bool(expect, "valid", FALSE))), "valid mismatch")
  check(identical(paths, expected), paste0("errorPaths: got ", paste(paths, collapse = ", ")))
}

run_plugin <- function(input, expect) {
  raw <- json_string(input, "raw", NULL)
  if (is.null(raw)) raw <- json_encode(json_get(input, "manifest", list()))
  manifest <- tryCatch(plugin_parse_manifest(raw), error = function(e) NULL)
  check(identical(!is.null(manifest), isTRUE(json_bool(expect, "valid", FALSE))), "valid mismatch")
  if (is.null(manifest)) return(invisible(NULL))
  id <- json_string(expect, "id", NULL)
  if (!is.null(id)) check(identical(manifest$id, id), paste0("id: got ", manifest$id))
  kind <- json_string(expect, "kind", NULL)
  if (!is.null(kind)) check(identical(manifest$kind, kind), paste0("kind: got ", manifest$kind))
}

run_vector <- function(group, vector) {
  input <- json_get(vector, "input", list())
  expect <- json_get(vector, "expect", list())
  if (group == "toolcall") run_toolcall(input, expect)
  if (group == "jsonschema") run_jsonschema(input, expect)
  if (group == "plugin") run_plugin(input, expect)
  if (group == "memory") run_memory(input, expect)
  if (group == "event") run_event(input, expect)
  if (group == "stream") run_stream(expect)
  if (group == "checkpoint") run_checkpoint(input, expect)
  if (group == "policy") run_policy(input, expect)
  if (group == "context") run_context(input, expect)
  if (group == "middleware") run_middleware(input, expect)
  if (group == "agent-loop") run_agent_loop(input, expect)
}

praxo_required_groups <- c(
  "agent-loop", "checkpoint", "context", "event", "jsonschema", "memory",
  "middleware", "plugin", "policy", "stream", "toolcall"
)

run_all <- function(repo = root) {
  version <- praxo_contract_version
  contract_error <- NULL
  vectors_dir <- tryCatch(
    praxo_contract_vectors(repo),
    error = function(error) {
      contract_error <<- conditionMessage(error)
      NULL
    }
  )
  if (is.null(vectors_dir)) return(paste0("contract: ", contract_error))
  files <- sort(list.files(vectors_dir, pattern = "\\.json$", full.names = TRUE))
  failures <- character()
  seen <- list()
  groups <- character()
  for (path in files) {
    name <- sub("\\.json$", "", basename(path))
    file <- tryCatch(json_parse(read_text(path)), error = function(e) NULL)
    if (is.null(file)) {
      failures <- c(failures, paste0(name, ": invalid vector file"))
      next
    }
    group <- json_string(file, "group", "")
    if (!group %in% praxo_required_groups) {
      failures <- c(failures, paste0(name, ": unknown vector group"))
      next
    }
    groups <- c(groups, group)
    if (!identical(json_string(file, "specVersion", ""), version)) failures <- c(failures, paste0(name, ": specVersion mismatch"))
    if (!identical(name, group)) failures <- c(failures, paste0(name, ": group mismatch"))
    vectors <- json_array(file, "vectors")
    if (length(vectors) == 0L) failures <- c(failures, paste0(group, ": empty vector group"))
    for (vector in vectors) {
      id <- json_string(vector, "id", "")
      if (!is.null(seen[[id]])) failures <- c(failures, paste0(group, "/", id, ": duplicate id with ", seen[[id]]))
      seen[[id]] <- group
      result <- tryCatch({ run_vector(group, vector); NULL }, error = function(e) conditionMessage(e))
      if (!is.null(result)) failures <- c(failures, paste0(group, "/", id, ": ", result))
    }
  }
  for (group in praxo_required_groups) {
    if (!group %in% groups) failures <- c(failures, paste0("missing required vector group: ", group))
  }
  failures
}

test_contract_selection <- function(repo = root) {
  work <- tempfile("praxo-contract-")
  dir.create(work)
  on.exit(unlink(work, recursive = TRUE), add = TRUE)
  sdk_version <- praxo_contract_version
  spec <- file.path(work, "spec")
  dir.create(file.path(spec, "vectors"), recursive = TRUE)
  check(length(run_all(work)) > 0L, "missing catalog accepted")
  source_dir <- praxo_contract_vectors(repo)
  file.copy(list.files(source_dir, pattern = "\\.json$", full.names = TRUE),
            file.path(spec, "vectors"), overwrite = TRUE)
  writeLines("9.9.9", file.path(spec, "SPEC_VERSION"))
  catalog <- list(
    schema = 1,
    versions = list(
      "9.9.9" = list(status = "active", vectors = "new-vectors")
    )
  )
  catalog$versions[[sdk_version]] <- list(status = "supported", vectors = "vectors")
  writeLines(json_encode(catalog), file.path(spec, "contract-versions.json"))
  check(length(run_all(work)) == 0L, "old contract followed global version")
  fixture <- file.path(spec, "vectors", "toolcall.json")
  original <- json_parse(read_text(fixture))
  mutations <- list(
    version = function(data) { data$specVersion <- "9.0.0"; data },
    unknown = function(data) { data$group <- "unknown"; data },
    empty = function(data) { data$vectors <- list(); data },
    duplicate = function(data) { data$vectors <- c(data$vectors, data$vectors[1]); data }
  )
  for (name in names(mutations)) {
    writeLines(json_encode(mutations[[name]](original)), fixture)
    check(length(run_all(work)) > 0L, paste0("accepted mutation: ", name))
  }
  file.remove(fixture)
  check(any(startsWith(run_all(work), "missing required vector group:")), "missing group accepted")
  for (entry in list(NULL, list(status = "proposed"),
                     list(status = "supported", vectors = ""),
                     list(status = "supported", vectors = ".."))) {
    catalog$versions[[sdk_version]] <- entry
    writeLines(json_encode(catalog), file.path(spec, "contract-versions.json"))
    check(startsWith(run_all(work)[1], "contract:"), "invalid contract accepted")
  }
  writeLines("9.0.0", file.path(spec, "SPEC_VERSION"))
  check(startsWith(run_all(work)[1], "contract:"), "catalog mismatch accepted")
  cat("contract selection self-tests passed\n")
}

test_contract_selection()
failures <- run_all()

if (length(failures) == 0L) {
  cat("all spec vectors passed\n")
  quit(status = 0)
}
for (failure in failures) cat(failure, "\n", file = stderr())
quit(status = 1)
