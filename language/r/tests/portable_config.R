if (!exists("root")) {
  cat("portable config test skipped: repository root not available\n")
  quit(save = "no", status = 0)
}
source(file.path(root, "language", "r", "tool", "portable_config.R"))

portable_root <- normalizePath(file.path(root, "spec", "proposals", "portable-config"))
portable_read <- function(path) {
  size <- file.info(path)$size
  rawToChar(readBin(path, "raw", n = size))
}

for (manifest_name in c("manifest.json", "mcp-manifest.json")) {
  portable_manifest <- json_parse(
    portable_read(file.path(portable_root, "fixtures", manifest_name))
  )
  for (case in portable_manifest$cases) {
    diagnostics <- portable_validate_file(
      file.path(portable_root, case$file),
      isTRUE(case$hostAllowNoPolicy)
    )
    keys <- vapply(diagnostics, function(item) {
      paste(item$stage, item$code, sep = "/")
    }, character(1))
    details <- vapply(diagnostics, function(item) {
      paste(item$stage, item$code, paste(item$path, collapse = "."), sep = "/")
    }, character(1))
    if (!identical(length(diagnostics) == 0L, isTRUE(case$valid))) {
      stop(paste("portable config manifest", case$file,
        "valid mismatch:", paste(details, collapse = ",")))
    }
    for (expected in case$expect %||% list()) {
      key <- paste(expected$stage, expected$code, sep = "/")
      if (!(key %in% keys)) {
        stop(paste("portable config manifest", case$file, "missing", key,
          "got", paste(keys, collapse = ",")))
      }
    }
  }
}

portable_allow <- function(action) list(allowed = TRUE, reason = "ok")
portable_deny <- function(action) {
  list(allowed = !identical(action$kind, "tool.invoke"), reason = "denied")
}

portable_calls <- 0L
portable_step <- 0L
portable_model <- function(request) {
  portable_step <<- portable_step + 1L
  if (portable_step == 1L) {
    response(message(roles$assistant, "", tool_calls = list(
      tool_call("c1", "catalog.lookup", list())
    )))
  } else {
    response(message(roles$assistant, "done"))
  }
}
portable_tool <- list(
  name = "catalog.lookup",
  description = "catalog.lookup",
  invoke = function(arguments) {
    portable_calls <<- portable_calls + 1L
    arguments
  }
)
portable_bindings <- list(
  model = function(adapter, name) portable_model,
  tool = function(name, binding) portable_tool,
  policy = function(binding) portable_allow,
  supports_capability = function(id) identical(id, "final-tool-reauthorization"),
  supports_extension = function(id) FALSE,
  extension = function(id, config) NULL
)
portable_loaded <- portable_load(
  portable_read(file.path(portable_root, "example.catalog-read.json")),
  portable_bindings
)
portable_result <- candidate_run(portable_loaded$options, "go", session_id = "s")
stopifnot(identical(portable_result$output, "done"))
stopifnot(identical(portable_calls, 1L))

portable_denied_calls <- 0L
portable_denied_step <- 0L
portable_denied_model <- function(request) {
  portable_denied_step <<- portable_denied_step + 1L
  if (portable_denied_step == 1L) {
    response(message(roles$assistant, "", tool_calls = list(
      tool_call("c1", "catalog.lookup", list())
    )))
  } else {
    response(message(roles$assistant, "done"))
  }
}
portable_denied_tool <- list(
  name = "catalog.lookup",
  description = "catalog.lookup",
  invoke = function(arguments) {
    portable_denied_calls <<- portable_denied_calls + 1L
    arguments
  }
)
portable_denied_bindings <- list(
  model = function(adapter, name) portable_denied_model,
  tool = function(name, binding) portable_denied_tool,
  policy = function(binding) portable_deny,
  supports_capability = function(id) identical(id, "final-tool-reauthorization"),
  supports_extension = function(id) FALSE,
  extension = function(id, config) NULL
)
portable_denied <- portable_load(
  portable_read(file.path(portable_root, "example.catalog-read.json")),
  portable_denied_bindings
)
portable_error <- tryCatch({
  candidate_run(portable_denied$options, "go", session_id = "s")
  NULL
}, error = function(error) error)
stopifnot(inherits(portable_error, "praxo_candidate_error"))
stopifnot(identical(portable_error$code, "AGENT_POLICY_DENIED"))
stopifnot(identical(portable_denied_calls, 0L))

portable_extension_data <- portable_read(
  file.path(portable_root, "valid", "with-extensions.json")
)
portable_extension_bindings <- function(supports) {
  list(
    model = function(adapter, name) function(request) {
      response(message(roles$assistant, "done"))
    },
    tool = function(name, binding) list(
      name = "catalog.lookup",
      description = "catalog.lookup",
      invoke = function(arguments) arguments
    ),
    policy = function(binding) portable_allow,
    supports_capability = function(id) FALSE,
    supports_extension = supports,
    extension = function(id, config) NULL
  )
}
portable_missing <- tryCatch({
  portable_load(portable_extension_data, portable_extension_bindings(function(id) FALSE))
  NULL
}, error = function(error) error)
stopifnot(inherits(portable_missing, "portable_config_error"))
stopifnot(any(vapply(portable_missing$diagnostics, function(item) {
  identical(item$code, "CONFIG_EXTENSION_UNSUPPORTED")
}, logical(1))))
portable_optional <- portable_load(
  portable_extension_data,
  portable_extension_bindings(function(id) identical(id, "middleware.pii-redaction.v1"))
)
stopifnot(identical(portable_optional$report$extensions, "middleware.pii-redaction.v1"))
stopifnot(identical(portable_optional$report$skipped_extensions, "memory.vector.v1"))
portable_resolved <- portable_load(
  portable_extension_data,
  portable_extension_bindings(function(id) {
    id %in% c("middleware.pii-redaction.v1", "memory.vector.v1")
  })
)
stopifnot(identical(portable_resolved$report$skipped_extensions, character()))
stopifnot("memory.vector.v1" %in% portable_resolved$report$extensions)

portable_large <- portable_validate(
  paste(rep(" ", portable_max_input_bytes + 1L), collapse = ""),
  FALSE
)
stopifnot(any(vapply(portable_large, function(item) {
  identical(item$code, "CONFIG_JSON_TOO_LARGE")
}, logical(1))))
portable_limit_file <- tempfile(fileext = ".json")
writeBin(charToRaw(paste(rep(" ", portable_max_input_bytes + 1L), collapse = "")),
  portable_limit_file)
portable_file_diagnostics <- portable_validate_file(portable_limit_file)
unlink(portable_limit_file)
stopifnot(any(vapply(portable_file_diagnostics, function(item) {
  identical(item$code, "CONFIG_JSON_TOO_LARGE")
}, logical(1))))
portable_deep <- paste0('{"agent":', strrep("[", 65), strrep("]", 65), '}')
portable_deep_diagnostics <- portable_validate(portable_deep, FALSE)
stopifnot(any(vapply(portable_deep_diagnostics, function(item) {
  identical(item$code, "CONFIG_JSON_TOO_DEEP")
}, logical(1))))
portable_no_limits <- paste0(
  '{"apiVersion":"praxo.config/v1","contractVersion":"0.3.0",',
  '"agent":{"model":{"adapter":"reference","model":"fixture"},',
  '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}'
)
portable_ceiling <- tryCatch({
  portable_load(
    portable_no_limits,
    portable_extension_bindings(function(id) FALSE),
    TRUE,
    4
  )
  NULL
}, error = function(error) error)
stopifnot(inherits(portable_ceiling, "portable_config_error"))
stopifnot(any(vapply(portable_ceiling$diagnostics, function(item) {
  identical(item$code, "CONFIG_LIMIT_EXCEEDS_CEILING")
}, logical(1))))

portable_mcp_data <- portable_read(portable_root |> file.path("valid", "with-mcp-servers.json"))
portable_mcp_bindings <- function(resolver) {
  list(
    model = function(adapter, name) function(request) {
      response(message(roles$assistant, "done"))
    },
    tool = function(name, binding) list(
      name = "catalog.lookup",
      description = "catalog.lookup",
      invoke = function(arguments) arguments
    ),
    policy = function(binding) portable_allow,
    supports_capability = function(id) identical(id, "final-tool-reauthorization"),
    supports_extension = function(id) FALSE,
    extension = function(id, config) NULL,
    mcp_server = resolver
  )
}
portable_mcp_missing <- tryCatch({
  portable_load(portable_mcp_data,
    portable_mcp_bindings(function(id, binding) NULL))
  NULL
}, error = function(error) error)
stopifnot(inherits(portable_mcp_missing, "portable_config_error"))
stopifnot(any(vapply(portable_mcp_missing$diagnostics, function(item) {
  identical(item$stage, "binding") &&
    identical(item$code, "CONFIG_BINDING_UNRESOLVED")
}, logical(1))))
portable_mcp_loaded <- portable_load(
  portable_mcp_data,
  portable_mcp_bindings(function(id, binding) {
    if (identical(id, "calendar.calendar-read.v1") &&
        identical(binding, "calendar.remote.v1")) {
      list(id = id, binding = binding,
        capabilities = list("tools.list", "tools.call"))
    } else {
      NULL
    }
  })
)
stopifnot(identical(portable_mcp_loaded$report$mcp_servers, "calendar.calendar-read.v1"))
portable_optional_mcp_data <- gsub('"required": true', '"required": false',
  portable_mcp_data, fixed = TRUE)
portable_optional_mcp <- portable_load(
  portable_optional_mcp_data,
  portable_mcp_bindings(function(id, binding) NULL)
)
stopifnot(length(portable_optional_mcp$report$mcp_servers) == 0L)
stopifnot(identical(portable_optional_mcp$report$skipped_mcp_servers,
  "calendar.calendar-read.v1"))
