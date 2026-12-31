local json = require("praxo.json")
local model = require("praxo.correlation.model")

local M = {}

M.PRODUCT_TYPES = {
  nomivela = {
    registryAgent = "registryAgent",
    namespace = "namespace",
    instance = "instance",
    evidence = "external",
  },
  eidovela = { verifiedContext = "principal" },
  symbivela = { approval = "approval", humanDecision = "humanDecision" },
  rheovela = { process = "process", event = "event" },
  aegivela = {
    policyEvaluation = "policyEvaluation",
    policyDecision = "policyDecision",
    approval = "approval",
    grant = "grant",
    evidence = "external",
  },
  harmovela = { envelope = "correlation", event = "event" },
  kelivela = { sandbox = "sandbox", operation = "operation" },
  ontovela = {
    twin = "twin",
    assertion = "assertion",
    snapshot = "snapshot",
    effect = "effect",
    receipt = "receipt",
  },
}

local function absent(value)
  return value == nil or value == json.null
end

local function record(value, label)
  if not model.is_object(value) then
    model.invalid(label .. " must be an object")
  end
  return value
end

local function text(rec, key, label)
  label = label or key
  local value = rec[key]
  if type(value) ~= "string" or value == "" or not model.trimmed(value)
      or model.has_control(value) then
    model.invalid(label .. " must be a non-empty trimmed string")
  end
  return value
end

function M.map_ref(product, kind, rec, trusted)
  local mapping = type(product) == "string" and M.PRODUCT_TYPES[product] or nil
  if mapping == nil then
    model.invalid("unknown product: " .. tostring(product))
  end
  local core_type = type(kind) == "string" and mapping[kind] or nil
  if core_type == nil then
    model.invalid("unknown " .. tostring(product) .. " mapping kind: " .. tostring(kind))
  end
  rec = record(rec, "product record")
  local ref = { source = product, type = core_type, id = text(rec, "id") }
  if model.has(rec, "version") then ref.version = text(rec, "version") end
  if model.has(rec, "verified") and type(rec.verified) ~= "boolean" then
    model.invalid("verified must be boolean")
  end
  ref.verified = (trusted == true and rec.verified == true)
  return model.validate_ref(ref, { core_type }, trusted ~= true)
end

function M.map_nomivela_evidence(rec)
  rec = record(rec, "NOMIVELA evidence")
  local source = text(rec, "source", "evidence source")
  local correlation_id = text(rec, "correlationId", "evidence correlationId")
  local evidence_id
  if model.has(rec, "id") and not absent(rec.id) and rec.id ~= "" then
    evidence_id = rec.id
  else
    evidence_id = source .. ":" .. correlation_id
  end
  local mapped = { id = evidence_id }
  if model.has(rec, "version") then mapped.version = rec.version end
  return M.map_ref("nomivela", "evidence", mapped, false)
end

function M.map_eidovela_context(rec, profile)
  rec = record(rec, "EIDOVELA verified context")
  if profile ~= "v2" and profile ~= "v3" then
    model.invalid("EIDOVELA profile must be v2 or v3")
  end
  local issuer = text(rec, "issuer", "EIDOVELA issuer")
  local subject = rec.subjectRef
  local subject_id
  if model.is_object(subject) then
    subject_id = text(subject, "id", "EIDOVELA subjectRef.id")
  elseif type(subject) == "string" then
    subject_id = text(rec, "subjectRef", "EIDOVELA subjectRef")
  else
    model.invalid("EIDOVELA verified context requires subjectRef")
  end
  local namespace
  if profile == "v3" then
    if model.has(rec, "tenant_id") then
      model.invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
    end
    namespace = text(rec, "namespace", "EIDOVELA v3 namespace")
  else
    namespace = json.null
  end
  local namespace_text = namespace == json.null and "-" or namespace
  local composite_id = issuer .. ":" .. namespace_text .. ":" .. subject_id
  local verified_value = false
  if model.has(rec, "verified") then verified_value = rec.verified end
  local principal_ref = M.map_ref("eidovela", "verifiedContext", {
    id = composite_id,
    version = profile,
    verified = verified_value,
  }, false)
  local result = {
    profile = profile,
    issuer = issuer,
    principalRef = principal_ref,
    namespace = namespace,
  }
  if profile == "v2" and model.has(rec, "tenant_id") then
    local raw = rec.tenant_id
    if type(raw) ~= "string" or raw:match("%S") == nil then
      model.invalid("EIDOVELA raw tenant_id invalid")
    end
    result.rawTenantClaim = raw
  end
  return result
end

local function truthy_fallback(primary, fallback)
  if primary ~= nil and primary ~= json.null and primary ~= false
      and primary ~= "" and primary ~= 0 then
    return primary
  end
  return fallback
end

local function simple_ref(product, kind, rec, identifier)
  local mapped = { id = identifier }
  if model.has(rec, "version") then mapped.version = rec.version end
  return M.map_ref(product, kind, mapped, false)
end

function M.map_symbivela_record(rec)
  rec = record(rec, "SYMBIVELA record")
  local kind = rec.kind
  if kind == "approval" then
    return simple_ref("symbivela", "approval", rec,
      truthy_fallback(rec.approval_id, rec.id))
  end
  if kind == "humanDecision" then
    return simple_ref("symbivela", "humanDecision", rec,
      truthy_fallback(rec.decision_id, rec.id))
  end
  model.invalid("unknown SYMBIVELA mapping kind")
end

function M.map_rheovela_record(rec)
  rec = record(rec, "RHEOVELA record")
  local kind = rec.kind
  local ref
  if kind == "process" then
    ref = M.map_ref("rheovela", "process", {
      id = truthy_fallback(rec.stream_id, rec.id),
    }, false)
  elseif kind == "event" then
    ref = M.map_ref("rheovela", "event", { id = text(rec, "id") }, false)
  else
    model.invalid("unknown RHEOVELA mapping kind")
  end
  return { ref = ref, orderingAuthority = "rheovela" }
end

function M.map_aegivela_record(rec)
  rec = record(rec, "AEGIVELA record")
  local kind = text(rec, "kind")
  local allowed = {
    policyEvaluation = true, policyDecision = true, approval = true,
    grant = true, evidence = true,
  }
  if not allowed[kind] then model.invalid("unknown AEGIVELA mapping kind") end
  local mapped = { id = rec.id }
  if model.has(rec, "version") then mapped.version = rec.version end
  return { ref = M.map_ref("aegivela", kind, mapped, false) }
end

function M.map_harmovela_envelope(rec)
  rec = record(rec, "Harmovela envelope")
  local envelope_id = text(rec, "id")
  text(rec, "source")
  local event_ref = M.map_ref("harmovela", "event", { id = envelope_id }, false)
  local result = { eventRef = event_ref, causalLinks = json.array() }
  if model.has(rec, "correlation_id") then
    result.correlationRef = {
      source = "harmovela",
      type = "correlation",
      id = text(rec, "correlation_id"),
      verified = false,
    }
  end
  if model.has(rec, "causation_id") then
    result.causalLinks[#result.causalLinks + 1] = {
      type = "triggered-by",
      target = {
        source = "harmovela",
        type = "event",
        id = text(rec, "causation_id"),
        verified = false,
      },
    }
  end
  return result
end

local function validate_observed(rec, label)
  if rec.sourceVerified ~= true then
    model.invalid(label .. ": observed state requires sourceVerified")
  end
  if rec.sourceClass ~= "independent-observer" then
    model.invalid(label .. ": observed state requires independent-observer")
  end
  local evidence = rec.evidenceRef
  if not model.is_object(evidence) or next(evidence) == nil then
    model.invalid(label .. ": observed state requires evidenceRef")
  end
  model.validate_ref(evidence)
end

function M.map_ontovela_assertion(rec)
  rec = record(rec, "ONTOVELA StateAssertion")
  local assertion_id = text(rec, "id")
  text(rec, "source")
  local state_kind = text(rec, "stateKind")
  if not model.WORLD_STATE_KINDS[state_kind] then
    model.invalid("ONTOVELA stateKind not in frozen enum")
  end
  local basis_status = "ready"
  if model.has(rec, "basisStatus") then basis_status = rec.basisStatus end
  if not model.WORLD_BASIS_STATUSES[basis_status] then
    model.invalid("ONTOVELA basisStatus not in frozen enum")
  end
  if basis_status == "ready" and not model.REAL_BASIS_KINDS[state_kind] then
    model.invalid("ONTOVELA ready basis requires observed, reported or derived state")
  end
  if state_kind == "observed" then
    validate_observed(rec, "ONTOVELA assertion")
  end
  local ref = M.map_ref("ontovela", "assertion", { id = assertion_id }, false)
  local result = {
    assertionRef = ref,
    stateKind = state_kind,
    basisStatus = basis_status,
  }
  if model.has(rec, "evidenceRef") then
    result.evidenceRef = model.validate_ref(rec.evidenceRef, nil, true)
  end
  return result
end

function M.map_ontovela_effect(rec)
  rec = record(rec, "ONTOVELA effect")
  local effect_id = text(rec, "effectId")
  local state_kind = text(rec, "stateKind")
  if not model.WORLD_STATE_KINDS[state_kind] then
    model.invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
  end
  if state_kind == "observed" then
    validate_observed(rec, "ONTOVELA effect")
  end
  local evidence = rec.evidenceRef
  if not model.is_object(evidence) then
    model.invalid("ONTOVELA effect requires evidenceRef")
  end
  local evidence_ref = model.validate_ref(evidence, nil, true)
  local effect_ref = M.map_ref("ontovela", "effect", { id = effect_id }, false)
  local assertion_id
  local candidate = rec.assertionId
  if candidate == nil or candidate == json.null or candidate == false
      or candidate == "" or candidate == 0 then
    assertion_id = "effect:" .. effect_id
  elseif type(candidate) == "string" then
    assertion_id = candidate
  else
    model.invalid("ONTOVELA assertionId must be a string")
  end
  local assertion_ref = M.map_ref("ontovela", "assertion", { id = assertion_id }, false)
  return {
    effectRef = effect_ref,
    assertionRef = assertion_ref,
    stateKind = state_kind,
    evidenceRef = evidence_ref,
  }
end

function M.map_kelivela_record(rec)
  rec = record(rec, "Kelivela record")
  local kind = rec.kind
  local ref
  if kind == "sandbox" then
    ref = M.map_ref("kelivela", "sandbox", { id = text(rec, "id") }, false)
  elseif kind == "operation" then
    ref = M.map_ref("kelivela", "operation", { id = text(rec, "id") }, false)
  else
    model.invalid("unknown Kelivela mapping kind")
  end
  return { ref = ref }
end

return M
