source(file.path(suite_dir, "helpers", "fake_mcp_server.R"))
framed_transport <- function(state) {
  state$queue <- list()
  state$starts <- 0L
  state$closes <- 0L
  state$calls <- 0L
  state$frames <- character()
  list(
    start = function() state$starts <- state$starts + 1L,
    close = function() state$closes <- state$closes + 1L,
    send = function(value) {
      frame <- paste0(json_encode(value), "\n")
      state$frames <- c(state$frames, frame)
      request <- json_parse(trimws(frame))
      if (identical(request$method, "tools/call")) state$calls <- state$calls + 1L
      response <- fake_mcp_response(request)
      if (!is.null(response)) {
        state$queue[[length(state$queue) + 1L]] <- paste0(json_encode(response), "\n")
      }
      invisible(NULL)
    },
    receive = function(timeout) {
      if (!length(state$queue)) return(NULL)
      frame <- state$queue[[1L]]
      state$queue <- state$queue[-1L]
      json_parse(trimws(frame))
    })
}
mcp_document <- function(scope = "named") {
  d <- scenario_fixture$document
  d$agent$tools <- list(list(name = "echo", binding = "mcp.echo.v1"))
  d$agent$governance$toolScope <- if (scope == "named") {
    list(mode = scope, names = list("echo"))
  } else list(mode = scope)
  d
}
mcp_bindings <- function(state, policy = allow, borrowed = FALSE) {
  b <- config_bindings(policy)
  b$model <- function(adapter, name) scripted_model(list(
    list(toolCalls = list(tool_call("echo-id", "echo", list(text = "hello")))),
    list(content = "done")))
  b$tool <- function(name, binding) list(name = name, invoke = function(arguments) {
    mcp_call_tool(state$client, name, arguments)
  })
  b$mcp_server <- function(id, binding) {
    list(id = id, binding = binding, capabilities = list("tools.list", "tools.call"),
         owned = !borrowed, open = function() {
           state$client <- mcp_client(framed_transport(state), timeout = 0.2)
           state$discovered <- mcp_tools(state$client)
           state$client
         }, close = function(client) {
           if (!is.null(client)) mcp_close(client)
         })
  }
  b
}
local({
  state <- new.env(parent = emptyenv())
  assembly <- config04_load(json_encode(mcp_document()), mcp_bindings(state))
  result <- assembly$run("go")
  check(result$output == "done" && state$calls == 1L && length(state$discovered) == 4L,
        "real MCP client framed allow")
  check(result$messages[[3]]$content == '"hello"' &&
        result$messages[[3]]$toolId == "echo-id", "MCP result consistency")
  assembly$release()
  assembly$release()
  check(state$starts == 1L && state$closes == 1L, "owned MCP idempotent close")
  check(inherits(capture_error(assembly$run("late")), "praxo_error"), "released revision rejects")
})
local({
  state <- new.env(parent = emptyenv())
  assembly <- config04_load(json_encode(mcp_document()), mcp_bindings(state, deny_tool))
  result <- capture_error(assembly$run("go"))
  check(result$code == "AGENT_POLICY_DENIED" && state$calls == 0L, "MCP deny zero calls")
  assembly$release()
  check(state$closes == 1L, "denied MCP teardown")
})
local({
  state <- new.env(parent = emptyenv())
  assembly <- config04_load(json_encode(mcp_document("none")), mcp_bindings(state))
  check(capture_error(assembly$run("go"))$code == "AGENT_TOOL_NOT_ALLOWED" && state$calls == 0L,
        "MCP declaration grants no tool authority")
  assembly$release()
})
local({
  state <- new.env(parent = emptyenv())
  b <- mcp_bindings(state)
  registry <- new.env(parent = emptyenv())
  registry$echo <- b$tool("echo", "mcp.echo.v1")
  b$tool <- function(name, binding) registry[[name]]
  assembly <- config04_load(json_encode(mcp_document("all-registered")), b)
  registry$echo <- list(name = "echo", invoke = function(arguments) stop("replacement"))
  registry$new <- list(name = "new", invoke = function(arguments) stop("new"))
  assembly$options$tools <- as.list(registry)
  assembly$options$scope <- c("echo", "new")
  check(assembly$run("go")$output == "done" && state$calls == 1L, "frozen config tool identities")
  assembly$release()
})
local({
  state <- new.env(parent = emptyenv())
  b <- mcp_bindings(state)
  base_model <- b$model
  assembly <- NULL
  b$model <- function(adapter, name) {
    model <- base_model(adapter, name)
    function(request) {
      assembly$release()
      check(state$closes == 0L, "run pins live lease after release")
      model(request)
    }
  }
  assembly <- config04_load(json_encode(mcp_document()), b)
  check(assembly$run("go")$output == "done" && state$calls == 1L && state$closes == 1L,
        "pinned run closes only on completion")
})
local({
  state <- new.env(parent = emptyenv())
  state$client <- mcp_client(framed_transport(state), timeout = 0.2)
  assembly <- config04_load(json_encode(mcp_document()), mcp_bindings(state, borrowed = TRUE))
  check(assembly$run("go")$output == "done", "borrowed MCP run")
  assembly$release()
  check(state$closes == 0L, "borrowed MCP never closed")
  mcp_close(state$client)
  check(state$closes == 1L, "host closes borrowed client")
})
local({
  opened <- character()
  closed <- character()
  d <- mcp_document()
  d$mcpServers <- lapply(c("one.v1", "two.v1", "borrowed.v1"), function(id) {
    list(id = id, binding = id, transport = "host-bound")
  })
  d$extensions <- list(list(id = "test.fail.v1"))
  b <- config_bindings()
  b$mcp_server <- function(id, binding) {
    list(id = id, binding = binding, capabilities = list(), owned = id != "borrowed.v1",
         open = function() { opened <<- c(opened, id); id },
         close = function(value) { closed <<- c(closed, value); stop("cleanup secondary") })
  }
  b$plan_extension <- function(id, config) function() stop("activation failure")
  error <- capture_error(config04_load(json_encode(d), b))
  check(error$diagnostics[[1]]$code == "CONFIG_EXTENSION_UNRESOLVED", "primary preserved")
  check(identical(opened, c("one.v1", "two.v1")) &&
        identical(closed, c("two.v1", "one.v1")), "reverse rollback owned once")
  opened <- character()
  b$plan_extension <- function(id, config) stop("preflight rejected")
  check(inherits(capture_error(config04_load(json_encode(d), b)), "error") &&
        length(opened) == 0L, "extension preflight before open")
  b$plan_extension <- function(id, config) function() NULL
  b$mcp_server <- function(id, binding) {
    if (id == "two.v1") return(NULL)
    list(id = id, binding = binding, capabilities = list(), owned = TRUE,
         open = function() { opened <<- c(opened, id); id }, close = function(value) NULL)
  }
  check(inherits(capture_error(config04_load(json_encode(d), b)), "portable_config_error") &&
        length(opened) == 0L, "all MCP preflight before open")
})
local({
  state <- new.env(parent = emptyenv())
  d <- mcp_document()
  d$extensions <- list(list(id = "test.fail.v1"))
  b <- mcp_bindings(state)
  b$plan_extension <- function(id, config) function() stop("later activation failure")
  error <- capture_error(config04_load(json_encode(d), b))
  check(error$diagnostics[[1]]$code == "CONFIG_EXTENSION_UNRESOLVED" &&
        state$starts == 1L && state$closes == 1L && state$calls == 0L,
        "real framed MCP rolled back on extension activation")
})
local({
  opened <- character()
  closed <- character()
  d <- mcp_document()
  d$mcpServers <- lapply(c("one.v1", "two.v1"), function(id) {
    list(id = id, binding = id, transport = "host-bound")
  })
  b <- config_bindings()
  b$mcp_server <- function(id, binding) {
    list(id = id, binding = binding, capabilities = list(), owned = TRUE,
         open = function() {
           opened <<- c(opened, id)
           if (id == "two.v1") stop("second open failed")
           id
         },
         close = function(value) { closed <<- c(closed, id) })
  }
  error <- capture_error(config04_load(json_encode(d), b))
  check(grepl("second open failed", conditionMessage(error), fixed = TRUE) &&
        identical(opened, c("one.v1", "two.v1")) &&
        identical(closed, c("two.v1", "one.v1")), "partially failed open cleaned exactly once")
})
cat("MCP lifecycle: 9 native scenarios; caller-supplied JSON-lines loopback seam passed\n")
