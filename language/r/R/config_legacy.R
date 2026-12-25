portable_semantic_add <- function(out, code, path, message) {
  c(out, list(portable_diag("semantics", code, path, message)))
}

portable_semantics <- function(document, allow_no_policy) {
  out <- list()
  agent <- if (is.list(document$agent) && !is.null(names(document$agent))) {
    document$agent
  } else list()
  governance <- if (is.list(agent$governance) && !is.null(names(agent$governance))) {
    agent$governance
  } else list()
  policy <- governance$policy
  if (!is.list(policy) || is.null(names(policy))) {
    out <- portable_semantic_add(out, "CONFIG_POLICY_REQUIRED",
      c("agent", "governance", "policy"),
      "policy must be explicitly configured or explicitly opted out")
  } else {
    if (identical(policy$mode, "none") && !allow_no_policy) {
      out <- portable_semantic_add(out, "CONFIG_POLICY_NOT_PERMITTED",
        c("agent", "governance", "policy", "mode"),
        "no-policy mode requires a trusted host opt-in")
    }
    if (portable_nonempty(policy$binding) && !portable_binding_safe(policy$binding)) {
      out <- portable_semantic_add(out, "CONFIG_BINDING_INVALID",
        c("agent", "governance", "policy", "binding"),
        "binding must be a stable identifier, not a URL or path")
    }
  }
  declared <- character()
  tools <- if (is.list(agent$tools) && is.null(names(agent$tools))) agent$tools else list()
  for (index in seq_along(tools)) {
    tool <- tools[[index]]
    if (!is.list(tool) || is.null(names(tool))) next
    if (portable_nonempty(tool$name)) declared <- c(declared, tool$name)
    if (portable_nonempty(tool$binding) && !portable_binding_safe(tool$binding)) {
      out <- portable_semantic_add(out, "CONFIG_BINDING_INVALID",
        c("agent", "tools", as.character(index - 1L), "binding"),
        "binding must be a stable identifier, not a URL or path")
    }
  }
  names_seen <- vapply(tools, function(tool) {
    if (is.list(tool) && portable_nonempty(tool$name)) tool$name else NA_character_
  }, character(1))
  names_seen <- names_seen[!is.na(names_seen)]
  for (name in unique(names_seen[duplicated(names_seen)])) {
    out <- portable_semantic_add(out, "CONFIG_DUPLICATE_TOOL", "agent", "duplicate tool name")
  }
  scope <- governance$toolScope
  if (is.list(scope) && !is.null(names(scope)) && identical(scope$mode, "named")) {
    scope_names <- scope$names
    if (is.list(scope_names)) {
      scope_names <- unlist(scope_names, use.names = FALSE)
    }
    if (is.character(scope_names)) {
      for (index in seq_along(scope_names)) {
        name <- scope_names[index]
        if (nzchar(name) && !(name %in% declared)) {
          out <- portable_semantic_add(out, "CONFIG_SCOPE_UNKNOWN_TOOL",
            c("agent", "governance", "toolScope", "names", as.character(index - 1L)),
            "named scope references an undeclared tool")
        }
      }
    }
  }
  extensions <- if (is.list(document$extensions) && is.null(names(document$extensions))) {
    document$extensions
  } else list()
  ids <- vapply(extensions, function(extension) {
    if (is.list(extension) && portable_nonempty(extension$id)) extension$id else NA_character_
  }, character(1))
  ids <- ids[!is.na(ids)]
  if (anyDuplicated(ids)) {
    out <- portable_semantic_add(out, "CONFIG_DUPLICATE_EXTENSION", "extensions",
      "duplicate extension id")
  }
  servers <- if (is.list(document$mcpServers) && is.null(names(document$mcpServers))) {
    document$mcpServers
  } else list()
  server_ids <- character()
  for (index in seq_along(servers)) {
    server <- servers[[index]]
    if (!is.list(server) || is.null(names(server))) next
    if (portable_nonempty(server$id)) server_ids <- c(server_ids, server$id)
    if (portable_nonempty(server$binding) && !portable_binding_safe(server$binding)) {
      out <- portable_semantic_add(out, "CONFIG_BINDING_INVALID",
        c("mcpServers", as.character(index - 1L), "binding"),
        "binding must be a stable identifier, not a URL or path")
    }
  }
  if (anyDuplicated(server_ids)) {
    out <- portable_semantic_add(out, "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers",
      "duplicate MCP server id")
  }
  out
}

portable_validate <- function(data, allow_no_policy = FALSE) {
  document <- tryCatch(portable_parse(data), error = function(error) error)
  if (inherits(document, "portable_config_error")) {
    return(document$diagnostics)
  }
  if (inherits(document, "error")) {
    return(list(portable_diag("parse", "CONFIG_JSON_INVALID", character(),
      "configuration is not valid JSON")))
  }
  diagnostics <- c(portable_schema(document), portable_semantics(document, allow_no_policy))
  if (length(diagnostics) == 0L) return(list())
  order_index <- order(
    vapply(diagnostics, function(item) portable_stage_order(item$stage), integer(1)),
    vapply(diagnostics, function(item) paste(item$path, collapse = "."), character(1)),
    vapply(diagnostics, function(item) item$code, character(1))
  )
  diagnostics[order_index]
}

portable_validate_file <- function(path, allow_no_policy = FALSE) {
  size <- file.info(path)$size
  if (is.na(size) || size > portable_max_input_bytes) {
    return(list(portable_diag("parse", "CONFIG_JSON_TOO_LARGE", character(),
      "configuration exceeds the input limit")))
  }
  raw <- readBin(path, "raw", n = size)
  portable_validate(rawToChar(raw), allow_no_policy)
}

portable_failure <- function(code, path, message) {
  portable_config_error(list(portable_diag("semantics", code, path, message)))
}

portable_binding_failure <- function(code, path, message) {
  portable_config_error(list(portable_diag("binding", code, path, message)))
}

portable_load <- function(data, bindings, allow_no_policy = FALSE,
                          max_steps_ceiling = NULL) {
  diagnostics <- portable_validate(data, allow_no_policy)
  if (length(diagnostics) > 0L) stop(portable_config_error(diagnostics))
  document <- tryCatch(portable_parse(data), error = function(error) error)
  if (inherits(document, "error")) stop(document)
  if (!identical(document$contractVersion, "0.3.0")) {
    stop(portable_failure("CONFIG_CONTRACT_UNSUPPORTED", "contractVersion",
                          "legacy loader requires 0.3.0"))
  }
  agent <- document$agent
  report <- list(
    extensions = character(), skipped_extensions = character(),
    mcp_servers = character(), skipped_mcp_servers = character()
  )

  resolver <- bindings$mcp_server
  if (!is.function(resolver)) resolver <- function(id, binding) NULL
  servers <- document$mcpServers %||% list()
  for (index in seq_along(servers)) {
    server <- servers[[index]]
    required <- !("required" %in% names(server)) || isTRUE(server$required)
    instance <- resolver(server$id, server$binding)
    matched <- is.list(instance) && identical(instance$id, server$id) &&
      identical(instance$binding, server$binding)
    if (!matched) {
      if (required) {
        stop(portable_binding_failure("CONFIG_BINDING_UNRESOLVED",
          c("mcpServers", as.character(index - 1L)),
          "MCP server binding is not supplied by the host"))
      }
      report$skipped_mcp_servers <- c(report$skipped_mcp_servers, server$id)
      next
    }
    supplied <- unlist(instance$capabilities %||% character(), use.names = FALSE)
    requested <- unlist(server$capabilities %||% character(), use.names = FALSE)
    if (!all(requested %in% supplied)) {
      if (required) {
        stop(portable_binding_failure("CONFIG_BINDING_UNRESOLVED",
          c("mcpServers", as.character(index - 1L), "capabilities"),
          "MCP server capability is not supplied by the host"))
      }
      report$skipped_mcp_servers <- c(report$skipped_mcp_servers, server$id)
      next
    }
    report$mcp_servers <- c(report$mcp_servers, server$id)
  }

  for (requirement in agent$requirements) {
    if (!bindings$supports_capability(requirement)) {
      stop(portable_failure("CONFIG_CAPABILITY_UNSUPPORTED",
        c("agent", "requirements"),
        "mandatory capability is not supported by the selected implementation"))
    }
  }
  pending_ids <- character()
  pending_configs <- list()
  for (extension in document$extensions) {
    id <- extension$id
    required <- !("required" %in% names(extension)) || isTRUE(extension$required)
    if (!bindings$supports_extension(id)) {
      if (required) {
        stop(portable_failure("CONFIG_EXTENSION_UNSUPPORTED", "extensions",
          "required extension is not supported by the selected implementation"))
      }
      report$skipped_extensions <- c(report$skipped_extensions, id)
      next
    }
    pending_ids <- c(pending_ids, id)
    pending_configs[[length(pending_configs) + 1L]] <- extension$config %||% list()
  }

  model <- bindings$model(agent$model$adapter, agent$model$model)
  tools <- lapply(agent$tools, function(item) {
    tool <- bindings$tool(item$name, item$binding)
    if (!identical(tool$name, item$name)) {
      stop(portable_failure("CONFIG_BINDING_UNRESOLVED", c("agent", "tools"),
        "declared tool binding is not supplied by the host"))
    }
    tool
  })
  names(tools) <- vapply(tools, function(tool) tool$name, character(1))

  governance <- agent$governance
  policy_spec <- governance$policy
  policy <- NULL
  if (is.list(policy_spec) && identical(policy_spec$mode, "required")) {
    policy <- bindings$policy(policy_spec$binding)
    if (is.null(policy)) {
      stop(portable_failure("CONFIG_BINDING_UNRESOLVED",
        c("agent", "governance", "policy"),
        "policy binding is not supplied by the host"))
    }
  }

  for (index in seq_along(pending_ids)) {
    ok <- tryCatch({
      bindings$extension(pending_ids[[index]], pending_configs[[index]])
      TRUE
    }, error = function(error) FALSE)
    if (!ok) {
      stop(portable_failure("CONFIG_EXTENSION_UNRESOLVED", "extensions",
        "extension binding is not supplied by the host"))
    }
    report$extensions <- c(report$extensions, pending_ids[[index]])
  }

  scope <- governance$toolScope
  scope_value <- NULL
  allow_all <- FALSE
  if (identical(scope$mode, "none")) {
    scope_value <- character()
  } else if (identical(scope$mode, "named")) {
    scope_value <- as.character(scope$names)
  } else {
    allow_all <- TRUE
  }

  options <- candidate_options(
    model,
    tools = tools,
    policy = policy,
    scope = scope_value,
    allow_no_policy = is.list(policy_spec) && identical(policy_spec$mode, "none"),
    allow_all_tools = allow_all
  )
  limit <- if (is.list(agent$limits) && !is.null(agent$limits$maxSteps)) {
    agent$limits$maxSteps
  } else {
    8L
  }
  if (!is.null(max_steps_ceiling) && limit > max_steps_ceiling) {
    stop(portable_failure("CONFIG_LIMIT_EXCEEDS_CEILING",
      c("agent", "limits", "maxSteps"), "maxSteps exceeds the host ceiling"))
  }
  options$max_steps <- as.integer(limit)
  list(options = options, report = report)
}

`%||%` <- function(left, right) {
  if (is.null(left)) right else left
}
