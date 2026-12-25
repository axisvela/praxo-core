praxo_contract_version <- "0.4.0"

praxo_contract_vectors <- function(root) {
  spec <- file.path(root, "spec")
  read_all <- function(path) paste(readLines(path, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  catalog_path <- file.path(spec, "contract-versions.json")
  if (!file.exists(catalog_path)) stop("missing contract catalog", call. = FALSE)
  catalog <- json_parse(read_all(catalog_path))
  if (!identical(catalog$schema, 1)) stop("unsupported contract catalog schema", call. = FALSE)
  versions <- catalog$versions
  if (!is.list(versions)) stop("missing contract versions", call. = FALSE)
  active_path <- file.path(spec, "SPEC_VERSION")
  if (!file.exists(active_path)) stop("missing SPEC_VERSION", call. = FALSE)
  active <- trimws(read_all(active_path))
  selected <- names(versions)[vapply(versions, function(entry) {
    is.list(entry) && identical(entry$status, "active")
  }, logical(1))]
  if (!identical(selected, active)) stop("contract catalog does not match SPEC_VERSION", call. = FALSE)
  entry <- versions[[praxo_contract_version]]
  if (!is.list(entry) || !entry$status %in% c("active", "supported")) {
    stop("SDK contract is not active or supported", call. = FALSE)
  }
  directory <- entry$vectors
  if (!is.character(directory) || length(directory) != 1L || !nzchar(directory)) {
    stop("missing contract vector directory", call. = FALSE)
  }
  base <- normalizePath(spec, winslash = "/")
  vectors <- normalizePath(file.path(spec, directory), winslash = "/")
  if (!identical(vectors, base) && !startsWith(vectors, paste0(base, "/"))) {
    stop("invalid contract vector directory", call. = FALSE)
  }
  if (!dir.exists(vectors)) stop("invalid contract vector directory", call. = FALSE)
  vectors
}
