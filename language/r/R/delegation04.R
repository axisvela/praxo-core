delegation04_integer <- function(value) {
  is.numeric(value) && length(value) == 1L && !is.na(value) &&
    is.finite(value) && value >= 0 && value <= 2147483647 && value == floor(value)
}

governed_delegation <- function(root, policy = NULL, max_queue = 64L) {
  units <- c("childRuns", "modelCalls", "toolCalls")
  if (!delegation04_integer(root$maxDepth) ||
      !is.list(root$limits) || !setequal(names(root$limits), units) ||
      anyDuplicated(names(root$limits)) ||
      !all(vapply(root$limits, delegation04_integer, logical(1))) ||
      !delegation04_integer(max_queue) || max_queue < 1 ||
      (!is.null(policy) && !is.function(policy))) {
    praxo_error("AGENT_INVALID_OPTIONS", "invalid delegation root")
  }
  limits <- root$limits
  max_depth <- root$maxDepth
  consumed <- setNames(as.list(rep(0, 3)), units)
  reservations <- list()
  used <- character()
  sequence <- 0L
  effects <- 0L
  root_handle <- new.env(parent = emptyenv())
  nodes <- list(list(handle = root_handle, id = "root", parent = NULL, depth = 0,
                     tools = intersect(unlist(root$tools), unlist(root$ceiling)),
                     delegable = unlist(root$delegable),
                     denied = unlist(root$deniedTools), policyError = isTRUE(root$policyError),
                     cancelled = FALSE, policies = if (is.null(policy)) list() else list(policy),
                     state = "root", runner = NULL, entries = 0L, result = NULL))
  queue <- list()
  find <- function(handle) {
    for (i in seq_along(nodes)) if (identical(nodes[[i]]$handle, handle)) return(i)
    NA_integer_
  }
  available <- function(unit) {
    active <- sum(vapply(reservations, function(item) identical(item$unit, unit), logical(1)))
    consumed[[unit]] + active < limits[[unit]]
  }
  authorize <- function(handle, unit, tool = NULL) {
    i <- find(handle)
    if (is.na(i)) return("parent-denied")
    node <- nodes[[i]]
    if (node$cancelled) return("cancelled")
    if (!(unit %in% c("modelCalls", "toolCalls"))) return("unit-denied")
    if (unit == "toolCalls" && !(tool %in% node$tools)) return("scope-denied")
    if (node$policyError) return("policy-error")
    if (unit == "toolCalls" && tool %in% node$denied) return("policy-denied")
    "allowed"
  }
  reserve <- function(handle, unit, tool = NULL, reservation = NULL) {
    reason <- authorize(handle, unit, tool)
    if (reason != "allowed") return(reason)
    if (is.null(reservation)) {
      sequence <<- sequence + 1L
      reservation <- paste0(".call-", sequence)
    }
    if (!is.character(reservation) || length(reservation) != 1L ||
        !nzchar(reservation) || reservation %in% used) return("reservation-denied")
    if (!available(unit)) return("budget-denied")
    used <<- c(used, reservation)
    reservations[[reservation]] <<- list(handle = handle, unit = unit, tool = tool)
    "reserved"
  }
  dispatch <- function(reservation) {
    value <- reservations[[reservation]]
    if (is.null(value)) return("reservation-denied")
    reservations[[reservation]] <<- NULL
    reason <- authorize(value$handle, value$unit, value$tool)
    if (reason != "allowed") return(reason)
    consumed[[value$unit]] <<- consumed[[value$unit]] + 1
    if (value$unit == "toolCalls") effects <<- effects + 1L
    "dispatched"
  }
  call <- function(handle, unit, tool = NULL) {
    sequence <<- sequence + 1L
    id <- paste0(".call-", sequence)
    reason <- reserve(handle, unit, tool, id)
    if (reason == "reserved") dispatch(id) else reason
  }
  launch <- function(parent, request, runner = NULL, child_policy = NULL) {
    reject <- function(reason) list(reason = reason, handle = NULL)
    if (length(intersect(names(request),
                         c("depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy")))) {
      return(reject("reset-denied"))
    }
    i <- find(parent)
    if (is.na(i)) return(reject("parent-denied"))
    p <- nodes[[i]]
    if (p$cancelled) return(reject("cancelled"))
    id <- request$id
    if (!is.character(id) || length(id) != 1L || !nzchar(id) ||
        id %in% vapply(nodes, function(n) n$id, character(1))) {
      return(reject("identity-denied"))
    }
    if (p$depth + 1 > max_depth) return(reject("depth-denied"))
    tools <- unlist(request$tools, use.names = FALSE) %||% character()
    if (!is.character(tools) || !all(tools %in% intersect(p$tools, p$delegable))) {
      return(reject("scope-denied"))
    }
    if (!is.null(child_policy) && !is.function(child_policy)) return(reject("policy-error"))
    if (!available("childRuns") || length(queue) >= max_queue) return(reject("budget-denied"))
    handle <- new.env(parent = emptyenv())
    consumed$childRuns <<- consumed$childRuns + 1
    nodes[[length(nodes) + 1L]] <<- list(
      handle = handle, id = id, parent = parent, depth = p$depth + 1,
      tools = tools, delegable = intersect(tools, p$delegable),
      denied = union(p$denied, unlist(request$deniedTools)),
      policyError = p$policyError, cancelled = FALSE,
      policies = c(p$policies, if (is.null(child_policy)) list() else list(child_policy)),
      runner = runner, state = "queued", entries = 0L, result = NULL)
    queue[[length(queue) + 1L]] <<- handle
    list(reason = "admitted", handle = handle)
  }
  cancel <- function(handle) {
    i <- find(handle)
    if (is.na(i)) return("parent-denied")
    pending <- list(handle)
    while (length(pending)) {
      current <- pending[[1L]]
      pending <- pending[-1L]
      for (j in seq_along(nodes)) {
        if (identical(nodes[[j]]$parent, current)) pending[[length(pending) + 1L]] <- nodes[[j]]$handle
      }
      j <- find(current)
      nodes[[j]]$cancelled <<- TRUE
      if (nodes[[j]]$state == "queued") {
        nodes[[j]]$state <<- "cancelled"
        nodes[[j]]$result <<- NULL
      }
    }
    queue <<- Filter(function(item) {
      k <- find(item)
      !is.na(k) && !nodes[[k]]$cancelled
    }, queue)
    reservations <<- Filter(function(r) !nodes[[find(r$handle)]]$cancelled, reservations)
    "cancelled"
  }
  next_task <- function() {
    if (!length(queue)) return(FALSE)
    handle <- queue[[1L]]
    queue <<- queue[-1L]
    i <- find(handle)
    if (nodes[[i]]$state != "queued") return(TRUE)
    nodes[[i]]$state <<- "running"
    nodes[[i]]$entries <<- nodes[[i]]$entries + 1L
    result <- tryCatch({
      runner <- nodes[[i]]$runner
      if (!is.function(runner)) praxo_error("AGENT_INVALID_OPTIONS", "runner required")
      runner(handle)
    }, error = function(error) error)
    if (nodes[[i]]$cancelled) {
      nodes[[i]]$state <<- "cancelled"
      nodes[[i]]$result <<- NULL
    } else {
      nodes[[i]]$result <<- result
      nodes[[i]]$state <<- if (inherits(result, "error")) "failed" else "completed"
    }
    TRUE
  }
  context <- function(handle) {
    i <- find(handle)
    if (is.na(i)) praxo_error("AGENT_INVALID_OPTIONS", "unknown delegation handle")
    n <- nodes[[i]]
    list(tools = n$tools, policies = n$policies, cancelled = n$cancelled,
         denied = n$denied, policyError = n$policyError, depth = n$depth)
  }
  list(root = root_handle, launch = launch, reserve = reserve, dispatch = dispatch,
       call = call, cancel = cancel, context = context, next_task = next_task,
       drain = function() { while (next_task()) {} ; invisible(NULL) },
       release = function(id) {
         if (is.null(reservations[[id]])) return("reservation-denied")
         reservations[[id]] <<- NULL
         "released"
       },
       status = function(handle) {
         i <- find(handle)
         if (is.na(i)) return(NULL)
         n <- nodes[[i]]
         list(state = n$state, entries = n$entries, result = n$result)
       },
       snapshot = function() list(consumed = consumed, effects = effects))
}
