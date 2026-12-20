json_null <- structure(list(), class = "praxo_json_null")

is_json_null <- function(value) inherits(value, "praxo_json_null")

json_parse <- function(text) {
  chars <- strsplit(text, "", fixed = TRUE)[[1]]
  n <- length(chars)
  i <- 1L

  skip <- function() {
    while (i <= n && chars[i] %in% c(" ", "\t", "\n", "\r")) i <<- i + 1L
  }

  parse_string <- function() {
    i <<- i + 1L
    out <- character()
    while (i <= n) {
      ch <- chars[i]
      if (ch == "\"") {
        i <<- i + 1L
        return(paste(out, collapse = ""))
      }
      if (ch == "\\") {
        i <<- i + 1L
        if (i > n) stop("unterminated JSON string")
        esc <- chars[i]
        if (esc == "u") {
          if (i + 4L > n) stop("truncated unicode escape")
          hex <- paste(chars[(i + 1L):(i + 4L)], collapse = "")
          if (!grepl("^[0-9A-Fa-f]{4}$", hex)) stop("invalid unicode escape")
          code <- strtoi(hex, 16L)
          i <<- i + 4L
          if (code >= 0xD800L && code <= 0xDBFFL) {
            if (i + 6L > n || chars[i + 1L] != "\\" || chars[i + 2L] != "u") {
              stop("unpaired surrogate")
            }
            hex_low <- paste(chars[(i + 3L):(i + 6L)], collapse = "")
            if (!grepl("^[0-9A-Fa-f]{4}$", hex_low)) stop("invalid unicode escape")
            low <- strtoi(hex_low, 16L)
            if (low < 0xDC00L || low > 0xDFFFL) stop("unpaired surrogate")
            code <- 0x10000L + (code - 0xD800L) * 1024L + (low - 0xDC00L)
            i <<- i + 6L
          } else if (code >= 0xDC00L && code <= 0xDFFFL) {
            stop("unpaired surrogate")
          }
          out <- c(out, intToUtf8(code))
        } else {
          mapped <- switch(esc, "n" = "\n", "t" = "\t", "r" = "\r",
                           "b" = "\b", "f" = "\f", "\"" = "\"", "\\" = "\\", "/" = "/", NULL)
          if (is.null(mapped)) stop("invalid JSON escape")
          out <- c(out, mapped)
        }
      } else {
        if (utf8ToInt(ch) < 32L) stop("invalid control character in JSON string")
        out <- c(out, ch)
      }
      i <<- i + 1L
    }
    stop("unterminated JSON string")
  }

  parse_number <- function() {
    start <- i
    if (chars[i] == "-") i <<- i + 1L
    if (i > n || !grepl("^[0-9]$", chars[i])) stop("invalid JSON number")
    if (chars[i] == "0") {
      i <<- i + 1L
    } else {
      while (i <= n && grepl("^[0-9]$", chars[i])) i <<- i + 1L
    }
    if (i <= n && chars[i] == ".") {
      i <<- i + 1L
      if (i > n || !grepl("^[0-9]$", chars[i])) stop("invalid JSON number")
      while (i <= n && grepl("^[0-9]$", chars[i])) i <<- i + 1L
    }
    if (i <= n && (chars[i] == "e" || chars[i] == "E")) {
      i <<- i + 1L
      if (i <= n && (chars[i] == "+" || chars[i] == "-")) i <<- i + 1L
      if (i > n || !grepl("^[0-9]$", chars[i])) stop("invalid JSON number")
      while (i <= n && grepl("^[0-9]$", chars[i])) i <<- i + 1L
    }
    text <- paste(chars[start:(i - 1L)], collapse = "")
    value <- suppressWarnings(as.numeric(text))
    if (is.na(value) || !is.finite(value)) stop("invalid JSON number")
    value
  }

  parse_value <- function() {
    skip()
    if (i > n) stop("unexpected end of JSON")
    ch <- chars[i]
    if (ch == "{") {
      i <<- i + 1L
      out <- list()
      skip()
      if (i > n) stop("unexpected end of JSON")
      if (chars[i] == "}") { i <<- i + 1L; names(out) <- character(0); return(out) }
      repeat {
        skip()
        key <- parse_string()
        skip()
        if (i > n || chars[i] != ":") stop("expected ':'")
        i <<- i + 1L
        out[[key]] <- parse_value()
        skip()
        if (i > n) stop("unexpected end of JSON")
        if (chars[i] == "}") { i <<- i + 1L; break }
        if (chars[i] != ",") stop("expected ','")
        i <<- i + 1L
      }
      return(out)
    }
    if (ch == "[") {
      i <<- i + 1L
      out <- list()
      skip()
      if (i > n) stop("unexpected end of JSON")
      if (chars[i] == "]") { i <<- i + 1L; return(out) }
      repeat {
        out[[length(out) + 1L]] <- parse_value()
        skip()
        if (i > n) stop("unexpected end of JSON")
        if (chars[i] == "]") { i <<- i + 1L; break }
        if (chars[i] != ",") stop("expected ','")
        i <<- i + 1L
      }
      return(out)
    }
    if (ch == "\"") return(parse_string())
    if (ch == "t") {
      if (i + 3L > n || paste(chars[i:(i + 3L)], collapse = "") != "true") stop("invalid JSON literal")
      i <<- i + 4L
      return(TRUE)
    }
    if (ch == "f") {
      if (i + 4L > n || paste(chars[i:(i + 4L)], collapse = "") != "false") stop("invalid JSON literal")
      i <<- i + 5L
      return(FALSE)
    }
    if (ch == "n") {
      if (i + 3L > n || paste(chars[i:(i + 3L)], collapse = "") != "null") stop("invalid JSON literal")
      i <<- i + 4L
      return(json_null)
    }
    parse_number()
  }

  value <- parse_value()
  skip()
  if (i <= n) stop("trailing JSON data")
  value
}

json_encode <- function(value) {
  if (is.null(value) || is_json_null(value)) return("null")
  if (is.logical(value)) {
    if (length(value) != 1L || is.na(value)) stop("cannot encode value")
    return(if (value) "true" else "false")
  }
  if (is.numeric(value)) {
    if (length(value) != 1L || !is.finite(value)) stop("cannot encode value")
    return(format(value, scientific = FALSE, trim = TRUE))
  }
  if (is.character(value) && length(value) == 1L) {
    chars <- strsplit(value, "", fixed = TRUE)[[1]]
    escaped <- vapply(chars, function(ch) {
      if (identical(ch, "\\")) return("\\\\")
      if (identical(ch, "\"")) return("\\\"")
      code <- utf8ToInt(ch)
      if (length(code) != 1L || code > 31L) return(ch)
      if (identical(ch, "\b")) return("\\b")
      if (identical(ch, "\f")) return("\\f")
      if (identical(ch, "\n")) return("\\n")
      if (identical(ch, "\r")) return("\\r")
      if (identical(ch, "\t")) return("\\t")
      sprintf("\\u%04x", code)
    }, character(1))
    return(paste0("\"", paste(escaped, collapse = ""), "\""))
  }
  if (is.list(value)) {
    if (!is.null(names(value))) {
      parts <- vapply(names(value), function(key) {
        paste0(json_encode(key), ":", json_encode(value[[key]]))
      }, character(1))
      return(paste0("{", paste(parts, collapse = ","), "}"))
    }
    parts <- vapply(value, json_encode, character(1))
    return(paste0("[", paste(parts, collapse = ","), "]"))
  }
  stop("cannot encode value")
}

json_get <- function(node, key, default = NULL) {
  if (is.list(node) && !is.null(names(node)) && key %in% names(node)) return(node[[key]])
  default
}

json_string <- function(node, key, default = NULL) {
  value <- json_get(node, key, default)
  if (is.character(value) && length(value) == 1L) return(value)
  default
}

json_bool <- function(node, key, default = FALSE) {
  value <- json_get(node, key, default)
  if (is.logical(value) && length(value) == 1L) return(value)
  default
}

json_int <- function(node, key, default = 0L) {
  value <- json_get(node, key, default)
  if (is.numeric(value) && length(value) == 1L && is.finite(value) &&
      value <= .Machine$integer.max && value >= (-.Machine$integer.max - 1)) {
    return(as.integer(round(value)))
  }
  as.integer(default)
}

json_array <- function(node, key) {
  value <- json_get(node, key, list())
  if (is.list(value) && is.null(names(value))) return(value)
  list()
}

json_equals <- function(left, right) {
  if (is_json_null(left) || is_json_null(right)) {
    return((is.null(left) || is_json_null(left)) && (is.null(right) || is_json_null(right)))
  }
  if (is.list(left) && is.list(right)) {
    left_named <- !is.null(names(left))
    right_named <- !is.null(names(right))
    if (left_named != right_named) return(FALSE)
    if (left_named) {
      if (length(left) != length(right)) return(FALSE)
      if (!setequal(names(left), names(right))) return(FALSE)
      for (key in names(left)) if (!json_equals(left[[key]], right[[key]])) return(FALSE)
      return(TRUE)
    }
    if (length(left) != length(right)) return(FALSE)
    return(all(vapply(seq_along(left), function(index) {
      json_equals(left[[index]], right[[index]])
    }, logical(1))))
  }
  if (is.logical(left) || is.logical(right)) {
    return(is.logical(left) && is.logical(right) && identical(left, right))
  }
  if (is.numeric(left) && is.numeric(right)) {
    if (length(left) != 1L || length(right) != 1L) return(length(left) == length(right) && all(left == right))
    return(isTRUE(left == right))
  }
  identical(left, right)
}
