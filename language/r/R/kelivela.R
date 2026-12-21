kelivela_config <- function(endpoint, token, template_id, template_version,
                            ttl_seconds = 60,
                            capabilities = c("files.read", "files.write", "commands.execute"),
                            network = "deny", isolation = "none",
                            cleanup = "destroy", transport = NULL,
                            idempotency_key = NULL) {
  counter <- 0L
  if (is.null(idempotency_key)) {
    idempotency_key <- function() {
      counter <<- counter + 1L
      paste0(format(as.numeric(Sys.time()) * 1e6, scientific = FALSE, trim = TRUE),
             "-", counter)
    }
  }
  list(
    endpoint = endpoint,
    token = token,
    template_id = template_id,
    template_version = template_version,
    ttl_seconds = as.integer(ttl_seconds),
    capabilities = capabilities,
    network = network,
    isolation = isolation,
    cleanup = cleanup,
    transport = if (is.null(transport)) kelivela_curl_transport else transport,
    idempotency_key = idempotency_key
  )
}

kelivela_session <- function(config, sandbox, id) {
  structure(list(config = config, sandbox = sandbox, id = id),
            class = "kelivela_session")
}

kelivela_session_id <- function(session) session$id

kelivela_validate <- function(config) {
  endpoint <- config$endpoint %||% ""
  loopback <- grepl("^http://(localhost|127\\.|\\[::1\\])", endpoint)
  if (!(startsWith(endpoint, "https://") || loopback)) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: endpoint must use https or loopback http")
  }
  if (grepl("[?#]", endpoint) || grepl("://[^/]*@", endpoint)) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: endpoint must not contain credentials, query, or fragment")
  }
  if (!nzchar(config$token %||% "")) {
    praxo_error("KELIVELA_INVALID_CONFIG", "kelivela: token is required")
  }
  if (!nzchar(config$template_id %||% "") ||
      !nzchar(config$template_version %||% "")) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: template id and version are required")
  }
  ttl <- config$ttl_seconds %||% 0L
  if (length(ttl) != 1L || is.na(ttl) || ttl <= 0L || ttl > 86400L) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: ttl must be within (0, 86400]")
  }
  if (!(config$cleanup %in% c("destroy", "detach"))) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: cleanup must be destroy or detach")
  }
  if (length(config$capabilities) == 0L) {
    praxo_error("KELIVELA_INVALID_CONFIG",
                "kelivela: at least one capability is required")
  }
  invisible(NULL)
}

kelivela_error_code <- function(code) {
  if (!nzchar(code)) return("KELIVELA_HTTP")
  switch(code,
         NOT_FOUND = "KELIVELA_NOT_FOUND",
         PERMISSION_DENIED = "KELIVELA_PERMISSION_DENIED",
         DEADLINE_EXCEEDED = "KELIVELA_DEADLINE_EXCEEDED",
         CONFLICT = "KELIVELA_CONFLICT",
         UNAUTHENTICATED = "KELIVELA_UNAUTHENTICATED",
         INVALID_ARGUMENT = "KELIVELA_INVALID_ARGUMENT",
         "KELIVELA_ERROR")
}

kelivela_curl_transport <- function(method, url, headers, body) {
  input <- tempfile()
  output <- tempfile()
  on.exit(unlink(c(input, output)), add = TRUE)
  if (!is.null(body)) writeChar(body, input, eos = NULL, useBytes = TRUE)
  args <- c("-q", "-sS", "-X", method)
  for (header in headers) args <- c(args, "-H", header)
  args <- c(args, "--connect-timeout", "10", "--max-time", "60",
            "--max-filesize", as.character(16 * 1024 * 1024),
            "-o", output, "-w", "%{http_code}")
  if (!is.null(body)) args <- c(args, "--data-binary", paste0("@", input))
  args <- c(args, url)
  status_text <- tryCatch(
    suppressWarnings(system2("curl", .curl_system2_args(args),
                             stdout = TRUE, stderr = FALSE)),
    error = function(error) character()
  )
  status <- suppressWarnings(as.integer(tail(status_text, 1L)))
  if (is.na(status)) {
    praxo_error("KELIVELA_HTTP", "kelivela: request failed")
  }
  body <- if (file.exists(output)) {
    paste(readLines(output, warn = FALSE), collapse = "\n")
  } else {
    ""
  }
  list(status = status, body = body)
}

kelivela_request <- function(config, method, path, query = NULL, body = NULL,
                             key = "") {
  url <- paste0(sub("/+$", "", config$endpoint), "/sandbox/v1", path)
  if (!is.null(query) && length(query) > 0L) {
    names <- names(query)
    pairs <- vapply(seq_along(query), function(index) {
      paste0(utils::URLencode(names[index], reserved = TRUE), "=",
             utils::URLencode(as.character(query[[index]]), reserved = TRUE))
    }, character(1))
    url <- paste0(url, "?", paste(pairs, collapse = "&"))
  }
  headers <- c(paste0("Authorization: Bearer ", config$token))
  if (nzchar(key)) headers <- c(headers, paste0("Idempotency-Key: ", key))
  payload <- NULL
  if (!is.null(body)) {
    headers <- c(headers, "Content-Type: application/json")
    payload <- json_encode(body)
  }
  response <- config$transport(method, url, headers, payload)
  status <- as.integer(response$status %||% 0L)
  if (is.na(status) || status < 200L || status >= 300L) {
    detail <- tryCatch(json_parse(response$body %||% ""),
                       error = function(error) NULL)
    error <- detail$error %||% list()
    code <- error$code %||% ""
    message <- error$message %||% "request failed"
    mapped <- kelivela_error_code(code)
    praxo_error(mapped,
                if (nzchar(code)) paste0("kelivela: ", code, ": ", message)
                else paste0("kelivela: HTTP ", status))
  }
  text <- response$body %||% ""
  if (!nzchar(trimws(text))) return(list())
  tryCatch(json_parse(text), error = function(error) {
    praxo_error("KELIVELA_RESPONSE", "kelivela: invalid response")
  })
}

kelivela_wait_sandbox <- function(config, id, timeout = 30, closed = FALSE) {
  deadline <- Sys.time() + timeout
  repeat {
    value <- kelivela_request(
      config, "GET",
      paste0("/sandboxes/", utils::URLencode(id, reserved = TRUE)))
    state <- value$state %||% ""
    states <- if (closed) {
      c("closed", "failed", "cleanup_unknown")
    } else {
      c("ready", "closed", "failed", "cleanup_unknown")
    }
    if (state %in% states) return(value)
    if (Sys.time() >= deadline) {
      praxo_error("KELIVELA_TIMEOUT",
                  "kelivela: timed out waiting for sandbox")
    }
    Sys.sleep(0.05)
  }
}

kelivela_wait_operation <- function(config, id, timeout = 30) {
  deadline <- Sys.time() + timeout
  repeat {
    value <- kelivela_request(
      config, "GET",
      paste0("/operations/", utils::URLencode(id, reserved = TRUE)))
    state <- value$state %||% ""
    if (state %in% c("succeeded", "failed", "canceled", "outcome_unknown")) {
      return(value)
    }
    if (Sys.time() >= deadline) {
      praxo_error("KELIVELA_TIMEOUT",
                  "kelivela: timed out waiting for operation")
    }
    Sys.sleep(0.05)
  }
}

kelivela_open <- function(config, idempotency_key) {
  kelivela_validate(config)
  if (!nzchar(idempotency_key)) {
    praxo_error("KELIVELA_INVALID_ARGUMENT",
                "kelivela: idempotency key is required")
  }
  created <- kelivela_request(
    config, "POST", "/sandboxes", key = idempotency_key,
    body = list(
      templateId = config$template_id,
      templateVersion = config$template_version,
      ttlSeconds = as.integer(config$ttl_seconds),
      capabilities = as.list(config$capabilities),
      requirements = list(network = config$network,
                          isolation = config$isolation)))
  id <- created$id %||% ""
  if (!nzchar(id)) {
    praxo_error("KELIVELA_RESPONSE",
                "kelivela: create response has no sandbox id")
  }
  sandbox <- kelivela_wait_sandbox(config, id, 30, FALSE)
  state <- sandbox$state %||% ""
  if (!identical(state, "ready")) {
    praxo_error("KELIVELA_UNAVAILABLE",
                paste0("kelivela: sandbox is ", state))
  }
  kelivela_session(config, sandbox, id)
}

kelivela_attach <- function(config, sandbox_id) {
  kelivela_validate(config)
  if (!nzchar(sandbox_id)) {
    praxo_error("KELIVELA_INVALID_ARGUMENT",
                "kelivela: sandbox id is required")
  }
  sandbox <- kelivela_request(
    config, "POST",
    paste0("/sandboxes/", utils::URLencode(sandbox_id, reserved = TRUE),
           "/attach"))
  id <- sandbox$id %||% sandbox_id
  sandbox$id <- id
  kelivela_session(config, sandbox, id)
}

kelivela_read <- function(session, path) {
  value <- kelivela_request(
    session$config, "GET",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/files"),
    query = list(path = path))
  encoded <- value$contentBase64 %||% NULL
  if (is.null(encoded)) {
    praxo_error("KELIVELA_RESPONSE",
                "kelivela: read response has no content")
  }
  kelivela_base64_decode(encoded)
}

kelivela_write <- function(session, path, content) {
  kelivela_request(
    session$config, "PUT",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/files"),
    query = list(path = path),
    body = list(contentBase64 = kelivela_base64_encode(content)))
}

kelivela_list <- function(session, path = "") {
  value <- kelivela_request(
    session$config, "GET",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/entries"),
    query = list(path = path))
  value$entries %||% list()
}

kelivela_delete <- function(session, path, recursive = FALSE) {
  query <- list(path = path)
  if (isTRUE(recursive)) query$recursive <- "true"
  kelivela_request(
    session$config, "DELETE",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/files"),
    query = query)
  invisible(NULL)
}

kelivela_execute <- function(session, argv, cwd = "", timeout_ms = 30000L) {
  if (length(argv) == 0L) {
    praxo_error("KELIVELA_INVALID_ARGUMENT", "kelivela: argv is required")
  }
  body <- list(kind = "command", argv = as.list(argv),
               timeoutMs = as.integer(timeout_ms))
  if (nzchar(cwd)) body$dir <- cwd
  operation <- kelivela_request(
    session$config, "POST",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/operations"),
    body = body, key = session$config$idempotency_key())
  id <- operation$id %||% ""
  if (!nzchar(id)) {
    praxo_error("KELIVELA_RESPONSE",
                "kelivela: submit response has no operation id")
  }
  finished <- kelivela_wait_operation(
    session$config, id, (as.integer(timeout_ms) + 5000L) / 1000)
  state <- finished$state %||% ""
  if (!identical(state, "succeeded")) {
    code <- finished$error$code %||% ""
    suffix <- if (nzchar(code)) paste0(" (", code, ")") else ""
    praxo_error("KELIVELA_OPERATION_FAILED",
                paste0("kelivela: operation ended ", state, suffix))
  }
  finished
}

kelivela_close <- function(session) {
  if (identical(session$config$cleanup, "detach")) return(session$sandbox)
  kelivela_request(
    session$config, "POST",
    paste0("/sandboxes/", utils::URLencode(session$id, reserved = TRUE),
           "/close"),
    key = session$config$idempotency_key())
  kelivela_wait_sandbox(session$config, session$id, 30, TRUE)
}

kelivela_argument <- function(name, arguments) {
  value <- arguments[[name]]
  if (!is.character(value) || length(value) != 1L || !nzchar(value)) {
    praxo_error("KELIVELA_INVALID_ARGUMENT",
                paste0("kelivela: ", name, " is required"))
  }
  value
}

kelivela_arguments <- function(name, arguments) {
  value <- arguments[[name]]
  if (is.character(value)) return(value)
  if (is.list(value)) {
    return(vapply(value, function(item) {
      if (!is.character(item) || length(item) != 1L) {
        praxo_error("KELIVELA_INVALID_ARGUMENT",
                    paste0("kelivela: ", name, " must contain strings"))
      }
      item
    }, character(1)))
  }
  praxo_error("KELIVELA_INVALID_ARGUMENT",
              paste0("kelivela: ", name, " is required"))
}

kelivela_tools <- function(session) {
  list(
    list(
      name = "fs.read",
      description = "Read a UTF-8 file from the remote sandbox.",
      parameters = list(
        type = "object", required = list("path"),
        properties = list(path = list(type = "string"))),
      invoke = function(arguments) {
        path <- kelivela_argument("path", arguments)
        data <- kelivela_read(session, path)
        list(path = path, content = data,
             bytes = nchar(data, type = "bytes"))
      }
    ),
    list(
      name = "fs.write",
      description = "Write a UTF-8 file in the remote sandbox.",
      parameters = list(
        type = "object", required = list("path", "content"),
        properties = list(path = list(type = "string"),
                          content = list(type = "string"))),
      invoke = function(arguments) {
        path <- kelivela_argument("path", arguments)
        content <- kelivela_argument("content", arguments)
        kelivela_write(session, path, content)
      }
    ),
    list(
      name = "fs.list",
      description = "List files in a remote sandbox directory.",
      parameters = list(
        type = "object",
        properties = list(path = list(type = "string"))),
      invoke = function(arguments) {
        path <- arguments$path %||% ""
        if (!is.character(path) || length(path) != 1L) path <- ""
        list(entries = kelivela_list(session, path))
      }
    ),
    list(
      name = "fs.delete",
      description = "Delete a file or directory in the remote sandbox.",
      parameters = list(
        type = "object", required = list("path"),
        properties = list(path = list(type = "string"),
                          recursive = list(type = "boolean"))),
      invoke = function(arguments) {
        path <- kelivela_argument("path", arguments)
        kelivela_delete(session, path, isTRUE(arguments$recursive))
        list(path = path, status = "deleted")
      }
    ),
    list(
      name = "fs.execute",
      description = "Execute a command in the remote sandbox.",
      parameters = list(
        type = "object", required = list("command"),
        properties = list(
          command = list(type = "array",
                         items = list(type = "string")),
          cwd = list(type = "string"),
          timeoutMs = list(type = "integer"))),
      invoke = function(arguments) {
        argv <- if (!is.null(arguments$command)) {
          kelivela_arguments("command", arguments)
        } else {
          kelivela_arguments("argv", arguments)
        }
        cwd <- arguments$cwd %||% ""
        if (!is.character(cwd) || length(cwd) != 1L) cwd <- ""
        timeout <- suppressWarnings(as.integer(arguments$timeoutMs %||% 30000L))
        if (is.na(timeout)) timeout <- 30000L
        operation <- kelivela_execute(session, argv, cwd, timeout)
        list(exitCode = json_int(operation, "exitCode", 0L),
             stdout = json_string(operation, "stdout", ""),
             stderr = json_string(operation, "stderr", ""))
      }
    )
  )
}

kelivela_base64_alphabet <- function() {
  c(LETTERS, letters, as.character(0:9), "+", "/")
}

kelivela_base64_encode <- function(text) {
  bytes <- as.integer(charToRaw(enc2utf8(text)))
  if (length(bytes) == 0L) return("")
  alphabet <- kelivela_base64_alphabet()
  total <- length(bytes)
  output <- character(0)
  index <- 1L
  value_at <- function(position) if (position <= total) bytes[position] else 0L
  while (index <= total) {
    first <- value_at(index)
    second <- value_at(index + 1L)
    third <- value_at(index + 2L)
    output <- c(output, alphabet[bitwShiftR(first, 2L) + 1L])
    output <- c(output, alphabet[bitwOr(bitwShiftL(bitwAnd(first, 3L), 4L),
                                        bitwShiftR(second, 4L)) + 1L])
    output <- c(output, if (index + 1L <= total) {
      alphabet[bitwOr(bitwShiftL(bitwAnd(second, 15L), 2L),
                      bitwShiftR(third, 6L)) + 1L]
    } else "=")
    output <- c(output, if (index + 2L <= total) {
      alphabet[bitwAnd(third, 63L) + 1L]
    } else "=")
    index <- index + 3L
  }
  paste0(output, collapse = "")
}

kelivela_base64_decode <- function(text) {
  if (is.null(text) || !nzchar(text)) return("")
  alphabet <- kelivela_base64_alphabet()
  cleaned <- gsub("[^A-Za-z0-9+/=]", "", text)
  cleaned <- sub("=+$", "", cleaned)
  if (!nzchar(cleaned)) return("")
  chars <- strsplit(cleaned, "", fixed = TRUE)[[1]]
  values <- match(chars, alphabet) - 1L
  if (anyNA(values)) {
    praxo_error("KELIVELA_RESPONSE", "kelivela: invalid base64 content")
  }
  output <- integer(0)
  accumulator <- 0L
  bits <- 0L
  for (value in values) {
    accumulator <- bitwOr(bitwShiftL(accumulator, 6L), as.integer(value))
    bits <- bits + 6L
    while (bits >= 8L) {
      bits <- bits - 8L
      output <- c(output, bitwAnd(bitwShiftR(accumulator, bits), 255L))
      accumulator <- bitwAnd(accumulator,
                             if (bits > 0L) bitwShiftL(1L, bits) - 1L else 0L)
    }
  }
  rawToChar(as.raw(output))
}
