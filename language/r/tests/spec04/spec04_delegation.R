delegation_fixture <- fixture("delegation.json")
for (case in delegation_fixture$cases) {
  settings <- delegation_fixture$root
  for (name in names(case$root)) settings[[name]] <- case$root[[name]]
  manager <- governed_delegation(settings)
  handles <- list(root = manager$root)
  for (step in case$steps) {
    actual <- switch(step$op,
      launch = {
        trace_request <- step[setdiff(names(step), c("op", "parent", "expect"))]
        result <- manager$launch(handles[[step$parent]], trace_request)
        if (result$reason == "admitted") handles[[step$id]] <- result$handle
        result$reason
      },
      reserve = manager$reserve(handles[[step$id]], step$unit, step$tool, step$reservation),
      dispatch = manager$dispatch(step$reservation),
      release = manager$release(step$reservation),
      cancel = manager$cancel(handles[[step$id]]),
      call = manager$call(handles[[step$id]], step$unit, step$tool),
      stop("unknown trace operation"))
    check(identical(actual, step$expect), paste(case$id, step$op, actual, "!=", step$expect))
  }
  equal(manager$snapshot(), case$expect, paste(case$id, "ledger"))
}
root_settings <- function(child = 4, model = 8, tool = 4, depth = 2) {
  list(tools = list("read", "write"), ceiling = list("read", "write"),
       delegable = list("read"), maxDepth = depth,
       limits = list(childRuns = child, modelCalls = model, toolCalls = tool))
}
agent_options <- function(state, policy = allow, fail_model = FALSE,
                           before_tool = NULL, decision = NULL) {
  index <- 0L
  model <- function(request) {
    state$model <- state$model + 1L
    if (fail_model) stop("model failure")
    index <<- index + 1L
    if (index == 1L) response(message("assistant", tool_calls = list(tool_call("call", "read", list(value = "original")))))
    else response(message("assistant", "done"))
  }
  candidate_options(model, scope = c("read", "write"), policy = policy,
    tools = lapply(c("read", "write"), function(name) {
      list(name = name, invoke = function(arguments) {
        state$tool <- state$tool + 1L
        arguments
      })
    }), middleware = if (is.null(before_tool)) list() else list(list(before_tool = before_tool)),
    interrupt_on = if (is.null(decision)) character() else "read",
    on_interrupt_decision = decision)
}
new_effects <- function() list2env(list(model = 0L, tool = 0L), parent = emptyenv())
submit_agent <- function(manager, id, state, parent = manager$root,
                          tools = list("read"), ...) {
  delegation04_submit(manager, parent, list(id = id, tools = tools),
                       agent_options(state, ...), "go")
}
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(child = 2, model = 4, tool = 2), policy = allow)
  a <- submit_agent(manager, "a", state)
  b <- submit_agent(manager, "b", state, parent = a$handle)
  check(a$reason == "admitted" && b$reason == "admitted", "real Agent admission")
  manager$drain()
  check(manager$status(a$handle)$state == "completed" &&
        manager$status(b$handle)$state == "completed", paste("real Agent completion",
          paste(capture.output(str(manager$status(a$handle))), collapse = " "),
          paste(capture.output(str(manager$status(b$handle))), collapse = " ")))
  equal(manager$snapshot()$consumed, list(childRuns = 2, modelCalls = 4, toolCalls = 2), "shared real ledger")
  check(state$model == 4L && state$tool == 2L, "shared real effects")
  check(submit_agent(manager, "exhausted", state)$reason == "budget-denied", "exhausted child admission")
  manager$drain()
  check(state$model == 4L && state$tool == 2L, "no extra exhausted effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = deny_tool)
  child <- submit_agent(manager, "child", state, policy = allow)
  manager$drain()
  result <- manager$status(child$handle)
  check(result$state == "failed" && result$result$code == "AGENT_POLICY_DENIED", "parent deny wins")
  check(state$model == 1L && state$tool == 0L, "parent deny zero tool effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = function(action) stop("parent backend error"))
  child <- submit_agent(manager, "child", state)
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_POLICY_FAILED", "parent policy error")
  check(state$model == 0L && state$tool == 0L, "parent error zero effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  widened <- submit_agent(manager, "wide", state, tools = list("write"))
  check(widened$reason == "scope-denied", "real scope widening")
  child <- submit_agent(manager, "empty", state, tools = list())
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_TOOL_NOT_ALLOWED", "empty child scope")
  check(state$model == 1L && state$tool == 0L, "empty scope zero tool effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  child <- submit_agent(manager, "renamed", state, before_tool = function(call) {
    call$name <- "write"; call
  })
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_TOOL_NOT_ALLOWED", "final child target scope")
  check(state$tool == 0L, "final renamed zero effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = function(action) {
    list(allowed = action$kind != "tool.invoke" || action$arguments$value == "original",
         reason = "edited value denied")
  })
  child <- submit_agent(manager, "edit", state, decision = function(request) {
    interrupt_decision("edit", list(value = "blocked"))
  })
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_POLICY_DENIED" && state$tool == 0L,
        "inherited final argument authorization")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(model = 1), policy = allow)
  a <- submit_agent(manager, "failed", state, fail_model = TRUE)
  b <- submit_agent(manager, "sibling", state)
  manager$drain()
  check(manager$status(a$handle)$state == "failed", "real child failure")
  check(manager$status(b$handle)$result$code == "AGENT_MODEL_CALL_LIMIT", "failed model not refunded")
  check(state$model == 1L && state$tool == 0L, "failed model sibling no effect")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(tool = 1), policy = allow)
  a <- submit_agent(manager, "a", state)
  b <- submit_agent(manager, "b", state)
  manager$drain()
  check(manager$status(a$handle)$state == "completed", "bounded successful child")
  check(manager$status(b$handle)$result$code == "AGENT_TOOL_CALL_LIMIT", "shared exhausted tool")
  check(state$model == 3L && state$tool == 1L, "tool exhaustion exact effects")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  a <- submit_agent(manager, "a", state)
  b <- submit_agent(manager, "b", state, parent = a$handle)
  manager$cancel(a$handle)
  manager$drain()
  check(manager$status(a$handle)$state == "cancelled" &&
        manager$status(b$handle)$state == "cancelled", "queued descendant cancellation")
  check(manager$status(a$handle)$entries == 0L &&
        manager$status(b$handle)$entries == 0L && state$model == 0L, "queued runner zero entry")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(child = 4, model = 4, tool = 2),
                                 policy = allow, max_queue = 1L)
  first <- submit_agent(manager, "capacity-first", state)
  blocked <- submit_agent(manager, "capacity-blocked", state)
  check(first$reason == "admitted" && blocked$reason == "budget-denied",
        "queue full rejected before queued cancellation")
  check(manager$cancel(first$handle) == "cancelled", "queued cancel accepted")
  check(manager$status(first$handle)$state == "cancelled" &&
        manager$status(first$handle)$entries == 0L,
        "queued cancel terminal without runner entry")
  third <- submit_agent(manager, "capacity-third", state)
  check(third$reason == "admitted", "queued cancel releases queue capacity")
  manager$drain()
  check(manager$status(first$handle)$state == "cancelled" &&
        manager$status(first$handle)$entries == 0L,
        "queued cancelled task never entered runner")
  check(manager$status(third$handle)$state == "completed" &&
        state$model == 2L && state$tool == 1L,
        "replacement queued task completed")
  equal(manager$snapshot()$consumed, list(childRuns = 2, modelCalls = 2, toolCalls = 1),
        "queued cancel keeps admission budget")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  options <- agent_options(state)
  original_model <- options$model
  observed_state <- NULL
  child <- NULL
  options$model <- function(request) {
    manager$cancel(child$handle)
    observed_state <<- manager$status(child$handle)$state
    original_model(request)
  }
  child <- delegation04_submit(manager, manager$root, list(id = "running", tools = list("read")), options, "go")
  manager$drain()
  result <- manager$status(child$handle)
  check(identical(observed_state, "running"), "running cancel not terminal before runner exit")
  check(result$state == "cancelled" && is.null(result$result) && result$entries == 1L,
        "running cancellation suppresses late result")
  check(state$model == 1L && state$tool == 0L && manager$snapshot()$consumed$modelCalls == 1,
        "started model not refunded after cancellation")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  completed <- submit_agent(manager, "terminal-completed", state)
  manager$drain()
  completed_before <- manager$status(completed$handle)
  check(completed_before$state == "completed", "completed terminal setup")
  check(manager$cancel(completed$handle) == "cancelled", "post-completion cancel accepted")
  completed_after <- manager$status(completed$handle)
  check(identical(completed_after$state, "completed") &&
        identical(completed_after$result, completed_before$result),
        "completed terminal snapshot preserved")

  failed_state <- new_effects()
  failed <- submit_agent(manager, "terminal-failed", failed_state, fail_model = TRUE)
  manager$drain()
  failed_before <- manager$status(failed$handle)
  check(failed_before$state == "failed", "failed terminal setup")
  check(manager$cancel(failed$handle) == "cancelled", "post-failure cancel accepted")
  failed_after <- manager$status(failed$handle)
  check(identical(failed_after$state, "failed") &&
        identical(failed_after$result, failed_before$result),
        "failed terminal snapshot preserved")
})
local({
  state <- new_effects()
  settings <- root_settings()
  manager <- governed_delegation(settings, policy = allow)
  options <- agent_options(state)
  child <- delegation04_submit(manager, manager$root, list(id = "frozen", tools = list("read")), options, "go")
  options$tools[[1]]$invoke <- function(arguments) stop("replacement must not run")
  options$tools[[3]] <- list(name = "new", invoke = function(arguments) stop("new tool"))
  settings$limits$modelCalls <- 0
  manager$drain()
  check(manager$status(child$handle)$state == "completed" && state$tool == 1L,
        "frozen child bindings and root limits")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = allow)
  child <- delegation04_submit(manager, new.env(), list(id = "forged", tools = list("read")),
                               agent_options(state), "go")
  check(child$reason == "parent-denied" && state$model == 0L, "opaque parent handle")
  for (value in list(TRUE, -1, 0.5, 2147483648, NA_real_, Inf)) {
    settings <- root_settings()
    settings$limits$modelCalls <- value
    check(inherits(capture_error(governed_delegation(settings)), "praxo_error"), "invalid explicit ledger")
  }
  settings <- root_settings()
  settings$limits$modelCalls <- NULL
  check(inherits(capture_error(governed_delegation(settings)), "praxo_error"), "missing explicit budget")
  invalid_options <- candidate_options(function(request) response(message("assistant", "done")),
                                        scope = character())
  error <- capture_error(delegation04_submit(manager, manager$root,
    list(id = "missing-policy", tools = list()), invalid_options, "go"))
  check(error$code == "AGENT_POLICY_REQUIRED" && state$model == 0L,
        "submission cannot synthesize a policy opt-out")
  invalid_options$policy <- allow
  invalid_options$on_delta <- function(delta) NULL
  error <- capture_error(delegation04_submit(manager, manager$root,
    list(id = "unsupported-stream", tools = list()), invalid_options, "go"))
  check(error$code == "AGENT_INVALID_OPTIONS", "unsupported stream cannot silently downgrade")
})
local({
  state <- new_effects()
  manager <- governed_delegation(root_settings(), policy = function(action) {
    if (identical(action$kind, "tool.invoke")) return(list(allowed = "false"))
    list(allowed = TRUE)
  })
  child <- submit_agent(manager, "malformed-policy", state)
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_POLICY_FAILED" &&
        state$tool == 0L, "malformed inherited policy fails closed")
})
local({
  state <- new_effects()
  policy_calls <- 0L
  manager <- governed_delegation(root_settings(), policy = function(action) {
    if (identical(action$kind, "tool.invoke")) {
      policy_calls <<- policy_calls + 1L
      if (policy_calls > 1L) return(list(allowed = "false"))
    }
    list(allowed = TRUE)
  })
  child <- submit_agent(manager, "malformed-final", state)
  manager$drain()
  check(manager$status(child$handle)$result$code == "AGENT_POLICY_FAILED" &&
        state$tool == 0L, "malformed final inherited policy fails closed")
})
cat("delegation native: 17 traces + 16 real Agent/queue scenarios passed\n")
