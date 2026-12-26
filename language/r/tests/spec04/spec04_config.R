config_bindings <- function(policy = allow) {
  list(
    model = function(adapter, name) scripted_model(list(list(content = "done"))),
    tool = function(name, binding) list(name = name, invoke = function(arguments) arguments),
    policy = function(binding) policy,
    supports_capability = function(id) id == "final-tool-reauthorization",
    supports_extension = function(id) TRUE,
    extension = function(id, config) NULL,
    mcp_server = function(id, binding) list(id = id, binding = binding,
                                           capabilities = list("tools.list", "tools.call", "tools.read"))
  )
}
manifest <- fixture("config-manifest.json")
diagnostic_pairs <- character()
for (case in manifest$cases) {
  raw <- readBin(file.path(fixture_root, "portable-config", case$file), "raw", n = 1048577L)
  data <- rawToChar(raw)
  if (portable_valid_utf8(data)) {
    data <- gsub('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"', data, fixed = TRUE)
  }
  assembly <- tryCatch(config04_load(data, config_bindings(),
                                    isTRUE(case$hostAllowNoPolicy)), error = function(error) error)
  check(identical(!inherits(assembly, "error"), isTRUE(case$valid)),
        paste(case$file, "validity mismatch",
              if (inherits(assembly, "error")) paste(capture.output(str(assembly)), collapse = " ")))
  if (isTRUE(case$valid)) {
    stopifnot(assembly$run("go")$output == "done")
    assembly$release()
  } else {
    check(inherits(assembly, "portable_config_error"), paste(case$file, "unstructured diagnostic"))
    keys <- vapply(assembly$diagnostics, function(d) paste(d$stage, d$code, sep = "/"), character(1))
    for (expected in case$expect) {
      pair <- paste(expected$stage, expected$code, sep = "/")
      check(pair %in% keys, paste(case$file, "missing", pair))
      diagnostic_pairs <- union(diagnostic_pairs, pair)
    }
  }
}
scenario_fixture <- fixture("configuration.json")
for (case in scenario_fixture$cases) {
  document <- scenario_fixture$document
  if (!is.null(case$required)) document$mcpServers[[1]]$required <- case$required
  if (!is.null(case$inlineCommand)) document$mcpServers[[1]]$command <- case$inlineCommand
  bindings <- config_bindings()
  caps <- case$hostCapabilities %||% list("final-tool-reauthorization")
  bindings$supports_capability <- function(id) id %in% unlist(caps)
  bindings$mcp_server <- function(id, binding) {
    value <- scenario_fixture$binding
    switch(case$bindings, absent = NULL, mismatched = {
      value$binding <- "mcp.other.v1"; value
    }, `missing-capability` = {
      value$capabilities <- list("tools.list"); value
    }, value)
  }
  result <- tryCatch(config04_load(json_encode(document), bindings,
                       installed_contract = case$installedContract %||% "0.4.0"),
                     error = function(error) error)
  if (inherits(result, "error")) {
    code <- result$diagnostics[[1]]$code
    decision <- if (any(vapply(result$diagnostics, function(d) d$stage %in% c("parse", "schema"), logical(1)))) {
      "schema-denied"
    } else switch(code, CONFIG_CONTRACT_UNSUPPORTED = "contract-denied",
                  CONFIG_CAPABILITY_UNSUPPORTED = "capability-denied",
                  CONFIG_BINDING_UNRESOLVED = "binding-denied", stop(code))
    actual <- list(decision = decision, skipped = list())
  } else {
    actual <- list(decision = "accepted", skipped = as.list(result$report$skipped_mcp_servers))
    result$release()
  }
  equal(actual, case$expect, case$id)
}
local({
  data <- json_encode(scenario_fixture$document)
  stopifnot(inherits(capture_error(portable_load(data, config_bindings())), "portable_config_error"))
  old <- gsub('"0.4.0"', '"0.3.0"', data, fixed = TRUE)
  stopifnot(!inherits(tryCatch(portable_load(old, config_bindings()), error = identity), "error"))
  stopifnot(inherits(capture_error(config04_load(old, config_bindings())), "portable_config_error"))
  for (invalid in c("NaN", "Infinity", "1e9999")) {
    nested <- sub('"mcpServers"', paste0('"extensions":[{"id":"test.extra.v1",',
                  '"config":{"nested":{"value":', invalid, '}}}],"mcpServers"'), data, fixed = TRUE)
    stopifnot(inherits(capture_error(config04_load(nested, config_bindings())), "portable_config_error"))
  }
})
cat("configuration native: 40 manifest + 8 scenarios; diagnostic pairs:",
    paste(sort(diagnostic_pairs), collapse = ", "), "\n")
