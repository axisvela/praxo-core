correlation_product_types = list(
  nomivela = list(
    registryAgent = "registryAgent", namespace = "namespace",
    instance = "instance", evidence = "external"
  ),
  eidovela = list(verifiedContext = "principal"),
  symbivela = list(approval = "approval", humanDecision = "humanDecision"),
  rheovela = list(process = "process", event = "event"),
  aegivela = list(
    policyEvaluation = "policyEvaluation", policyDecision = "policyDecision",
    approval = "approval", grant = "grant", evidence = "external"
  ),
  harmovela = list(envelope = "correlation", event = "event"),
  kelivela = list(sandbox = "sandbox", operation = "operation"),
  ontovela = list(
    twin = "twin", assertion = "assertion", snapshot = "snapshot",
    effect = "effect", receipt = "receipt"
  )
)
.correlation_truthy = function(value) {
  if (.correlation_is_null(value)) return(FALSE)
  if (is.logical(value) && length(value) == 1L) return(isTRUE(value))
  if (is.character(value) && length(value) == 1L) return(nzchar(value))
  if (is.numeric(value) && length(value) == 1L) return(is.finite(value) && value != 0)
  if (is.list(value)) return(length(value) > 0L)
  TRUE
}
.correlation_text = function(record, key, label = "") {
  value <- .correlation_get(record, key, NULL)
  name <- if (nzchar(label)) label else key
  if (!is.character(value) || length(value) != 1L || is.na(value) ||
      !nzchar(value) || !identical(value, trimws(value)) ||
      .correlation_has_control(value)) {
    .correlation_invalid(paste0(name, " must be a non-empty trimmed string"))
  }
  value
}
.correlation_record = function(value, label) {
  if (!.correlation_is_object(value)) {
    .correlation_invalid(paste0(label, " must be an object"))
  }
  value
}
correlation_map_ref = function(product, kind, record, trusted = FALSE) {
  if (!is.character(product) || length(product) != 1L || is.na(product) ||
      !(product %in% names(correlation_product_types))) {
    .correlation_invalid("unknown product")
  }
  mapping <- correlation_product_types[[product]]
  if (!is.character(kind) || length(kind) != 1L || is.na(kind) ||
      !(kind %in% names(mapping))) {
    .correlation_invalid(paste0("unknown ", product, " mapping kind"))
  }
  core_type <- mapping[[kind]]
  data <- .correlation_record(record, "product record")
  id <- .correlation_text(data, "id")
  ref <- list(source = product, type = core_type, id = id)
  if (.correlation_has(data, "version")) {
    ref$version <- .correlation_text(data, "version")
  }
  if (.correlation_has(data, "verified")) {
    verified_raw <- data[["verified"]]
    if (!is.logical(verified_raw) || length(verified_raw) != 1L || is.na(verified_raw)) {
      .correlation_invalid("verified must be boolean")
    }
  }
  verified <- if (.correlation_has(data, "verified")) data[["verified"]] else FALSE
  ref$verified <- if (isTRUE(trusted)) verified else FALSE
  correlation_validate_ref(ref, core_type, !isTRUE(trusted))
}
correlation_map_nomivela_evidence = function(record) {
  data <- .correlation_record(record, "NOMIVELA evidence")
  source <- .correlation_text(data, "source", "evidence source")
  correlation_id <- .correlation_text(data, "correlationId", "evidence correlationId")
  raw_id <- .correlation_get(data, "id", NULL)
  evidence_id <- if (.correlation_truthy(raw_id)) raw_id else paste0(source, ":", correlation_id)
  if (!is.character(evidence_id) || length(evidence_id) != 1L || is.na(evidence_id)) {
    .correlation_invalid("NOMIVELA evidence id must be a string")
  }
  inner <- list(id = evidence_id)
  if (.correlation_has(data, "version")) inner$version <- data[["version"]]
  correlation_map_ref("nomivela", "evidence", inner, FALSE)
}
correlation_map_eidovela_context = function(record, profile) {
  data <- .correlation_record(record, "EIDOVELA verified context")
  if (!is.character(profile) || length(profile) != 1L || is.na(profile) ||
      !(profile %in% c("v2", "v3"))) {
    .correlation_invalid("EIDOVELA profile must be v2 or v3")
  }
  issuer <- .correlation_text(data, "issuer", "EIDOVELA issuer")
  subject <- .correlation_get(data, "subjectRef", NULL)
  if (.correlation_is_object(subject)) {
    subject_id <- .correlation_text(subject, "id", "EIDOVELA subjectRef.id")
  } else if (is.character(subject) && length(subject) == 1L && !is.na(subject)) {
    subject_id <- .correlation_text(data, "subjectRef", "EIDOVELA subjectRef")
  } else {
    .correlation_invalid("EIDOVELA verified context requires subjectRef")
  }
  namespace <- NULL
  if (profile == "v3") {
    if (.correlation_has(data, "tenant_id")) {
      .correlation_invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
    }
    namespace <- .correlation_text(data, "namespace", "EIDOVELA v3 namespace")
  }
  ns_text <- if (is.null(namespace)) "-" else namespace
  composite <- paste0(issuer, ":", ns_text, ":", subject_id)
  principal <- correlation_map_ref("eidovela", "verifiedContext", list(
    id = composite, version = profile,
    verified = .correlation_get(data, "verified", FALSE)
  ), FALSE)
  result <- list(profile = profile, issuer = issuer,
                 principalRef = principal, namespace = namespace)
  if (profile == "v2" && .correlation_has(data, "tenant_id")) {
    raw <- data[["tenant_id"]]
    if (!is.character(raw) || length(raw) != 1L || is.na(raw) || !nzchar(trimws(raw))) {
      .correlation_invalid("EIDOVELA raw tenant_id invalid")
    }
    result$rawTenantClaim <- raw
  }
  result
}
correlation_map_symbivela_record = function(record) {
  data <- .correlation_record(record, "SYMBIVELA record")
  kind <- .correlation_get(data, "kind", NULL)
  if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "approval") {
    raw_id <- .correlation_get(data, "approval_id", NULL)
    identifier <- if (.correlation_truthy(raw_id)) raw_id else .correlation_get(data, "id", NULL)
    inner <- list(id = identifier)
    if (.correlation_has(data, "version")) inner$version <- data[["version"]]
    return(correlation_map_ref("symbivela", "approval", inner, FALSE))
  }
  if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "humanDecision") {
    raw_id <- .correlation_get(data, "decision_id", NULL)
    identifier <- if (.correlation_truthy(raw_id)) raw_id else .correlation_get(data, "id", NULL)
    inner <- list(id = identifier)
    if (.correlation_has(data, "version")) inner$version <- data[["version"]]
    return(correlation_map_ref("symbivela", "humanDecision", inner, FALSE))
  }
  .correlation_invalid("unknown SYMBIVELA mapping kind")
}
correlation_map_rheovela_record = function(record) {
  data <- .correlation_record(record, "RHEOVELA record")
  kind <- .correlation_get(data, "kind", NULL)
  if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "process") {
    raw_id <- .correlation_get(data, "stream_id", NULL)
    identifier <- if (.correlation_truthy(raw_id)) raw_id else .correlation_get(data, "id", NULL)
    ref <- correlation_map_ref("rheovela", "process", list(id = identifier), FALSE)
  } else if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "event") {
    ref <- correlation_map_ref("rheovela", "event",
                               list(id = .correlation_text(data, "id")), FALSE)
  } else {
    .correlation_invalid("unknown RHEOVELA mapping kind")
  }
  list(ref = ref, orderingAuthority = "rheovela")
}
correlation_map_aegivela_record = function(record) {
  data <- .correlation_record(record, "AEGIVELA record")
  kind <- .correlation_text(data, "kind")
  if (!(kind %in% c("policyEvaluation", "policyDecision", "approval", "grant", "evidence"))) {
    .correlation_invalid("unknown AEGIVELA mapping kind")
  }
  inner <- list(id = .correlation_get(data, "id", NULL))
  if (.correlation_has(data, "version")) inner$version <- data[["version"]]
  ref <- correlation_map_ref("aegivela", kind, inner, FALSE)
  list(ref = ref)
}
correlation_map_harmovela_envelope = function(record) {
  data <- .correlation_record(record, "Harmovela envelope")
  envelope_id <- .correlation_text(data, "id")
  .correlation_text(data, "source")
  event_ref <- correlation_map_ref("harmovela", "event", list(id = envelope_id), FALSE)
  result <- list(eventRef = event_ref, causalLinks = list())
  if (.correlation_has(data, "correlation_id")) {
    result$correlationRef <- list(
      source = "harmovela", type = "correlation",
      id = .correlation_text(data, "correlation_id"), verified = FALSE
    )
  }
  if (.correlation_has(data, "causation_id")) {
    result$causalLinks[[length(result$causalLinks) + 1L]] <- list(
      type = "triggered-by",
      target = list(
        source = "harmovela", type = "event",
        id = .correlation_text(data, "causation_id"), verified = FALSE
      )
    )
  }
  result
}
.correlation_validate_observed = function(record, label) {
  if (!isTRUE(.correlation_get(record, "sourceVerified", NULL))) {
    .correlation_invalid(paste0(label, ": observed state requires sourceVerified"))
  }
  source_class <- .correlation_get(record, "sourceClass", NULL)
  if (!is.character(source_class) || length(source_class) != 1L || is.na(source_class) ||
      !identical(source_class, "independent-observer")) {
    .correlation_invalid(paste0(label, ": observed state requires independent-observer"))
  }
  evidence <- .correlation_get(record, "evidenceRef", NULL)
  if (!.correlation_is_object(evidence) || length(evidence) == 0L) {
    .correlation_invalid(paste0(label, ": observed state requires evidenceRef"))
  }
  correlation_validate_ref(evidence)
  invisible(NULL)
}
correlation_map_ontovela_assertion = function(record) {
  data <- .correlation_record(record, "ONTOVELA StateAssertion")
  assertion_id <- .correlation_text(data, "id")
  .correlation_text(data, "source")
  state_kind <- .correlation_text(data, "stateKind")
  if (!(state_kind %in% .correlation_world_kinds)) {
    .correlation_invalid("ONTOVELA stateKind not in frozen enum")
  }
  basis <- .correlation_get(data, "basisStatus", "ready")
  if (!is.character(basis) || length(basis) != 1L || is.na(basis) ||
      !(basis %in% .correlation_basis_statuses)) {
    .correlation_invalid("ONTOVELA basisStatus not in frozen enum")
  }
  if (basis == "ready" && !(state_kind %in% .correlation_real_basis)) {
    .correlation_invalid("ONTOVELA ready basis requires observed, reported or derived state")
  }
  if (state_kind == "observed") {
    .correlation_validate_observed(data, "ONTOVELA assertion")
  }
  ref <- correlation_map_ref("ontovela", "assertion", list(id = assertion_id), FALSE)
  result <- list(assertionRef = ref, stateKind = state_kind, basisStatus = basis)
  if (.correlation_has(data, "evidenceRef")) {
    result$evidenceRef <- correlation_validate_ref(data[["evidenceRef"]], NULL, TRUE)
  }
  result
}
correlation_map_ontovela_effect = function(record) {
  data <- .correlation_record(record, "ONTOVELA effect")
  effect_id <- .correlation_text(data, "effectId")
  state_kind <- .correlation_text(data, "stateKind")
  if (!(state_kind %in% .correlation_world_kinds)) {
    .correlation_invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
  }
  if (state_kind == "observed") {
    .correlation_validate_observed(data, "ONTOVELA effect")
  }
  evidence <- .correlation_get(data, "evidenceRef", NULL)
  if (!.correlation_is_object(evidence)) {
    .correlation_invalid("ONTOVELA effect requires evidenceRef")
  }
  effect_ref <- correlation_map_ref("ontovela", "effect", list(id = effect_id), FALSE)
  raw_assertion <- .correlation_get(data, "assertionId", NULL)
  assertion_id <- if (.correlation_truthy(raw_assertion)) raw_assertion else paste0("effect:", effect_id)
  if (!is.character(assertion_id) || length(assertion_id) != 1L || is.na(assertion_id)) {
    .correlation_invalid("ONTOVELA assertionId must be a string")
  }
  assertion_ref <- correlation_map_ref("ontovela", "assertion", list(id = assertion_id), FALSE)
  list(
    effectRef = effect_ref,
    assertionRef = assertion_ref,
    stateKind = state_kind,
    evidenceRef = correlation_validate_ref(evidence, NULL, TRUE)
  )
}
correlation_map_kelivela_record = function(record) {
  data <- .correlation_record(record, "Kelivela record")
  kind <- .correlation_get(data, "kind", NULL)
  if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "sandbox") {
    ref <- correlation_map_ref("kelivela", "sandbox",
                               list(id = .correlation_text(data, "id")), FALSE)
  } else if (is.character(kind) && length(kind) == 1L && !is.na(kind) && kind == "operation") {
    ref <- correlation_map_ref("kelivela", "operation",
                               list(id = .correlation_text(data, "id")), FALSE)
  } else {
    .correlation_invalid("unknown Kelivela mapping kind")
  }
  list(ref = ref)
}
