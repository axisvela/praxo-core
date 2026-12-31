args <- commandArgs(trailingOnly = FALSE)
script_arg <- args[grep("^--file=", args)]
script <- if (length(script_arg)) sub("^--file=", "", script_arg[1]) else ""
test_dir <- if (nzchar(script)) dirname(normalizePath(script)) else getwd()
root <- normalizePath(file.path(test_dir, "..", "..", ".."), winslash = "/")
spec_root <- Sys.getenv("PRAXO_SPEC_ROOT", unset = "")
if (!nzchar(spec_root)) spec_root <- file.path(root, "spec")
contract_dir <- file.path(spec_root, "contract-0.5.0")
if (!file.exists(file.path(contract_dir, "correlation.json"))) {
  cat("SPEC 0.5.0 correlation tests skipped: fixtures unavailable\n")
  quit(save = "no", status = 0)
}
cor_dir <- file.path(root, "language", "r", "R")
for (file in c("json.R", "core.R", "correlation_core.R", "correlation_state.R",
               "correlation_propagation.R", "correlation_mapping.R")) {
  source(file.path(cor_dir, file))
}

read_fixture <- function(name) {
  path <- file.path(contract_dir, name)
  json_parse(rawToChar(readBin(path, "raw", n = file.info(path)$size)))
}
has_key <- function(x, key) {
  is.list(x) && !is_json_null(x) && !is.null(names(x)) && key %in% names(x)
}
get_raw <- function(data, key, default = NULL) {
  if (has_key(data, key)) data[[key]] else default
}
arg_or_null <- function(data, key, default = NULL) {
  if (!has_key(data, key)) return(default)
  value <- data[[key]]
  if (is_json_null(value)) return(NULL)
  value
}
bool_arg <- function(data, key) isTRUE(arg_or_null(data, key, FALSE))
code_of <- function(expr) {
  tryCatch({
    force(expr)
    "ok"
  }, error = function(error) {
    if (!inherits(error, "praxo_error")) stop(error)
    error_code(error)
  })
}

dispatch <- function(op, data) {
  if (op == "validate") {
    correlation_validate(get_raw(data, "snapshot", NULL), bool_arg(data, "untrusted"))
  } else if (op == "start_run") {
    correlation_start_run(arg_or_null(data, "parent", NULL),
                          get_raw(data, "run_id", NULL),
                          arg_or_null(data, "session_id", NULL),
                          arg_or_null(data, "host", NULL))
  } else if (op == "start_action") {
    correlation_start_action(get_raw(data, "snapshot", NULL),
                             get_raw(data, "action_id", NULL))
  } else if (op == "start_attempt") {
    correlation_start_attempt(get_raw(data, "snapshot", NULL),
                              get_raw(data, "attempt_id", NULL))
  } else if (op == "authorize_retry") {
    correlation_authorize_retry(data)
  } else if (op == "resume_run") {
    correlation_resume_run(get_raw(data, "previous", NULL),
                           get_raw(data, "new_run_id", NULL),
                           arg_or_null(data, "checkpoint_ref", NULL),
                           get_raw(data, "relation", "resume-of"),
                           arg_or_null(data, "host_scope_ref", NULL))
  } else if (op == "add_causal_link") {
    correlation_add_causal_link(get_raw(data, "snapshot", NULL),
                                get_raw(data, "link", NULL),
                                bool_arg(data, "untrusted"))
  } else if (op == "add_domain_ref") {
    correlation_add_domain_ref(get_raw(data, "snapshot", NULL),
                               get_raw(data, "ref", NULL),
                               bool_arg(data, "untrusted"))
  } else if (op == "resolve_context") {
    correlation_resolve_context(arg_or_null(data, "explicit", NULL),
                                arg_or_null(data, "ambient", NULL),
                                bool_arg(data, "untrusted_explicit"))
  } else if (op == "project") {
    correlation_project(get_raw(data, "snapshot", NULL),
                        bool_arg(data, "include_scope_ref"),
                        bool_arg(data, "include_domain_refs"))
  } else if (op == "validate_traceparent") {
    correlation_validate_traceparent(data)
  } else if (op == "format_traceparent") {
    correlation_format_traceparent(get_raw(data, "trace_id", NULL),
                                   get_raw(data, "span_id", NULL),
                                   arg_or_null(data, "flags", "01"))
  } else if (op == "validate_tracestate") {
    correlation_validate_tracestate(data)
  } else if (op == "encode_observation") {
    correlation_encode_observation(arg_or_null(data, "trace_id", NULL),
                                   arg_or_null(data, "span_id", NULL),
                                   arg_or_null(data, "flags", "01"),
                                   arg_or_null(data, "tracestate", NULL),
                                   arg_or_null(data, "traceparent", NULL))
  } else if (op == "decode_observation") {
    correlation_decode_observation(data)
  } else if (op == "encode_envelope") {
    correlation_encode_envelope(get_raw(data, "snapshot", NULL))
  } else if (op == "decode_envelope") {
    correlation_decode_envelope(data)
  } else if (op == "encode_worker") {
    correlation_encode_worker(get_raw(data, "snapshot", NULL))
  } else if (op == "decode_worker") {
    correlation_decode_worker(get_raw(data, "payload", NULL))
  } else if (op == "encode_mcp_meta") {
    correlation_encode_mcp_meta(get_raw(data, "snapshot", NULL))
  } else if (op == "decode_mcp_meta") {
    correlation_decode_mcp_meta(data)
  } else if (op == "adopt_worker_context") {
    correlation_adopt_worker_context(arg_or_null(data, "payload", NULL),
                                     get_raw(data, "local_run_id", NULL),
                                     arg_or_null(data, "session_id", NULL),
                                     arg_or_null(data, "host_scope_ref", NULL))
  } else if (op == "adopt_mcp_context") {
    correlation_adopt_mcp_context(arg_or_null(data, "meta", NULL),
                                  get_raw(data, "local_run_id", NULL),
                                  arg_or_null(data, "session_id", NULL),
                                  arg_or_null(data, "host_scope_ref", NULL))
  } else if (op == "map_ref") {
    correlation_map_ref(get_raw(data, "product", NULL),
                        get_raw(data, "kind", NULL),
                        get_raw(data, "record", NULL),
                        bool_arg(data, "trusted"))
  } else if (op == "map_nomivela_evidence") {
    correlation_map_nomivela_evidence(get_raw(data, "record", NULL))
  } else if (op == "map_eidovela_context") {
    correlation_map_eidovela_context(get_raw(data, "record", NULL),
                                     get_raw(data, "profile", NULL))
  } else if (op == "map_symbivela_record") {
    correlation_map_symbivela_record(get_raw(data, "record", NULL))
  } else if (op == "map_rheovela_record") {
    correlation_map_rheovela_record(get_raw(data, "record", NULL))
  } else if (op == "map_aegivela_record") {
    correlation_map_aegivela_record(get_raw(data, "record", NULL))
  } else if (op == "map_harmovela_envelope") {
    correlation_map_harmovela_envelope(get_raw(data, "record", NULL))
  } else if (op == "map_ontovela_assertion") {
    correlation_map_ontovela_assertion(get_raw(data, "record", NULL))
  } else if (op == "map_ontovela_effect") {
    correlation_map_ontovela_effect(get_raw(data, "record", NULL))
  } else if (op == "map_kelivela_record") {
    correlation_map_kelivela_record(get_raw(data, "record", NULL))
  } else {
    stop(paste0("unknown vector op: ", op))
  }
}

run_vectors <- function() {
  total <- 0L
  for (name in c("correlation.json", "propagation.json", "mapping.json")) {
    fixture <- read_fixture(name)
    stopifnot(identical(fixture$specVersion, "0.5.0"))
    for (case in fixture$cases) {
      actual <- tryCatch({
        list(ok = TRUE, result = dispatch(case$op, case$input))
      }, error = function(error) {
        if (!inherits(error, "praxo_error")) stop(error)
        list(ok = FALSE, code = error_code(error))
      })
      if (!json_equals(actual, case$expect)) {
        stop(paste0(name, "/", case$id, " mismatch: expected ",
                    json_encode(case$expect), " got ", json_encode(actual)))
      }
      total <- total + 1L
    }
  }
  stopifnot(total == 56L)
}

link_types <- function(snapshot) {
  if (!has_key(snapshot, "causalLinks")) return(list())
  as.list(unname(vapply(snapshot$causalLinks, function(link) link$type, character(1))))
}
ref_versions <- function(snapshot) {
  as.list(unname(vapply(snapshot$domainRefs, function(ref) ref$version, character(1))))
}

spec05_scenarios = list(
  concurrent_runs = function(data) {
    runs <- character(); actions <- character(); attempts <- character(); sessions <- character()
    for (row in data$runs) {
      snap <- correlation_start_run(NULL, row$id, row$session)
      action <- correlation_start_action(snap, row$action)
      attempt <- correlation_start_attempt(action, row$attempt)
      runs <- c(runs, attempt$runId)
      actions <- c(actions, attempt$actionId)
      attempts <- c(attempts, attempt$attemptId)
      sessions <- c(sessions, attempt$sessionId)
    }
    list(runIds = as.list(runs), actionIds = as.list(actions), attemptIds = as.list(attempts), sessions = as.list(sessions),
         distinct = length(unique(runs)) == length(runs) &&
                    length(unique(attempts)) == length(attempts))
  },
  same_action = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    action <- correlation_start_action(snap, "action-1")
    first <- correlation_start_attempt(action, "att-1")
    first <- correlation_add_causal_link(first, list(
      type = "evaluated-by",
      target = list(source = "aegivela", type = "policyEvaluation", id = "eval-1")))
    second <- correlation_start_attempt(first, "att-2")
    second <- correlation_add_causal_link(second, list(
      type = "evaluated-by",
      target = list(source = "aegivela", type = "policyEvaluation", id = "eval-2")))
    list(actionId = second$actionId,
         attemptIds = list(first$attemptId, second$attemptId),
         evaluationIds = as.list(unname(vapply(second$causalLinks, function(link) link$target$id, character(1)))))
  },
  delegation_fan_in = function(data) {
    root <- correlation_start_run(NULL, data$root)
    children <- lapply(data$children, function(child) correlation_start_run(root, child))
    joined <- root
    for (child in children) {
      joined <- correlation_add_causal_link(joined, list(
        type = "links-run",
        target = list(source = "praxo-core", type = "run", id = child$runId)))
    }
    list(
      parentRunIds = as.list(unname(vapply(children, function(child) child$parentRunId, character(1)))),
      rootRunIds = as.list(unname(vapply(children, function(child) child$rootRunId, character(1)))),
      joinTargets = as.list(unname(vapply(joined$causalLinks, function(link) link$target$id, character(1)))))
  },
  worker_retry_resume = function(data) {
    parent <- correlation_validate(list(
      runId = "run-parent", rootRunId = "run-parent", sessionId = "sess-1",
      scopeRef = list(source = "host", type = "scope", id = "scope-1", verified = TRUE),
      attemptId = "attempt-old"))
    encoded <- correlation_encode_worker(parent)
    adopted <- correlation_adopt_worker_context(encoded, "run-worker")
    attempt <- correlation_start_attempt(
      correlation_start_action(adopted, "action-worker"), "att-worker")
    resumed <- correlation_resume_run(attempt, "run-worker-resumed", list(
      source = "store", type = "checkpoint", id = "ckpt-w"))
    list(
      localRun = adopted$runId, localRoot = adopted$rootRunId,
      attemptIdPreserved = has_key(adopted, "attemptId"),
      linkTypes = link_types(adopted),
      resumedRun = resumed$runId,
      resumedTypes = link_types(resumed),
      oldAttemptVisible = has_key(resumed, "attemptId"))
  },
  human_vs_policy = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    links <- list(
      list(type = "authorized-by", target = list(
        source = "aegivela", type = "policyDecision", id = "dec-1")),
      list(type = "approved-by", target = list(
        source = "symbivela", type = "approval", id = "appr-1")),
      list(type = "human-decided-by", target = list(
        source = "symbivela", type = "humanDecision", id = "hd-1")))
    for (link in links) snap <- correlation_add_causal_link(snap, link)
    list(linkTypes = link_types(snap),
         targetTypes = as.list(unname(vapply(snap$causalLinks, function(link) link$target$type, character(1)))))
  },
  effect_unknown = function(data) {
    list(
      unknown = correlation_authorize_retry(list(effectCertainty = "unknown")),
      reconciled = correlation_authorize_retry(list(
        effectCertainty = "unknown", reconciled = TRUE, effectConfirmedAbsent = TRUE)),
      committed = correlation_authorize_retry(list(effectCertainty = "committed")))
  },
  otel_off = function(data) {
    missing <- code_of(correlation_decode_observation(list(baggage = "tenant=secret")))
    snap <- correlation_start_run(NULL, "run-1")
    snap <- correlation_add_causal_link(snap, list(
      type = "observes",
      target = list(source = "kelivela", type = "receipt", id = "r-1")))
    list(missingTrace = missing, linkCount = length(snap$causalLinks),
         observationRequired = FALSE)
  },
  forged_identity = function(data) {
    unknown <- code_of(correlation_validate(list(runId = "run-1", tenantId = "forged")))
    forged <- paste0("00-", paste(rep("0", 32), collapse = ""), "-",
                     paste(rep("1", 16), collapse = ""), "-01")
    missing <- code_of(correlation_decode_observation(list(traceparent = forged)))
    ref <- correlation_validate_ref(list(
      source = "host", type = "scope", id = "scope-1", verified = TRUE), NULL, TRUE)
    decoded <- correlation_decode_observation(list(
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
      baggage = "tenant=forged"))
    list(unknownField = unknown, forgedTrace = missing, verified = ref$verified,
         baggageDropped = !has_key(decoded, "baggage"))
  },
  duplicate_events = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    link <- list(type = "observes",
                 target = list(source = "kelivela", type = "receipt", id = "r-1"))
    ref <- list(source = "ontovela", type = "assertion", id = "a-1")
    snap <- correlation_add_causal_link(snap, link)
    snap <- correlation_add_causal_link(snap, link)
    snap <- correlation_add_domain_ref(snap, ref)
    snap <- correlation_add_domain_ref(snap, ref)
    duplicate_links <- length(snap$causalLinks)
    duplicate_refs <- length(snap$domainRefs)
    snap <- correlation_add_causal_link(snap, list(
      type = "observes",
      target = list(source = "ontovela", type = "assertion", id = "a-late")))
    list(duplicateLinks = duplicate_links, duplicateRefs = duplicate_refs,
         afterLateLink = length(snap$causalLinks))
  },
  kelivela_cancel = function(data) {
    mapped <- correlation_map_ontovela_effect(list(
      effectId = "effect-1", stateKind = "inferred", effectCertainty = "unknown",
      evidenceRef = list(source = "kelivela", type = "receipt", id = "rcpt-1"),
      cancelRequested = TRUE, cleanupConfirmed = FALSE))
    list(stateKind = mapped$stateKind, effectType = mapped$effectRef$type,
         reportedStopped = isTRUE(mapped$cleanupConfirmed))
  },
  cross_language_model = function(data) {
    first <- list(runId = "run-1", rootRunId = "run-1", sessionId = "s-1")
    second <- list(sessionId = "s-1", rootRunId = "run-1", runId = "run-1")
    canonical_same <- identical(
      .correlation_canonical(correlation_validate(first)),
      .correlation_canonical(correlation_validate(second)))
    projection_same <- json_equals(correlation_project(first), correlation_project(second))
    list(canonicalStable = canonical_same, projectionStable = projection_same,
         nativeParityClaimed = FALSE)
  },
  sampling_unknown = function(data) {
    unsampled <- correlation_decode_observation(list(
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"))
    sampled <- correlation_decode_observation(list(
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"))
    retry <- correlation_authorize_retry(list(effectCertainty = "unknown"))
    list(
      unsampledTraceValid = identical(
        unsampled$traceId, "0123456789abcdef0123456789abcdef"),
      sampled = list(unsampled$sampled, sampled$sampled),
      unknownRetryAllow = retry$allowRetry)
  },
  otlp_payload = function(data) {
    list(status = "not-run-in-core-model",
         requires = "adapter lifecycle OTLP collector harness")
  },
  missing_context = function(data) {
    observation <- code_of(correlation_decode_observation(list()))
    worker <- code_of(correlation_decode_worker(
      "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))
    list(observation = observation, worker = worker)
  },
  identity_separation = function(data) {
    first <- correlation_map_eidovela_context(list(
      issuer = "https://idp-a.example", namespace = "ns-a",
      subjectRef = list(id = "agent-1")), "v3")
    second <- correlation_map_eidovela_context(list(
      issuer = "https://idp-b.example", namespace = "ns-b",
      subjectRef = list(id = "agent-1")), "v3")
    list(distinct = !identical(first$principalRef$id, second$principalRef$id),
         issuers = list(first$issuer, second$issuer))
  },
  epoch_change = function(data) {
    first <- correlation_map_ref("nomivela", "registryAgent",
                                 list(id = "agent-1", version = "epoch-1"))
    second <- correlation_map_ref("nomivela", "registryAgent",
                                  list(id = "agent-1", version = "epoch-2"))
    snap <- correlation_start_run(NULL, "run-1")
    action <- correlation_start_action(snap, "action-1")
    first_attempt <- correlation_start_attempt(action, "att-1")
    second_attempt <- correlation_start_attempt(first_attempt, "att-2")
    list(
      distinctEpochRefs = if (!identical(.correlation_ref_key(first),
                                         .correlation_ref_key(second))) 1L else 0L,
      attempts = list(first_attempt$attemptId, second_attempt$attemptId))
  },
  nomivela_evidence = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    one <- correlation_map_nomivela_evidence(list(
      source = "registry-a", correlationId = "c-1"))
    two <- correlation_map_nomivela_evidence(list(
      source = "registry-b", correlationId = "c-1"))
    snap <- correlation_add_domain_ref(correlation_add_domain_ref(snap, one), two)
    distinct <- length(snap$domainRefs)
    snap <- correlation_add_domain_ref(snap, one)
    list(distinctFacts = distinct, redeliveryCount = length(snap$domainRefs) - 1L)
  },
  eidovela_profiles = function(data) {
    v3 <- correlation_map_eidovela_context(list(
      issuer = "idp", namespace = "ns-1", subjectRef = list(id = "user-1")), "v3")
    v2 <- correlation_map_eidovela_context(list(
      issuer = "idp", subjectRef = list(id = "user-1"), tenant_id = "legacy"), "v2")
    rejected <- code_of(correlation_map_eidovela_context(list(
      issuer = "idp", namespace = "ns-1", tenant_id = "legacy",
      subjectRef = list(id = "user-1")), "v3"))
    list(v3Namespace = v3$namespace, v2Namespace = v2$namespace,
         v2RawTenant = v2$rawTenantClaim, v3LegacyRejected = rejected)
  },
  ontovela_twin_agent = function(data) {
    twin <- correlation_map_ref("ontovela", "twin", list(id = "agent-1"))
    agent <- correlation_map_ref("nomivela", "registryAgent", list(id = "agent-1"))
    observed <- code_of(correlation_map_ontovela_assertion(list(
      id = "assert-1", source = "unverified", stateKind = "observed",
      sourceVerified = FALSE, sourceClass = "independent-observer",
      evidenceRef = list(source = "kelivela", type = "receipt", id = "r-1"))))
    list(refsDistinct = !identical(.correlation_ref_key(twin), .correlation_ref_key(agent)),
         unauthorizedObserved = observed)
  },
  bitemporal_versions = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    one <- list(source = "aegivela", type = "policyDecision", id = "dec-1", version = "1")
    two <- list(source = "aegivela", type = "policyDecision", id = "dec-1", version = "2")
    snap <- correlation_add_domain_ref(correlation_add_domain_ref(snap, one), two)
    list(distinctVersions = length(snap$domainRefs),
         versions = ref_versions(snap))
  },
  approval_state_change = function(data) {
    snap <- correlation_start_run(NULL, "run-1")
    snap <- correlation_add_causal_link(snap, list(
      type = "approved-by",
      target = list(source = "symbivela", type = "approval", id = "appr-1")))
    stale <- correlation_map_ontovela_assertion(list(
      id = "assert-1", source = "sensor", stateKind = "observed",
      basisStatus = "stale", sourceVerified = TRUE,
      sourceClass = "independent-observer",
      evidenceRef = list(source = "kelivela", type = "receipt", id = "r-1")))
    snap <- correlation_add_causal_link(snap, list(
      type = "evaluated-by",
      target = list(source = "aegivela", type = "policyEvaluation", id = "eval-2")))
    list(basisStatus = stale$basisStatus, linkTypes = link_types(snap))
  },
  state_kind_effect = function(data) {
    mapped <- correlation_map_ontovela_effect(list(
      effectId = "effect-1", stateKind = "simulated",
      evidenceRef = list(source = "kelivela", type = "receipt", id = "r-1")))
    retry <- correlation_authorize_retry(list(effectCertainty = "unknown"))
    list(stateKind = mapped$stateKind, effectType = mapped$effectRef$type,
         unknownRetryAllow = retry$allowRetry)
  },
  world_ingest = function(data) {
    mapped <- correlation_map_ontovela_effect(list(
      effectId = "effect-1", stateKind = "reported",
      evidenceRef = list(source = "kelivela", type = "receipt", id = "r-1")))
    snap <- correlation_start_run(NULL, "run-1")
    snap <- correlation_add_domain_ref(snap, mapped$effectRef)
    snap <- correlation_add_domain_ref(snap, mapped$effectRef)
    effects <- length(snap$domainRefs)
    snap <- correlation_add_domain_ref(snap, list(
      source = "ontovela", type = "assertion", id = "effect:effect-1"))
    snap <- correlation_add_domain_ref(snap, list(
      source = "ontovela", type = "assertion", id = "effect:effect-1:alt"))
    list(sameEffectCount = effects,
         assertionCount = length(snap$domainRefs) - effects)
  },
  trace_vs_world = function(data) {
    decoded <- correlation_decode_observation(list(
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"))
    envelope <- correlation_map_harmovela_envelope(list(
      id = "env-1", source = "symbivela",
      causation_id = "env-0", correlation_id = "corr-1"))
    list(
      traceLinks = if (has_key(decoded, "causalLinks")) length(decoded$causalLinks) else 0L,
      causationLinks = length(envelope$causalLinks),
      causationType = envelope$causalLinks[[1]]$type)
  }
)

run_cor <- function() {
  fixture <- read_fixture("cor.json")
  count <- 0L
  for (case in fixture$cases) {
    scenario <- spec05_scenarios[[case$scenario]]
    if (is.null(scenario)) stop(paste0("unknown cor scenario ", case$scenario))
    data <- if (has_key(case, "input")) case$input else list()
    actual <- scenario(data)
    if (!json_equals(actual, case$expect)) {
      stop(paste0(case$id, " ", case$scenario, " mismatch: expected ",
                  json_encode(case$expect), " got ", json_encode(actual)))
    }
    count <- count + 1L
  }
  stopifnot(count == 24L)
}

run_vectors()
run_cor()
cat("SPEC 0.5.0 R correlation vectors=56 cor=24 passed\n")
