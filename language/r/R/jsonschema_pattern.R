local({
  max_repeat <- 1000L
  max_depth <- 32L
  max_overlapping <- 3L
  word_chars <- "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
  space_chars <- " \t\n\f\r"
  word_boundary <- "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))"
  non_word_boundary <- "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))"
  class_punctuation <- c(91L, 93L, 92L, 94L, 45L)
  outside_punctuation <- c(46L, 91L, 93L, 123L, 125L, 40L, 41L, 42L, 43L,
                           63L, 94L, 36L, 124L, 92L)
  charset_empty <- function() list(bits = rep(FALSE, 256L), non_ascii = FALSE)
  charset_single_code <- function(code) {
    bits <- rep(FALSE, 256L)
    if (code < 256L) {
      bits[code + 1L] <- TRUE
      return(list(bits = bits, non_ascii = FALSE))
    }
    list(bits = bits, non_ascii = TRUE)
  }
  charset_subset <- function(codes, negated = FALSE) {
    bits <- rep(FALSE, 256L)
    bits[codes + 1L] <- TRUE
    if (negated) bits <- !bits
    list(bits = bits, non_ascii = negated)
  }
  charset_dot <- function() {
    bits <- rep(TRUE, 256L)
    bits[11L] <- FALSE
    list(bits = bits, non_ascii = TRUE)
  }
  charset_union <- function(target, source) {
    target$bits <- target$bits | source$bits
    target$non_ascii <- target$non_ascii || source$non_ascii
    target
  }
  charset_copy <- function(source) {
    list(bits = source$bits, non_ascii = source$non_ascii)
  }
  charset_overlaps <- function(left, right) {
    if (left$non_ascii && right$non_ascii) return(TRUE)
    any(left$bits & right$bits)
  }
  charset_is_empty <- function(source) {
    !source$non_ascii && !any(source$bits)
  }
  atom_new <- function(charset, nullable = FALSE) {
    list(
      charset = charset,
      first = charset,
      nullable = nullable,
      has_variable = FALSE,
      inner_overlap = FALSE,
      ambiguous = FALSE,
      active = NULL,
      overlap_count = 0L,
      group = FALSE
    )
  }
  group_new <- function() {
    state <- new.env(parent = emptyenv())
    state$first <- charset_empty()
    state$branch_first <- charset_empty()
    state$all_chars <- charset_empty()
    state$nullable <- TRUE
    state$any_nullable <- FALSE
    state$has_alternation <- FALSE
    state$ambiguous <- FALSE
    state$has_variable <- FALSE
    state$inner_overlap <- FALSE
    state$active <- charset_empty()
    state$overlap_count <- 0L
    state
  }
  group_end_branch <- function(state) {
    if (state$nullable) state$any_nullable <- TRUE
    state$first <- charset_union(state$first, state$branch_first)
    invisible(state)
  }
  group_note_branch_first <- function(state, chars) {
    if (!state$nullable) return(invisible(state))
    if (state$has_alternation && charset_overlaps(state$first, chars)) {
      state$ambiguous <- TRUE
    }
    state$branch_first <- charset_union(state$branch_first, chars)
    invisible(state)
  }
  group_add_unquantified <- function(state, atom) {
    group_note_branch_first(state, atom$first)
    state$all_chars <- charset_union(state$all_chars, atom$charset)
    state$has_variable <- state$has_variable || atom$has_variable
    if (!is.null(atom$active)) {
      atom_active <- atom$active$chars
      atom_count <- atom$active$count
      if (!atom$nullable && !charset_overlaps(state$active, atom$first)) {
        state$active <- charset_copy(atom_active)
        state$overlap_count <- atom_count
      } else if (charset_overlaps(state$active, atom_active)) {
        state$active <- charset_union(state$active, atom_active)
        state$overlap_count <- max(state$overlap_count, atom_count)
      } else if (!charset_is_empty(atom_active)) {
        state$active <- charset_copy(atom_active)
        state$overlap_count <- atom_count
      }
      if (state$overlap_count > max_overlapping) {
        stop("excessive overlapping variable quantifiers", call. = FALSE)
      }
    } else if (!atom$nullable && !charset_overlaps(state$active, atom$first)) {
      state$active <- charset_empty()
      state$overlap_count <- 0L
    }
    state$nullable <- atom$nullable
    invisible(state)
  }
  group_add_variable <- function(state, atom) {
    if (atom$group) {
      if (atom$nullable) stop("quantified group can match empty", call. = FALSE)
      if (atom$has_variable && atom$inner_overlap) {
        stop("nested overlapping variable quantifiers are unsupported", call. = FALSE)
      }
      if (atom$ambiguous) stop("ambiguous quantified alternation is unsupported", call. = FALSE)
    }
    chars <- if (atom$group && atom$has_variable) atom$first else atom$charset
    group_note_branch_first(state, chars)
    state$all_chars <- charset_union(state$all_chars, atom$charset)
    state$has_variable <- TRUE
    state$inner_overlap <- state$inner_overlap || charset_overlaps(state$branch_first, chars)
    if (atom$group && atom$has_variable && !charset_overlaps(state$active, chars)) {
      state$active <- charset_empty()
      state$overlap_count <- 0L
    }
    if (charset_overlaps(state$active, chars)) {
      state$active <- charset_union(state$active, chars)
      state$overlap_count <- state$overlap_count + 1L
    } else {
      state$active <- charset_copy(chars)
      state$overlap_count <- 1L
    }
    if (state$overlap_count > max_overlapping) {
      stop("excessive overlapping variable quantifiers", call. = FALSE)
    }
    state$nullable <- FALSE
    invisible(state)
  }
  group_finish <- function(state) {
    group_end_branch(state)
    list(
      charset = state$all_chars,
      first = state$first,
      nullable = state$any_nullable,
      has_variable = state$has_variable,
      inner_overlap = state$inner_overlap,
      ambiguous = state$ambiguous,
      active = list(chars = state$active, count = state$overlap_count),
      overlap_count = state$overlap_count,
      group = TRUE
    )
  }
  literal_token <- function(code, in_class = FALSE) {
    if (code == 10L) return("\\n")
    if (code == 13L) return("\\r")
    if (code == 9L) return("\\t")
    if (code == 12L) return("\\f")
    if (code == 0L) return("\\x00")
    if (code < 32L || code == 127L) return(sprintf("\\x%02x", code))
    ch <- intToUtf8(code)
    if (in_class) {
      if (code %in% class_punctuation) return(paste0("\\", ch))
      return(ch)
    }
    if (code %in% outside_punctuation) return(paste0("\\", ch))
    ch
  }
  class_literal_token <- function(code) literal_token(code, in_class = TRUE)
  parse_repeat <- function(codes) {
    if (length(codes) == 0L) stop("invalid repeat count", call. = FALSE)
    while (length(codes) > 0L && codes[1L] == 48L) codes <- codes[-1L]
    if (length(codes) == 0L) return(0L)
    if (length(codes) > 4L) stop(sprintf("repeat count exceeds %d", max_repeat), call. = FALSE)
    value <- 0L
    for (code in codes) value <- value * 10L + (code - 48L)
    value
  }
  translate_quantifier <- function(p, index) {
    n <- length(p)
    cursor <- index + 1L
    start_min <- cursor
    while (cursor <= n && p[cursor] >= 48L && p[cursor] <= 57L) cursor <- cursor + 1L
    if (cursor == start_min) stop("invalid '{' quantifier", call. = FALSE)
    minimum <- parse_repeat(p[start_min:(cursor - 1L)])
    maximum <- minimum
    if (cursor <= n && p[cursor] == 44L) {
      cursor <- cursor + 1L
      start_max <- cursor
      while (cursor <= n && p[cursor] >= 48L && p[cursor] <= 57L) cursor <- cursor + 1L
      maximum <- if (cursor > start_max) parse_repeat(p[start_max:(cursor - 1L)]) else NULL
    }
    if (cursor > n || p[cursor] != 125L) stop("unterminated '{' quantifier", call. = FALSE)
    if (minimum > max_repeat || (!is.null(maximum) && maximum > max_repeat)) {
      stop(sprintf("repeat count exceeds %d", max_repeat), call. = FALSE)
    }
    if (!is.null(maximum) && maximum < minimum) stop("invalid repeat range", call. = FALSE)
    list(
      text = intToUtf8(p[index:cursor]),
      next_index = cursor + 1L,
      minimum = minimum,
      maximum = maximum
    )
  }
  translate_escape <- function(p, index, in_class) {
    n <- length(p)
    if (index + 1L > n) stop("trailing backslash", call. = FALSE)
    code <- p[index + 1L]
    next_index <- index + 2L
    shorthand <- switch(
      intToUtf8(code),
      d = list(outside = "[0-9]", inside = "0-9", chars = "0123456789", negated = FALSE),
      D = list(outside = "[^0-9]", inside = NULL, chars = "0123456789", negated = TRUE),
      w = list(outside = "[A-Za-z0-9_]", inside = "A-Za-z0-9_", chars = word_chars, negated = FALSE),
      W = list(outside = "[^A-Za-z0-9_]", inside = NULL, chars = word_chars, negated = TRUE),
      s = list(outside = "[ \\t\\n\\f\\r]", inside = " \\t\\n\\f\\r", chars = space_chars, negated = FALSE),
      S = list(outside = "[^ \\t\\n\\f\\r]", inside = NULL, chars = space_chars, negated = TRUE),
      NULL
    )
    if (!is.null(shorthand)) {
      if (in_class && is.null(shorthand$inside)) {
        stop(
          paste0("unsupported negated shorthand '\\", intToUtf8(code), "' inside character class"),
          call. = FALSE
        )
      }
      text <- if (in_class) shorthand$inside else shorthand$outside
      charset <- charset_subset(utf8ToInt(shorthand$chars), shorthand$negated)
      return(list(text = text, next_index = next_index, charset = charset,
                  single_code = NULL, boundary = FALSE))
    }
    if (code == 98L || code == 66L) {
      if (in_class) stop("word boundary inside class unsupported", call. = FALSE)
      return(list(
        text = if (code == 98L) word_boundary else non_word_boundary,
        next_index = next_index,
        charset = charset_empty(),
        single_code = NULL,
        boundary = TRUE
      ))
    }
    simple <- switch(
      intToUtf8(code),
      n = list(text = "\\n", code = 10L),
      r = list(text = "\\r", code = 13L),
      t = list(text = "\\t", code = 9L),
      f = list(text = "\\f", code = 12L),
      NULL
    )
    if (!is.null(simple)) {
      return(list(text = simple$text, next_index = next_index,
                  charset = charset_single_code(simple$code),
                  single_code = simple$code, boundary = FALSE))
    }
    if (code == 120L) {
      if (index + 3L > n) stop("invalid hex escape", call. = FALSE)
      digits <- p[(index + 2L):(index + 3L)]
      valid <- (digits >= 48L & digits <= 57L) |
        (digits >= 65L & digits <= 70L) |
        (digits >= 97L & digits <= 102L)
      if (!all(valid)) stop("invalid hex escape", call. = FALSE)
      hex <- intToUtf8(digits)
      value <- strtoi(hex, 16L)
      return(list(text = paste0("\\x", hex), next_index = index + 4L,
                  charset = charset_single_code(value),
                  single_code = value, boundary = FALSE))
    }
    if ((code >= 48L && code <= 57L) ||
        (code >= 65L && code <= 90L) ||
        (code >= 97L && code <= 122L) ||
        code == 95L || code > 127L || code < 32L) {
      stop(paste0("unsupported regex escape '\\", intToUtf8(code), "'"), call. = FALSE)
    }
    ch <- intToUtf8(code)
    punctuation <- if (in_class) class_punctuation else outside_punctuation
    text <- if (code %in% punctuation) paste0("\\", ch) else ch
    list(text = text, next_index = next_index, charset = charset_single_code(code),
         single_code = code, boundary = FALSE)
  }
  translate_class <- function(p, start) {
    n <- length(p)
    out <- "["
    cursor <- start + 1L
    negated <- cursor <= n && p[cursor] == 94L
    if (negated) {
      out <- paste0(out, "^")
      cursor <- cursor + 1L
    }
    content <- FALSE
    accumulated <- charset_empty()
    previous <- NULL
    while (cursor <= n) {
      code <- p[cursor]
      if (code == 93L) {
        if (!content) stop("empty character class or unescaped ']'", call. = FALSE)
        out <- paste0(out, "]")
        if (negated) {
          accumulated$bits <- !accumulated$bits
          accumulated$non_ascii <- TRUE
        }
        return(list(text = out, next_index = cursor + 1L, charset = accumulated))
      }
      if (code == 45L && !is.null(previous) && cursor + 1L <= n && p[cursor + 1L] != 93L) {
        high_code <- p[cursor + 1L]
        if (high_code == 92L) {
          escaped <- translate_escape(p, cursor + 1L, TRUE)
          if (is.null(escaped$single_code)) {
            stop("unsupported character class range", call. = FALSE)
          }
          high_code <- escaped$single_code
          high_text <- escaped$text
          cursor <- escaped$next_index
        } else {
          high_code <- high_code
          high_text <- class_literal_token(high_code)
          cursor <- cursor + 2L
        }
        if (is.null(previous$code)) stop("unsupported character class range", call. = FALSE)
        low_code <- previous$code
        if (high_code < low_code) stop("invalid character class range", call. = FALSE)
        out <- paste0(out, "-", high_text)
        if (low_code <= 255L) {
          high_ascii <- min(high_code, 255L)
          accumulated$bits[(low_code + 1L):(high_ascii + 1L)] <- TRUE
        }
        if (high_code > 255L) accumulated$non_ascii <- TRUE
        previous <- NULL
        content <- TRUE
        next
      }
      if (code == 92L) {
        atom <- translate_escape(p, cursor, TRUE)
        atom_text <- atom$text
        atom_charset <- atom$charset
        atom_code <- atom$single_code
        cursor <- atom$next_index
      } else if (code == 91L) {
        atom_text <- "\\["
        atom_charset <- charset_single_code(91L)
        atom_code <- 91L
        cursor <- cursor + 1L
      } else {
        atom_text <- class_literal_token(code)
        atom_charset <- charset_single_code(code)
        atom_code <- code
        cursor <- cursor + 1L
      }
      out <- paste0(out, atom_text)
      accumulated <- charset_union(accumulated, atom_charset)
      previous <- list(code = atom_code)
      content <- TRUE
    }
    stop("unterminated character class", call. = FALSE)
  }
  translate_pattern <- function(pattern) {
    p <- utf8ToInt(enc2utf8(pattern))
    if (anyNA(p)) stop("invalid UTF-8 pattern", call. = FALSE)
    n <- length(p)
    out <- character()
    index <- 1L
    stack <- list(group_new())
    last_atom <- NULL
    flush_atom <- function() {
      if (!is.null(last_atom)) {
        group_add_unquantified(stack[[length(stack)]], last_atom)
        last_atom <<- NULL
      }
    }
    while (index <= n) {
      code <- p[index]
      if (code == 92L) {
        flush_atom()
        escaped <- translate_escape(p, index, FALSE)
        out <- c(out, escaped$text)
        index <- escaped$next_index
        last_atom <- atom_new(escaped$charset, nullable = escaped$boundary)
      } else if (code == 91L) {
        flush_atom()
        translated <- translate_class(p, index)
        out <- c(out, translated$text)
        index <- translated$next_index
        last_atom <- atom_new(translated$charset)
      } else if (code == 40L) {
        flush_atom()
        if (length(stack) >= max_depth) {
          stop(sprintf("group nesting exceeds %d", max_depth), call. = FALSE)
        }
        if (index + 2L <= n && p[index + 1L] == 63L && p[index + 2L] == 58L) {
          out <- c(out, "(?:")
          index <- index + 3L
        } else if (index + 1L <= n && p[index + 1L] == 63L) {
          stop("unsupported regex syntax: '(?' construct", call. = FALSE)
        } else {
          out <- c(out, "(")
          index <- index + 1L
        }
        stack[[length(stack) + 1L]] <- group_new()
      } else if (code == 41L) {
        if (length(stack) == 1L) stop("unbalanced ')'", call. = FALSE)
        flush_atom()
        state <- stack[[length(stack)]]
        stack <- stack[-length(stack)]
        finished <- group_finish(state)
        out <- c(out, ")")
        index <- index + 1L
        last_atom <- finished
      } else if (code == 124L) {
        flush_atom()
        out <- c(out, "|")
        state <- stack[[length(stack)]]
        group_end_branch(state)
        state$has_alternation <- TRUE
        if (state$nullable) state$ambiguous <- TRUE
        state$branch_first <- charset_empty()
        state$nullable <- TRUE
        state$active <- charset_empty()
        state$overlap_count <- 0L
        index <- index + 1L
      } else if (code == 42L || code == 43L || code == 63L) {
        if (is.null(last_atom)) stop("quantifier has no target", call. = FALSE)
        out <- c(out, intToUtf8(code))
        index <- index + 1L
        if (index <= n && p[index] == 63L) {
          out <- c(out, "?")
          index <- index + 1L
        } else if (index <= n && p[index] == 43L) {
          stop("possessive quantifiers are unsupported", call. = FALSE)
        }
        state <- stack[[length(stack)]]
        if (code == 63L) {
          last_atom$nullable <- TRUE
          group_add_unquantified(state, last_atom)
        } else {
          group_add_variable(state, last_atom)
        }
        last_atom <- NULL
      } else if (code == 123L) {
        if (is.null(last_atom)) stop("quantifier has no target", call. = FALSE)
        quantifier <- translate_quantifier(p, index)
        out <- c(out, quantifier$text)
        index <- quantifier$next_index
        if (index <= n && p[index] == 63L) {
          out <- c(out, "?")
          index <- index + 1L
        } else if (index <= n && p[index] == 43L) {
          stop("possessive quantifiers are unsupported", call. = FALSE)
        }
        state <- stack[[length(stack)]]
        if (!is.null(quantifier$maximum) && quantifier$maximum <= 1L) {
          if (quantifier$minimum == 0L) last_atom$nullable <- TRUE
          group_add_unquantified(state, last_atom)
        } else {
          group_add_variable(state, last_atom)
        }
        last_atom <- NULL
      } else if (code == 94L) {
        flush_atom()
        out <- c(out, "\\A")
        index <- index + 1L
      } else if (code == 36L) {
        flush_atom()
        out <- c(out, "\\z")
        index <- index + 1L
      } else if (code == 46L) {
        flush_atom()
        out <- c(out, "[^\\n]")
        index <- index + 1L
        last_atom <- atom_new(charset_dot())
      } else if (code == 93L) {
        stop("unmatched ']'", call. = FALSE)
      } else {
        flush_atom()
        out <- c(out, literal_token(code, in_class = FALSE))
        index <- index + 1L
        last_atom <- atom_new(charset_single_code(code))
      }
    }
    flush_atom()
    if (length(stack) != 1L) stop("unbalanced '('", call. = FALSE)
    enc2utf8(paste0(out, collapse = ""))
  }
  assign(".praxo_pattern_compile", translate_pattern, envir = parent.env(environment()))
})
