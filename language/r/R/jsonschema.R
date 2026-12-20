if (!exists(".praxo_pattern_compile", mode = "function")) {
  local({
    source_file <- tryCatch(sys.frame(1)$ofile, error = function(error) NULL)
    if (is.character(source_file) && length(source_file) == 1L && nzchar(source_file)) {
      pattern_file <- file.path(dirname(source_file), "jsonschema_pattern.R")
      if (file.exists(pattern_file)) source(pattern_file, local = FALSE)
    }
  })
}

local({
  validate_shape <- function(schema) {
    if (is.null(schema) || is_json_null(schema)) return(invisible(NULL))
    if (!is.list(schema) || is.null(names(schema))) {
      stop("schema must be an object", call. = FALSE)
    }
    for (keyword in c("type", "pattern", "description")) {
      value <- json_get(schema, keyword, NULL)
      if (!is.null(value) && !is_json_null(value) &&
          !(is.character(value) && length(value) == 1L && !is.na(value))) {
        stop(paste0("invalid schema ", keyword), call. = FALSE)
      }
    }
    properties <- json_get(schema, "properties", NULL)
    if (!is.null(properties) && !is_json_null(properties)) {
      if (!is.list(properties) || is.null(names(properties))) {
        stop("invalid schema properties", call. = FALSE)
      }
      for (name in names(properties)) {
        child <- properties[[name]]
        if (!is.null(child) && !is_json_null(child)) {
          if (!is.list(child) || is.null(names(child))) {
            stop("invalid schema property", call. = FALSE)
          }
          validate_shape(child)
        }
      }
    }
    items <- json_get(schema, "items", NULL)
    if (!is.null(items) && !is_json_null(items)) {
      if (!is.list(items) || is.null(names(items))) {
        stop("invalid schema items", call. = FALSE)
      }
      validate_shape(items)
    }
    required <- json_get(schema, "required", NULL)
    if (!is.null(required) && !is_json_null(required)) {
      if (!is.list(required) || !is.null(names(required))) {
        stop("invalid schema required", call. = FALSE)
      }
      for (item in required) {
        if (!(is.character(item) && length(item) == 1L && !is.na(item))) {
          stop("invalid schema required", call. = FALSE)
        }
      }
    }
    enum_values <- json_get(schema, "enum", NULL)
    if (!is.null(enum_values) && !is_json_null(enum_values)) {
      if (!is.list(enum_values) || !is.null(names(enum_values))) {
        stop("invalid schema enum", call. = FALSE)
      }
    }
    for (keyword in c("minLength", "maxLength")) {
      value <- json_get(schema, keyword, NULL)
      if (!is.null(value) && !is_json_null(value)) {
        if (!is.numeric(value) || length(value) != 1L || is.na(value) ||
            !is.finite(value) || value != floor(value)) {
          stop(paste0("invalid schema ", keyword), call. = FALSE)
        }
      }
    }
    for (keyword in c("minimum", "maximum")) {
      value <- json_get(schema, keyword, NULL)
      if (!is.null(value) && !is_json_null(value)) {
        if (!is.numeric(value) || length(value) != 1L || is.na(value) ||
            !is.finite(value)) {
          stop(paste0("invalid schema ", keyword), call. = FALSE)
        }
      }
    }
    invisible(NULL)
  }
  assign(".praxo_schema_validate_shape", validate_shape, envir = parent.env(environment()))
})

schema_validate <- function(schema, data) {
  .praxo_schema_validate_shape(schema)
  errors <- list()
  errors <- schema_visit(schema, data, "$", errors)
  errors
}

schema_add <- function(errors, path, message) {
  errors[[length(errors) + 1L]] <- list(path = path, message = message)
  errors
}

schema_visit <- function(schema, data, path, errors) {
  kind <- if (is.list(schema)) json_string(schema, "type", "") else ""
  if (is.null(data) || is_json_null(data)) {
    if (nzchar(kind)) {
      errors <- schema_add(errors, path, paste0("expected ", kind, ", got null"))
    } else {
      errors <- schema_enum(schema, data, path, errors)
    }
    return(errors)
  }
  if (kind == "object") return(schema_object(schema, data, path, errors))
  if (kind == "array") return(schema_array(schema, data, path, errors))
  if (kind == "string") return(schema_string(schema, data, path, errors))
  if (kind == "number" || kind == "integer") return(schema_number(schema, kind, data, path, errors))
  if (kind == "boolean") return(schema_boolean(schema, data, path, errors))
  if (!nzchar(kind)) return(schema_enum(schema, data, path, errors))
  errors
}

schema_object <- function(schema, data, path, errors) {
  if (!is.list(data) || is.null(names(data))) {
    return(schema_add(errors, path, "expected object"))
  }
  for (name in json_array(schema, "required")) {
    if (is.character(name) && !(name %in% names(data))) {
      errors <- schema_add(errors, paste0(path, ".", name), "required field missing")
    }
  }
  properties <- json_get(schema, "properties", list())
  if (is.list(properties) && !is.null(names(properties))) {
    for (name in names(properties)) {
      if (name %in% names(data) && is.list(properties[[name]])) {
        errors <- schema_visit(properties[[name]], data[[name]], paste0(path, ".", name), errors)
      }
    }
  }
  schema_enum(schema, data, path, errors)
}

schema_array <- function(schema, data, path, errors) {
  if (!is.list(data) || !is.null(names(data))) {
    return(schema_add(errors, path, "expected array"))
  }
  items <- json_get(schema, "items", list())
  if (is.list(items) && !is.null(names(items))) {
    for (index in seq_along(data)) {
      errors <- schema_visit(items, data[[index]], paste0(path, "[", index - 1L, "]"), errors)
    }
  }
  schema_enum(schema, data, path, errors)
}

schema_string <- function(schema, data, path, errors) {
  if (!is.character(data) || length(data) != 1L) {
    return(schema_add(errors, path, "expected string"))
  }
  count <- length(utf8ToInt(enc2utf8(data)))
  min <- json_int(schema, "minLength", 0L)
  max <- json_int(schema, "maxLength", 0L)
  if (min > 0L && count < min) errors <- schema_add(errors, path, paste0("min length ", min, ", got ", count))
  if (max > 0L && count > max) errors <- schema_add(errors, path, paste0("max length ", max, ", got ", count))
  pattern <- json_string(schema, "pattern", NULL)
  if (!is.null(pattern)) {
    compiled <- tryCatch(.praxo_pattern_compile(pattern), error = function(error) error)
    if (inherits(compiled, "error")) {
      errors <- schema_add(
        errors, path,
        paste0("invalid pattern '", pattern, "': ", conditionMessage(compiled))
      )
    } else {
      match_error <- NULL
      ok <- tryCatch(
        grepl(compiled, enc2utf8(data), perl = TRUE),
        error = function(error) {
          match_error <<- conditionMessage(error)
          FALSE
        }
      )
      if (!is.null(match_error)) {
        errors <- schema_add(
          errors, path,
          paste0("invalid pattern '", pattern, "': ", match_error)
        )
      } else if (!isTRUE(ok)) {
        errors <- schema_add(errors, path, paste0("pattern '", pattern, "' not matched"))
      }
    }
  }
  schema_enum(schema, data, path, errors)
}

schema_number <- function(schema, kind, data, path, errors) {
  if (!is.numeric(data) || length(data) != 1L) {
    return(schema_add(errors, path, "expected number"))
  }
  if (kind == "integer" && data != floor(data)) {
    return(schema_add(errors, path, paste0("expected integer, got ", data)))
  }
  errors <- schema_enum(schema, data, path, errors)
  minimum <- json_get(schema, "minimum", NULL)
  maximum <- json_get(schema, "maximum", NULL)
  if (is.numeric(minimum) && minimum != 0 && data < minimum) {
    errors <- schema_add(errors, path, "value below minimum")
  }
  if (is.numeric(maximum) && maximum != 0 && data > maximum) {
    errors <- schema_add(errors, path, "value above maximum")
  }
  errors
}

schema_boolean <- function(schema, data, path, errors) {
  if (!is.logical(data) || length(data) != 1L) {
    return(schema_add(errors, path, "expected boolean"))
  }
  schema_enum(schema, data, path, errors)
}

schema_enum <- function(schema, data, path, errors) {
  values <- json_get(schema, "enum", NULL)
  if (!is.list(values) || length(values) == 0L) return(errors)
  for (value in values) if (json_equals(value, data)) return(errors)
  schema_add(errors, path, "value not in enum")
}
