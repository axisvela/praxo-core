portable_api_version <- "praxo.config/v1"
portable_max_int <- 2147483647
portable_max_input_bytes <- 1048576L
portable_max_depth <- 64L

portable_diag <- function(stage, code, path, message) {
  list(stage = stage, code = code, path = path, message = message)
}

portable_config_error <- function(diagnostics) {
  structure(list(diagnostics = diagnostics),
    class = c("portable_config_error", "error", "condition"))
}

portable_stage_order <- function(stage) {
  if (identical(stage, "parse")) 0L
  else if (identical(stage, "schema")) 1L
  else if (identical(stage, "semantics")) 2L
  else if (identical(stage, "binding")) 3L
  else 4L
}

portable_valid_utf8 <- function(text) {
  if (exists("validUTF8", mode = "function")) {
    return(isTRUE(validUTF8(text)))
  }
  !is.na(iconv(text, "UTF-8", "UTF-8", sub = NA))
}

portable_nonempty <- function(value) {
  is.character(value) && length(value) == 1L && !is.na(value) && nzchar(value)
}

portable_int <- function(value) {
  is.numeric(value) && length(value) == 1L && !is.na(value) &&
    value == floor(value) && value >= 1 && value <= portable_max_int
}

portable_binding_safe <- function(value) {
  portable_nonempty(value) && substr(value, 1L, 1L) != "." &&
    !grepl("://|/|\\\\| |\t|\n", value)
}

portable_has_null <- function(value) {
  if (is_json_null(value)) return(TRUE)
  if (is.list(value)) {
    for (item in value) {
      if (portable_has_null(item)) return(TRUE)
    }
  }
  FALSE
}

portable_has_nonfinite <- function(value) {
  if (is.numeric(value) && length(value) == 1L && (is.nan(value) || is.infinite(value))) {
    return(TRUE)
  }
  if (is.list(value)) {
    for (item in value) {
      if (portable_has_nonfinite(item)) return(TRUE)
    }
  }
  FALSE
}

portable_scan <- function(text) {
  chars <- strsplit(text, "", fixed = TRUE)[[1L]]
  n <- length(chars)
  index <- 1L
  stack <- list()
  finished <- FALSE
  is_space <- function(ch) ch %in% c(" ", "\t", "\n", "\r")
  while (index <= n) {
    ch <- chars[index]
    if (finished) {
      if (!is_space(ch)) return("trailing")
      index <- index + 1L
      next
    }
    if (identical(ch, "\"")) {
      start <- index
      finish <- index + 1L
      while (finish <= n) {
        current <- chars[finish]
        if (identical(current, "\\")) {
          finish <- finish + 2L
          next
        }
        if (identical(current, "\"")) break
        finish <- finish + 1L
      }
      if (finish > n) return("ok")
      raw <- paste(chars[start:finish], collapse = "")
      decoded <- tryCatch(json_parse(raw), error = function(e) NULL)
      if (is.null(decoded) || !is.character(decoded)) return("ok")
      index <- finish + 1L
      top <- if (length(stack) > 0L) stack[[length(stack)]] else NULL
      if (!is.null(top) && top$object && top$expect) {
        lookahead <- index
        while (lookahead <= n && is_space(chars[lookahead])) lookahead <- lookahead + 1L
        if (lookahead <= n && identical(chars[lookahead], ":")) {
          if (decoded %in% top$keys) return("duplicate")
          stack[[length(stack)]]$keys <- c(top$keys, decoded)
          stack[[length(stack)]]$expect <- FALSE
        }
      }
      next
    }
    if (identical(ch, "{")) {
      stack[[length(stack) + 1L]] <- list(object = TRUE, keys = character(), expect = TRUE)
    } else if (identical(ch, "[")) {
      stack[[length(stack) + 1L]] <- list(object = FALSE, keys = character(), expect = FALSE)
    } else if (identical(ch, "}") || identical(ch, "]")) {
      if (length(stack) > 0L) stack[[length(stack)]] <- NULL
      if (length(stack) == 0L) finished <- TRUE
    } else if (identical(ch, ",")) {
      if (length(stack) > 0L && stack[[length(stack)]]$object) {
        stack[[length(stack)]]$expect <- TRUE
      }
    }
    if (length(stack) > portable_max_depth) return("too_deep")
    index <- index + 1L
  }
  "ok"
}

portable_parse <- function(text) {
  if (nchar(text, type = "bytes") > portable_max_input_bytes) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_TOO_LARGE", character(), "configuration exceeds the input limit")
    )))
  }
  if (!portable_valid_utf8(text)) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_INVALID_UTF8", character(), "input is not valid UTF-8")
    )))
  }
  status <- portable_scan(text)
  if (identical(status, "duplicate")) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_DUPLICATE_KEY", character(), "duplicate JSON object key")
    )))
  }
  if (identical(status, "trailing")) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_TRAILING", character(), "trailing data after the JSON object")
    )))
  }
  if (identical(status, "too_deep")) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_TOO_DEEP", character(), "configuration exceeds the nesting limit")
    )))
  }
  document <- tryCatch(json_parse(text), error = function(e) NULL)
  if (is.null(document)) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_INVALID", character(), "configuration is not valid JSON")
    )))
  }
  if (!is.list(document) || is.null(names(document))) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_NOT_OBJECT", character(), "configuration must be a JSON object")
    )))
  }
  if (portable_has_nonfinite(document)) {
    stop(portable_config_error(list(
      portable_diag("parse", "CONFIG_JSON_INVALID", character(), "non-finite numbers are not supported")
    )))
  }
  document
}

portable_unknown <- function(out, value, allowed, path) {
  if (!is.list(value) || is.null(names(value))) return(out)
  for (key in setdiff(names(value), allowed)) {
    out <- c(out, list(portable_diag("schema", "CONFIG_SCHEMA_INVALID",
      c(path, key), "unknown field")))
  }
  out
}

portable_schema_add <- function(out, path, message) {
  c(out, list(portable_diag("schema", "CONFIG_SCHEMA_INVALID", path, message)))
}

portable_schema <- function(document) {
  out <- list()
  out <- portable_unknown(out, document,
    c("apiVersion", "contractVersion", "agent", "extensions", "mcpServers"), character())
  if (portable_has_null(document)) {
    out <- portable_schema_add(out, character(), "null is not a supported value")
  }
  if (!identical(document$apiVersion, portable_api_version)) {
    out <- portable_schema_add(out, "apiVersion", "unsupported apiVersion")
  }
  contract <- document$contractVersion
  if (!portable_nonempty(contract) || !grepl("^[0-9]+\\.[0-9]+\\.[0-9]+$", contract)) {
    out <- portable_schema_add(out, "contractVersion",
      "contractVersion must be a semantic version")
  }
  agent <- document$agent
  if (!is.list(agent) || is.null(names(agent))) {
    return(portable_schema_add(out, "agent", "agent is required"))
  }
  out <- portable_unknown(out, agent,
    c("model", "governance", "tools", "limits", "requirements"), "agent")

  model <- if (is.list(agent$model) && !is.null(names(agent$model))) agent$model else list()
  if (!is.list(agent$model) || is.null(names(agent$model))) {
    out <- portable_schema_add(out, c("agent", "model"), "model is required")
  }
  out <- portable_unknown(out, model,
    c("adapter", "model", "baseUrl", "credentials", "timeoutMs"), c("agent", "model"))
  if (!portable_nonempty(model$adapter)) {
    out <- portable_schema_add(out, c("agent", "model", "adapter"), "adapter is required")
  }
  if (!portable_nonempty(model$model)) {
    out <- portable_schema_add(out, c("agent", "model", "model"), "model is required")
  }
  if ("baseUrl" %in% names(model)) {
    base <- model$baseUrl
    if (!portable_nonempty(base) ||
        !(startsWith(base, "http://") || startsWith(base, "https://"))) {
      out <- portable_schema_add(out, c("agent", "model", "baseUrl"),
        "baseUrl must be an HTTP(S) URL")
    }
  }
  if ("credentials" %in% names(model)) {
    credentials <- model$credentials
    if (!is.list(credentials) || is.null(names(credentials))) {
      out <- portable_schema_add(out, c("agent", "model", "credentials"),
        "credentials must be an object")
    } else {
      out <- portable_unknown(out, credentials, "apiKeyEnv",
        c("agent", "model", "credentials"))
      env <- credentials$apiKeyEnv
      if (!portable_nonempty(env) || !grepl("^[A-Za-z_][A-Za-z0-9_]*$", env)) {
        out <- portable_schema_add(out, c("agent", "model", "credentials", "apiKeyEnv"),
          "apiKeyEnv must be an environment variable name")
      }
    }
  }
  if ("timeoutMs" %in% names(model) && !portable_int(model$timeoutMs)) {
    out <- portable_schema_add(out, c("agent", "model", "timeoutMs"),
      "timeoutMs is outside the portable range")
  }

  governance <- if (is.list(agent$governance) && !is.null(names(agent$governance))) {
    agent$governance
  } else list()
  if (!is.list(agent$governance) || is.null(names(agent$governance))) {
    out <- portable_schema_add(out, c("agent", "governance"), "governance is required")
  }
  out <- portable_unknown(out, governance, c("policy", "toolScope"),
    c("agent", "governance"))
  if ("policy" %in% names(governance)) {
    policy <- governance$policy
    if (!is.list(policy) || is.null(names(policy))) {
      out <- portable_schema_add(out, c("agent", "governance", "policy"),
        "policy must be an object")
    } else {
      out <- portable_unknown(out, policy, c("mode", "binding"),
        c("agent", "governance", "policy"))
      mode <- policy$mode
      if (identical(mode, "required")) {
        if (!portable_nonempty(policy$binding)) {
          out <- portable_schema_add(out, c("agent", "governance", "policy", "binding"),
            "required policy needs a binding")
        }
      } else if (identical(mode, "none")) {
        if (portable_nonempty(policy$binding)) {
          out <- portable_schema_add(out, c("agent", "governance", "policy", "binding"),
            "no-policy mode must not set a binding")
        }
      } else {
        out <- portable_schema_add(out, c("agent", "governance", "policy", "mode"),
          "unsupported policy mode")
      }
    }
  }
  scope <- if (is.list(governance$toolScope) && !is.null(names(governance$toolScope))) {
    governance$toolScope
  } else list()
  if (!is.list(governance$toolScope) || is.null(names(governance$toolScope))) {
    out <- portable_schema_add(out, c("agent", "governance", "toolScope"),
      "toolScope is required")
  }
  out <- portable_unknown(out, scope, c("mode", "names"),
    c("agent", "governance", "toolScope"))
  mode <- scope$mode
  if (identical(mode, "none") || identical(mode, "all-registered")) {
    if (length(scope$names) > 0L) {
      out <- portable_schema_add(out, c("agent", "governance", "toolScope", "names"),
        "names are not valid for this scope mode")
    }
  } else if (identical(mode, "named")) {
    names <- scope$names
    if (is.list(names)) names <- unlist(names, use.names = FALSE)
    valid <- is.character(names) && length(names) > 0L && all(nzchar(names)) &&
      !anyDuplicated(names)
    if (!valid) {
      out <- portable_schema_add(out, c("agent", "governance", "toolScope", "names"),
        "named scope needs non-empty unique names")
    }
  } else {
    out <- portable_schema_add(out, c("agent", "governance", "toolScope", "mode"),
      "unsupported tool scope mode")
  }

  if ("tools" %in% names(agent)) {
    tools <- agent$tools
    if (!is.list(tools) || !is.null(names(tools))) {
      out <- portable_schema_add(out, c("agent", "tools"), "tools must be an array")
    } else {
      for (index in seq_along(tools)) {
        path <- c("agent", "tools", as.character(index - 1L))
        item <- tools[[index]]
        if (!is.list(item) || is.null(names(item))) {
          out <- portable_schema_add(out, path, "tool entry must be an object")
          next
        }
        out <- portable_unknown(out, item, c("name", "binding"), path)
        if (!portable_nonempty(item$name)) {
          out <- portable_schema_add(out, c(path, "name"), "tool name is required")
        }
        if (!portable_nonempty(item$binding)) {
          out <- portable_schema_add(out, c(path, "binding"), "tool binding is required")
        }
      }
    }
  }
  if ("limits" %in% names(agent)) {
    limits <- agent$limits
    if (!is.list(limits) || is.null(names(limits))) {
      out <- portable_schema_add(out, c("agent", "limits"), "limits must be an object")
    } else {
      out <- portable_unknown(out, limits, "maxSteps", c("agent", "limits"))
      if ("maxSteps" %in% names(limits) && !portable_int(limits$maxSteps)) {
        out <- portable_schema_add(out, c("agent", "limits", "maxSteps"),
          "maxSteps is outside the portable range")
      }
    }
  }
  if ("requirements" %in% names(agent)) {
    requirements <- agent$requirements
    if (!is.list(requirements) || !is.null(names(requirements))) {
      out <- portable_schema_add(out, c("agent", "requirements"),
        "requirements must be an array")
    } else {
      seen <- character()
      for (index in seq_along(requirements)) {
        path <- c("agent", "requirements", as.character(index - 1L))
        requirement <- requirements[[index]]
        if (!portable_nonempty(requirement) ||
            !grepl("^[a-z0-9][a-z0-9.\\-]*$", requirement)) {
          out <- portable_schema_add(out, path, "invalid capability identifier")
          next
        }
        if (requirement %in% seen) {
          out <- portable_schema_add(out, path, "duplicate capability identifier")
        }
        seen <- c(seen, requirement)
      }
    }
  }
  if ("extensions" %in% names(document)) {
    extensions <- document$extensions
    if (!is.list(extensions) || !is.null(names(extensions))) {
      out <- portable_schema_add(out, "extensions", "extensions must be an array")
    } else {
      for (index in seq_along(extensions)) {
        path <- c("extensions", as.character(index - 1L))
        extension <- extensions[[index]]
        if (!is.list(extension) || is.null(names(extension))) {
          out <- portable_schema_add(out, path, "extension entry must be an object")
          next
        }
        out <- portable_unknown(out, extension, c("id", "required", "config"), path)
        id <- extension$id
        if (!portable_nonempty(id) ||
            !grepl("^[a-z][a-z0-9\\-]*(\\.[a-z0-9][a-z0-9\\-]*)+\\.[v][0-9]+$", id)) {
          out <- portable_schema_add(out, c(path, "id"),
            "extension id must be a versioned stable identifier")
        }
        if ("required" %in% names(extension) && !is.logical(extension$required)) {
          out <- portable_schema_add(out, c(path, "required"), "required must be a boolean")
        }
        if ("config" %in% names(extension) &&
            (!is.list(extension$config) || is.null(names(extension$config)))) {
          out <- portable_schema_add(out, c(path, "config"),
            "extension config must be a JSON object")
        }
      }
    }
  }
  if ("mcpServers" %in% names(document)) {
    servers <- document$mcpServers
    if (!is.list(servers) || !is.null(names(servers))) {
      out <- portable_schema_add(out, "mcpServers", "mcpServers must be an array")
    } else {
      allowed_caps <- c("tools.list", "tools.call", "tools.read")
      for (index in seq_along(servers)) {
        path <- c("mcpServers", as.character(index - 1L))
        server <- servers[[index]]
        if (!is.list(server) || is.null(names(server))) {
          out <- portable_schema_add(out, path, "MCP server entry must be an object")
          next
        }
        out <- portable_unknown(out, server,
          c("id", "transport", "required", "capabilities", "binding"), path)
        id <- server$id
        if (!portable_nonempty(id) ||
            !grepl("^[a-z][a-z0-9\\-]*(\\.[a-z0-9][a-z0-9\\-]*)+\\.[v][0-9]+$", id)) {
          out <- portable_schema_add(out, c(path, "id"),
            "MCP server id must be a versioned stable identifier")
        }
        if (!identical(server$transport, "host-bound")) {
          out <- portable_schema_add(out, c(path, "transport"),
            "only host-bound MCP transport is supported")
        }
        if ("required" %in% names(server) && !is.logical(server$required)) {
          out <- portable_schema_add(out, c(path, "required"), "required must be a boolean")
        }
        if (!portable_nonempty(server$binding)) {
          out <- portable_schema_add(out, c(path, "binding"), "MCP server binding is required")
        }
        if ("capabilities" %in% names(server)) {
          caps <- server$capabilities
          if (!is.list(caps) || !is.null(names(caps))) {
            out <- portable_schema_add(out, c(path, "capabilities"),
              "capabilities must be an array")
          } else {
            seen_caps <- character()
            for (cap_index in seq_along(caps)) {
              cap <- caps[[cap_index]]
              cap_path <- c(path, "capabilities", as.character(cap_index - 1L))
              if (!portable_nonempty(cap) || !(cap %in% allowed_caps)) {
                out <- portable_schema_add(out, cap_path, "unsupported MCP capability")
              } else if (cap %in% seen_caps) {
                out <- portable_schema_add(out, cap_path, "duplicate MCP capability")
              } else {
                seen_caps <- c(seen_caps, cap)
              }
            }
          }
        }
      }
    }
  }
  out
}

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
