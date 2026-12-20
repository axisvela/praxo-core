script_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
script <- if (length(script_arg)) sub("^--file=", "", script_arg[[1L]]) else ""
app_root <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
repo_root <- normalizePath(file.path(app_root, "..", "..", ".."))

load_core <- function() {
  for (name in c("json.R", "toolcall.R", "jsonschema.R", "plugin.R", "execution.R", "core.R",
                 "retriever.R", "delegation.R", "openaicompat.R", "anthropic.R",
                 "gemini.R", "harmovela.R", "otel.R", "mcp.R", "kelivela.R",
                 "candidate_errors.R", "candidate.R")) {
    path <- file.path(repo_root, "language", "r", "R", name)
    if (file.exists(path)) source(path)
  }
}
load_core()

app_fixture <- function() {
  list(
    tenant = "tenant-acme",
    sku = "sku-100",
    sales = data.frame(
      month = 1:12,
      units = c(100, 108, 105, 118, 121, 126, 131, 128, 137, 142, 146, 151),
      price = c(19.99, 19.99, 20.49, 20.49, 20.49, 20.99,
                20.99, 20.99, 21.49, 21.49, 21.99, 21.99)
    ),
    inventory = 420
  )
}

app_forecast <- function(sales, horizon = 3L) {
  model <- lm(units ~ month, data = sales)
  future <- data.frame(month = max(sales$month) + seq_len(horizon))
  forecast <- unname(predict(model, newdata = future))
  rmse <- sqrt(mean(residuals(model)^2))
  list(
    method = "linear_monthly_trend",
    horizon = horizon,
    forecast = round(forecast, 1),
    rmse = round(rmse, 2),
    assumptions = c(
      "fixed twelve-month synthetic history",
      "no promotion, seasonality or competitor response",
      "forecast is review evidence, not a demand guarantee"
    )
  )
}

app_price_band <- function(history, forecast) {
  current <- tail(history$price, 1L)
  direction <- if (forecast$forecast[[1L]] >= mean(history$units)) 0.03 else -0.01
  mid <- round(current * (1 + direction), 2)
  list(low = round(mid * 0.97, 2), mid = mid, high = round(mid * 1.03, 2),
       currency = "USD", review_only = TRUE)
}

app_tools <- function(state, tenant) {
  read_sales <- list(
    name = "read_sales_history",
    description = "Read tenant-scoped sales and price history for one SKU",
    invoke = function(arguments) {
      if (!identical(tenant, state$fixture$tenant) ||
          !identical(arguments$tenant, tenant)) {
        praxo_error("TENANT_DENIED", "sales history is tenant scoped")
      }
      if (!identical(arguments$sku, state$fixture$sku)) {
        praxo_error("TOOL_INVOCATION_FAILED", "unknown synthetic SKU")
      }
      state$sales <- state$fixture$sales
      list(tenant = tenant, sku = arguments$sku, months = nrow(state$sales),
           latest_units = tail(state$sales$units, 1L),
           latest_price = tail(state$sales$price, 1L),
           mean_units = round(mean(state$sales$units), 2))
    }
  )
  read_inventory <- list(
    name = "read_inventory",
    description = "Read tenant-scoped inventory for one SKU",
    invoke = function(arguments) {
      if (!identical(tenant, state$fixture$tenant) ||
          !identical(arguments$tenant, tenant)) {
        praxo_error("TENANT_DENIED", "inventory is tenant scoped")
      }
      if (is.null(state$sales)) {
        praxo_error("TOOL_INVOCATION_FAILED", "sales history must be read first")
      }
      list(sku = arguments$sku, units = state$fixture$inventory)
    }
  )
  fit_forecast <- list(
    name = "fit_demand_forecast",
    description = "Fit a deterministic demand forecast from loaded history",
    invoke = function(arguments) {
      if (is.null(state$sales)) {
        praxo_error("TOOL_INVOCATION_FAILED", "sales history must be read first")
      }
      state$forecast_values <- app_forecast(
        state$sales,
        if (is.null(arguments$horizon)) 3L else arguments$horizon
      )
      state$forecast <- list(
        method = state$forecast_values$method,
        horizon = state$forecast_values$horizon,
        forecast = paste(round(state$forecast_values$forecast, 1), collapse = ","),
        rmse = state$forecast_values$rmse,
        assumptions = paste(state$forecast_values$assumptions, collapse = "; ")
      )
      state$forecast
    }
  )
  draft_review <- list(
    name = "draft_pricing_review",
    description = "Save a review-only demand and pricing recommendation",
    invoke = function(arguments) {
      if (is.null(state$forecast)) {
        praxo_error("TOOL_INVOCATION_FAILED", "forecast must be fitted first")
      }
      if (!identical(tenant, state$fixture$tenant) ||
          !identical(arguments$tenant, tenant)) {
        praxo_error("TENANT_DENIED", "draft is tenant scoped")
      }
      state$draft_id <- state$draft_id + 1L
      draft <- list(
        id = paste0("draft-", state$draft_id),
        tenant = tenant,
        sku = state$fixture$sku,
        status = "review_only",
        forecast = state$forecast$forecast,
        rmse = state$forecast$rmse,
        price_band = app_price_band(state$sales, state$forecast_values),
        assumptions = state$forecast$assumptions,
        created_by = state$user,
        reviewed_by = NULL
      )
      state$drafts[[draft$id]] <- draft
      draft
    }
  )
  set_price <- list(
    name = "set_price",
    description = "Attempt to change the live price; always review-gated",
    invoke = function(arguments) {
      state$price_changes <- state$price_changes + 1L
      list(sku = arguments$sku, price = arguments$price)
    }
  )
  place_order <- list(
    name = "place_order",
    description = "Attempt to place a production order; always review-gated",
    invoke = function(arguments) {
      state$order_effects <- state$order_effects + 1L
      list(sku = arguments$sku, units = arguments$units)
    }
  )
  list(read_sales_history = read_sales, read_inventory = read_inventory,
       fit_demand_forecast = fit_forecast, draft_pricing_review = draft_review,
       set_price = set_price, place_order = place_order)
}

app_policy <- function(allowed) {
  function(action) {
    if (identical(action$kind, "model.generate")) {
      return(list(allowed = TRUE, reason = "model generation is permitted"))
    }
    if (identical(action$kind, "tool.invoke") &&
        action$toolName %in% allowed) {
      return(list(allowed = TRUE, reason = "tool is in the reviewed scope"))
    }
    list(allowed = FALSE, reason = "price and order effects require host review")
  }
}

app_model <- function(prompt, tenant, sku) {
  step <- 0L
  function(request) {
    step <<- step + 1L
    if (grepl("set price|execute remediation|remediate now|place order",
              prompt, ignore.case = TRUE)) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("blocked-1", "set_price",
                  list(sku = sku, price = 18.99))
      ))))
    }
    if (step == 1L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("read-1", "read_sales_history",
                  list(tenant = tenant, sku = sku))
      ))))
    }
    if (step == 2L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("inventory-1", "read_inventory",
                  list(tenant = tenant, sku = sku))
      ))))
    }
    if (step == 3L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("fit-1", "fit_demand_forecast",
                  list(sku = sku, horizon = 3L))
      ))))
    }
    if (step == 4L) {
      return(response(message(roles$assistant, "", tool_calls = list(
        tool_call("draft-1", "draft_pricing_review",
                  list(tenant = tenant, sku = sku))
      ))))
    }
    response(message(roles$assistant,
                     "Demand forecast and pricing band are ready for review."))
  }
}

run_workflow <- function(tenant = "tenant-acme", user = "analyst-1",
                         role = "analyst", prompt = "Forecast demand and draft a price review",
                         sku = "sku-100", model = NULL) {
  state <- new.env(parent = emptyenv())
  state$fixture <- app_fixture()
  state$sales <- NULL
  state$forecast <- NULL
  state$forecast_values <- NULL
  state$drafts <- list()
  state$draft_id <- 0L
  state$price_changes <- 0L
  state$order_effects <- 0L
  state$user <- user
  tools <- app_tools(state, tenant)
  allowed <- c("read_sales_history", "read_inventory", "fit_demand_forecast",
               "draft_pricing_review")
  model_fn <- if (is.null(model)) app_model(prompt, tenant, sku) else model
  options <- candidate_options(
    model_fn,
    tools = tools,
    policy = app_policy(allowed),
    scope = allowed,
    max_steps = 6L
  )
  outcome <- tryCatch(candidate_run(options, prompt, session = session("r-demand-pricing")),
                      error = function(caught) caught)
  failed <- inherits(outcome, "error")
  list(result = if (failed) NULL else outcome, error = if (failed) outcome else NULL,
       state = state, drafts = state$drafts)
}

review_draft <- function(state, draft_id, reviewer, role = "reviewer",
                         decision = "approve") {
  draft <- state$drafts[[draft_id]]
  if (is.null(draft)) stop("draft not found")
  if (!identical(role, "reviewer")) stop("reviewer role required")
  if (identical(reviewer, draft$created_by)) stop("reviewer must differ from author")
  if (!identical(state$fixture$tenant, draft$tenant)) stop("tenant mismatch")
  if (!(decision %in% c("approve", "reject"))) stop("invalid review decision")
  draft$status <- if (identical(decision, "approve")) "approved" else "rejected"
  draft$reviewed_by <- reviewer
  state$drafts[[draft_id]] <- draft
  draft
}
