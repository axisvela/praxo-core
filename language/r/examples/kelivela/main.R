source(file.path("R", "json.R"))
source(file.path("R", "execution.R"))
source(file.path("R", "core.R"))
source(file.path("R", "kelivela.R"))

files <- list()
closed <- FALSE
transport <- function(method, url, headers, body) {
  send <- function(status, payload = NULL) {
    list(status = status,
         body = if (is.null(payload)) "" else json_encode(payload))
  }
  path <- sub("\\?.*$", "", sub("^https?://[^/]+", "", url))
  query <- if (grepl("\\?", url)) sub("^.*\\?", "", url) else ""
  if (method == "POST" && path == "/sandbox/v1/sandboxes") {
    return(send(201, list(id = "sbx-demo", state = "creating")))
  }
  if (method == "GET" && path == "/sandbox/v1/sandboxes/sbx-demo") {
    return(send(200, list(id = "sbx-demo",
                          state = if (closed) "closed" else "ready")))
  }
  if (method == "PUT" && grepl("/files$", path)) {
    payload <- json_parse(body)
    target <- sub(".*path=([^&]*).*", "\\1", query)
    files[[target]] <<- kelivela_base64_decode(payload$contentBase64)
    return(send(200, list(path = target, name = target, version = "1")))
  }
  if (method == "GET" && grepl("/files$", path)) {
    target <- sub(".*path=([^&]*).*", "\\1", query)
    return(send(200, list(
      path = target, name = target,
      contentBase64 = kelivela_base64_encode(files[[target]] %||% ""))))
  }
  if (method == "DELETE" && grepl("/files$", path)) {
    target <- sub(".*path=([^&]*).*", "\\1", query)
    files[[target]] <<- NULL
    return(send(204))
  }
  if (method == "GET" && grepl("/entries$", path)) {
    entries <- lapply(names(files), function(name) {
      list(path = name, name = name)
    })
    return(send(200, list(entries = entries)))
  }
  if (method == "POST" && grepl("/operations$", path)) {
    return(send(201, list(id = "op-demo", state = "queued")))
  }
  if (method == "GET" && grepl("^/sandbox/v1/operations/op-demo$", path)) {
    return(send(200, list(id = "op-demo", state = "succeeded",
                          exitCode = 0, stdout = "ok\n", stderr = "")))
  }
  if (method == "POST" && grepl("/close$", path)) {
    closed <<- TRUE
    return(send(200, list(id = "sbx-demo", state = "closed")))
  }
  send(404, list(error = list(code = "NOT_FOUND")))
}

config <- kelivela_config(
  "http://127.0.0.1:18080", "demo-token", "r", "4.5",
  transport = transport, idempotency_key = function() "demo-key")
session <- kelivela_open(config, "open-demo")
invisible(kelivela_write(session, "notes.txt", "hello from KELIVELA"))
stopifnot(identical(kelivela_read(session, "notes.txt"), "hello from KELIVELA"))
stopifnot(length(kelivela_list(session, "")) == 1L)
operation <- kelivela_execute(session, c("sh", "-c", "printf ok"))
stopifnot(identical(operation$stdout, "ok\n"))
tools <- kelivela_tools(session)
stopifnot(length(tools) == 5L)
invisible(kelivela_close(session))
stopifnot(closed)
cat("kelivela example: ok\n")
