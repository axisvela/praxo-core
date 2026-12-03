kelivela_adapter_test <- function() {
  requests <- list()
  files <- list()
  closed <- FALSE
  transport <- function(method, url, headers, body) {
    requests[[length(requests) + 1L]] <<- list(
      method = method, url = url, headers = headers, body = body)
    send <- function(status, payload = NULL) {
      list(status = status,
           body = if (is.null(payload)) "" else json_encode(payload))
    }
    path <- sub("\\?.*$", "", sub("^https?://[^/]+", "", url))
    query <- if (grepl("\\?", url)) sub("^.*\\?", "", url) else ""
    if (method == "POST" && path == "/sandbox/v1/sandboxes") {
      return(send(201, list(id = "sbx-1", state = "creating")))
    }
    if (method == "GET" && path == "/sandbox/v1/sandboxes/sbx-1") {
      return(send(200, list(id = "sbx-1",
                            state = if (closed) "closed" else "ready")))
    }
    if (method == "POST" && path == "/sandbox/v1/sandboxes/sbx-3/attach") {
      return(send(200, list(id = "sbx-3", state = "ready")))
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
      return(send(201, list(id = "op-1", state = "queued")))
    }
    if (method == "GET" && grepl("^/sandbox/v1/operations/op-1$", path)) {
      return(send(200, list(id = "op-1", state = "succeeded",
                            exitCode = 0, stdout = "ok", stderr = "")))
    }
    if (method == "POST" && grepl("/close$", path)) {
      closed <<- TRUE
      return(send(200, list(id = "sbx-1", state = "closing")))
    }
    send(404, list(error = list(code = "NOT_FOUND")))
  }

  config <- kelivela_config(
    "https://kelivela.test", "token", "reference", "1",
    transport = transport, idempotency_key = function() "test-key")
  session <- kelivela_open(config, "create-1")
  stopifnot(identical(kelivela_session_id(session), "sbx-1"))
  tools <- kelivela_tools(session)
  stopifnot(length(tools) == 5L)
  tool <- function(name) {
    index <- which(vapply(tools, function(item) {
      identical(item$name, name)
    }, logical(1)))[1L]
    tools[[index]]
  }

  written <- tool("fs.write")$invoke(list(path = "notes.txt", content = "hello"))
  stopifnot(identical(written$version, "1"))
  read <- tool("fs.read")$invoke(list(path = "notes.txt"))
  stopifnot(identical(read$content, "hello"))
  listed <- tool("fs.list")$invoke(list())
  stopifnot(length(listed$entries) == 1L)
  executed <- tool("fs.execute")$invoke(list(command = list("echo", "ok")))
  stopifnot(identical(executed$stdout, "ok"))
  tool("fs.delete")$invoke(list(path = "notes.txt"))
  stopifnot(is.null(files[["notes.txt"]]))
  closed_sandbox <- kelivela_close(session)
  stopifnot(identical(closed_sandbox$state, "closed"))

  create_index <- which(vapply(requests, function(request) {
    identical(request$method, "POST") && grepl("/sandboxes$", request$url)
  }, logical(1)))[1L]
  create <- requests[[create_index]]
  stopifnot("Idempotency-Key: create-1" %in% create$headers)
  stopifnot("Authorization: Bearer token" %in% create$headers)
  payload <- json_parse(create$body)
  stopifnot(identical(payload$templateId, "reference"))
  stopifnot(length(payload$capabilities) == 3L)
  stopifnot(identical(payload$requirements$network, "deny"))

  denied <- kelivela_config(
    "https://kelivela.test", "token", "reference", "1",
    transport = function(method, url, headers, body) {
      list(status = 403, body = json_encode(
        list(error = list(code = "PERMISSION_DENIED", message = "denied"))))
    })
  expect_code(kelivela_open(denied, "key"), "KELIVELA_PERMISSION_DENIED")

  invalid <- kelivela_config(
    "http://example.com", "token", "reference", "1",
    transport = function(...) stop("kelivela invalid transport called"))
  expect_code(kelivela_open(invalid, "key"), "KELIVELA_INVALID_CONFIG")

  detach_requests <- 0L
  detach_transport <- function(method, url, headers, body) {
    detach_requests <<- detach_requests + 1L
    if (method == "POST" && grepl("/sandboxes$", url)) {
      list(status = 201, body = json_encode(list(id = "sbx-4", state = "ready")))
    } else {
      list(status = 200, body = json_encode(list(id = "sbx-4", state = "ready")))
    }
  }
  detach <- kelivela_config(
    "https://kelivela.test", "token", "reference", "1",
    cleanup = "detach", transport = detach_transport)
  detach_session <- kelivela_open(detach, "create-2")
  before <- detach_requests
  kelivela_close(detach_session)
  stopifnot(identical(detach_requests, before))

  attached <- kelivela_attach(
    kelivela_config(
      "https://kelivela.test", "token", "reference", "1",
      transport = function(method, url, headers, body) {
        list(status = 200,
             body = json_encode(list(id = "sbx-5", state = "ready")))
      }),
    "sbx-5")
  stopifnot(identical(kelivela_session_id(attached), "sbx-5"))

  stopifnot(identical(kelivela_base64_encode("hello"), "aGVsbG8="))
  stopifnot(identical(kelivela_base64_decode("aGVsbG8="), "hello"))
  stopifnot(identical(
    kelivela_base64_decode(kelivela_base64_encode("你好 sandbox")),
    "你好 sandbox"))

  cat("R KELIVELA adapter tests passed\n")
}

kelivela_adapter_test()
