arguments <- commandArgs(TRUE)
port <- as.integer(arguments[[1]])
if (identical(Sys.getenv("PRAXO_INSTALLED_ONLY"), "1")) {
  library(praxocore, lib.loc = Sys.getenv("PRAXO_LIBRARY"))
} else {
  script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])
  for (file in list.files(file.path(dirname(script), "..", "..", "R"), "\\.R$", full.names = TRUE)) source(file)
}
manager <- governed_delegation(list(
  tools = list("read"), ceiling = list("read"), delegable = list("read"), maxDepth = 1,
  limits = list(childRuns = 5, modelCalls = 10, toolCalls = 5)))
models <- 0L
tools <- 0L
handles <- list()
options_for_child <- function() {
  step <- 0L
  candidate_options(function(request) {
    models <<- models + 1L
    step <<- step + 1L
    if (step == 1L) response(message("assistant", tool_calls = list(tool_call("r", "read", list()))))
    else response(message("assistant", "done"))
  }, scope = "read", policy = function(action) list(allowed = TRUE),
  tools = list(list(name = "read", invoke = function(arguments) {
    tools <<- tools + 1L
    "ok"
  })))
}
listener <- serverSocket(port)
cat("READY\n")
flush(stdout())
admitted <- 0L
denied <- 0L
for (index in seq_len(24L)) {
  connection <- socketAccept(listener, blocking = TRUE, open = "a+", timeout = 15)
  incoming <- json_parse(readLines(connection, n = 1L, warn = FALSE))
  result <- delegation04_submit(manager, manager$root,
                                list(id = incoming$id, tools = list("read")),
                                options_for_child(), "go")
  if (result$reason == "admitted") {
    admitted <- admitted + 1L
    handles[[length(handles) + 1L]] <- result$handle
  } else {
    stopifnot(result$reason == "budget-denied")
    denied <- denied + 1L
  }
  writeLines(json_encode(list(reason = result$reason)), connection)
  flush(connection)
  close(connection)
}
close(listener)
manager$drain()
completed <- sum(vapply(handles, function(handle) manager$status(handle)$state == "completed", logical(1)))
entries <- sum(vapply(handles, function(handle) manager$status(handle)$entries, integer(1)))
stopifnot(admitted == 5L, denied == 19L, completed == 5L, entries == 5L,
          models == 10L, tools == 5L, manager$snapshot()$effects == 5L)
cat(json_encode(list(admitted = admitted, denied = denied, completed = completed,
                     entries = entries, modelEffects = models, toolEffects = tools,
                     consumed = manager$snapshot()$consumed)), "\n")
