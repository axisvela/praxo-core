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

