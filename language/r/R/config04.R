spec_version <- function() "0.4.0"
sdk_version <- function() "0.26.1"

config04_load <- function(data, bindings, allow_no_policy = FALSE,
                          max_steps_ceiling = NULL,
                          installed_contract = spec_version()) {
  diagnostics <- portable_validate(data, allow_no_policy)
  if (length(diagnostics)) stop(portable_config_error(diagnostics))
  document <- portable_parse(data)
  fail <- function(code, path, text, stage = "semantics") {
    stop(portable_config_error(list(portable_diag(stage, code, path, text))))
  }
  if (!identical(document$contractVersion, "0.4.0") ||
      !identical(document$contractVersion, installed_contract)) {
    fail("CONFIG_CONTRACT_UNSUPPORTED", "contractVersion", "contract mismatch")
  }
  agent <- document$agent
  for (requirement in agent$requirements) {
    if (!is.function(bindings$supports_capability) ||
        !isTRUE(bindings$supports_capability(requirement))) {
      fail("CONFIG_CAPABILITY_UNSUPPORTED", "agent", "unsupported capability")
    }
  }
  report <- list(extensions = character(), skipped_extensions = character(),
                 mcp_servers = character(), skipped_mcp_servers = character())
  plans <- list()
  for (extension in document$extensions) {
    if (!is.function(bindings$supports_extension) ||
        !isTRUE(bindings$supports_extension(extension$id))) {
      if (!identical(extension$required, FALSE)) {
        fail("CONFIG_EXTENSION_UNSUPPORTED", "extensions", "unsupported extension")
      }
      report$skipped_extensions <- c(report$skipped_extensions, extension$id)
      next
    }
    plan <- if (is.function(bindings$plan_extension)) {
      bindings$plan_extension(extension$id, extension$config %||% list())
    } else {
      if (!is.function(bindings$extension)) {
        fail("CONFIG_EXTENSION_UNRESOLVED", "extensions", "missing extension plan")
      }
      local({
        id <- extension$id
        config <- extension$config %||% list()
        function() bindings$extension(id, config)
      })
    }
    if (!is.function(plan)) {
      fail("CONFIG_EXTENSION_UNRESOLVED", "extensions", "invalid extension plan")
    }
    plans[[length(plans) + 1L]] <- plan
    report$extensions <- c(report$extensions, extension$id)
  }
  instances <- list()
  for (server in document$mcpServers) {
    instance <- if (is.function(bindings$mcp_server)) {
      bindings$mcp_server(server$id, server$binding)
    } else NULL
    if (is.null(instance) && identical(server$required, FALSE)) {
      report$skipped_mcp_servers <- c(report$skipped_mcp_servers, server$id)
      next
    }
    if (!is.list(instance) || !identical(instance$id, server$id) ||
        !identical(instance$binding, server$binding) ||
        !all(unlist(server$capabilities) %in% unlist(instance$capabilities))) {
      fail("CONFIG_BINDING_UNRESOLVED", "mcpServers", "MCP binding mismatch", "binding")
    }
    if (isTRUE(instance$owned) &&
        (!is.function(instance$open) || !is.function(instance$close))) {
      fail("CONFIG_BINDING_UNRESOLVED", "mcpServers", "invalid owned lease", "binding")
    }
    instances[[length(instances) + 1L]] <- instance
    report$mcp_servers <- c(report$mcp_servers, server$id)
  }
  if (!is.function(bindings$model)) {
    fail("CONFIG_BINDING_UNRESOLVED", "agent", "missing model resolver")
  }
  model <- bindings$model(agent$model$adapter, agent$model$model)
  if (!is.function(model)) fail("CONFIG_BINDING_UNRESOLVED", "agent", "missing model")
  tools <- lapply(agent$tools, function(item) {
    tool <- if (is.function(bindings$tool)) bindings$tool(item$name, item$binding) else NULL
    if (is.environment(tool)) tool <- as.list(tool, all.names = TRUE)
    if (!is.list(tool) || !identical(tool$name, item$name) ||
        !is.function(tool$invoke)) {
      fail("CONFIG_BINDING_UNRESOLVED", "agent", "missing tool binding")
    }
    tool
  })
  policy_spec <- agent$governance$policy
  policy <- NULL
  if (identical(policy_spec$mode, "required")) {
    if (is.function(bindings$policy)) policy <- bindings$policy(policy_spec$binding)
    if (!is.function(policy)) fail("CONFIG_BINDING_UNRESOLVED", "agent", "missing policy")
  }
  limit <- agent$limits$maxSteps %||% 8L
  if (!is.null(max_steps_ceiling) && limit > max_steps_ceiling) {
    fail("CONFIG_LIMIT_EXCEEDS_CEILING", "agent", "maxSteps exceeds host ceiling")
  }
  scope <- agent$governance$toolScope
  names <- switch(scope$mode, none = character(), named = unlist(scope$names),
                  `all-registered` = candidate_tool_names(tools))
  options <- candidate_options(model, tools = tools, policy = policy,
                               scope = names, allow_no_policy = identical(policy_spec$mode, "none"),
                               max_steps = as.integer(limit))
  private_options <- list2env(as.list.environment(options, all.names = TRUE), parent = emptyenv())
  class(private_options) <- "praxo_candidate_options"
  runner <- candidate_runner(private_options)
  state <- new.env(parent = emptyenv())
  state$closed <- FALSE
  state$pins <- 0L
  state$leases <- list()
  close_leases <- function() {
    leases <- state$leases
    state$leases <- list()
    for (lease in rev(leases)) {
      tryCatch({
        setTimeLimit(elapsed = 1, transient = TRUE)
        on.exit(setTimeLimit(cpu = Inf, elapsed = Inf, transient = FALSE), add = TRUE)
        lease$close(lease$value)
      }, error = function(error) NULL)
    }
    invisible(NULL)
  }
  success <- FALSE
  on.exit(if (!success) close_leases(), add = TRUE)
  for (instance in instances) {
    if (isTRUE(instance$owned)) {
      index <- length(state$leases) + 1L
      state$leases[[index]] <- list(value = NULL, close = instance$close)
      value <- instance$open()
      state$leases[[index]]$value <- value
    }
  }
  for (plan in plans) {
    tryCatch(plan(), error = function(error) {
      fail("CONFIG_EXTENSION_UNRESOLVED", "extensions", "extension activation failed")
    })
  }
  success <- TRUE
  list(
    report = report, revision = "0.4.0", options = options,
    run = function(prompt, session = NULL, session_id = NULL) {
      if (state$closed) praxo_error("AGENT_INVALID_OPTIONS", "assembly released")
      state$pins <- state$pins + 1L
      on.exit({
        state$pins <- state$pins - 1L
        if (state$closed && state$pins == 0L) close_leases()
      }, add = TRUE)
      runner(prompt, session, session_id)
    },
    release = function() {
      state$closed <- TRUE
      if (state$pins == 0L) close_leases()
      invisible(NULL)
    }
  )
}
