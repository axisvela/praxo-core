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
            !grepl("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$", id)) {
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

