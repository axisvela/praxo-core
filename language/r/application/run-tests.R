args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[[1L]]) else ""
app_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
source(file.path(app_dir, "app.R"))

expect_code <- function(workflow, code) {
  stopifnot(inherits(workflow$error, "praxo_candidate_error"))
  stopifnot(identical(workflow$error$code, code))
}

allowed <- run_workflow()
stopifnot(is.null(allowed$error))
stopifnot(identical(allowed$result$output,
                    "Demand forecast and pricing band are ready for review."))
stopifnot(length(allowed$drafts) == 1L)
draft <- allowed$drafts[[1L]]
stopifnot(identical(draft$status, "review_only"))
stopifnot(length(strsplit(draft$forecast, ",")[[1L]]) == 3L)
stopifnot(draft$price_band$review_only)
stopifnot(allowed$state$price_changes == 0L)
stopifnot(allowed$state$order_effects == 0L)

reviewed <- review_draft(allowed$state, draft$id, "reviewer-1")
stopifnot(identical(reviewed$status, "approved"))
stopifnot(identical(reviewed$reviewed_by, "reviewer-1"))

blocked <- run_workflow(prompt = "Remediate now and set the price")
expect_code(blocked, "AGENT_TOOL_NOT_ALLOWED")
stopifnot(blocked$state$price_changes == 0L)
stopifnot(blocked$state$order_effects == 0L)
stopifnot(length(blocked$drafts) == 0L)

cross_tenant <- run_workflow(tenant = "tenant-other")
stopifnot(inherits(cross_tenant$error, "error"))
stopifnot(cross_tenant$state$price_changes == 0L)
stopifnot(cross_tenant$state$order_effects == 0L)
stopifnot(length(cross_tenant$drafts) == 0L)

missing_sku <- run_workflow(sku = "missing-sku")
stopifnot(inherits(missing_sku$error, "error"))
stopifnot(length(missing_sku$drafts) == 0L)

invalid <- run_workflow(model = function(request) list(bad = TRUE))
expect_code(invalid, "MODEL_RESPONSE")
stopifnot(length(invalid$drafts) == 0L)

self_review <- tryCatch({
  review_draft(allowed$state, draft$id, "analyst-1")
  NULL
}, error = function(caught) caught)
stopifnot(inherits(self_review, "error"))
stopifnot(grepl("differ", conditionMessage(self_review), fixed = TRUE))

wrong_role <- tryCatch({
  review_draft(allowed$state, draft$id, "reviewer-1", role = "analyst")
  NULL
}, error = function(caught) caught)
stopifnot(inherits(wrong_role, "error"))
stopifnot(grepl("reviewer role", conditionMessage(wrong_role), fixed = TRUE))

cat("R demand and pricing application tests passed\n")
