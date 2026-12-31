local json = require("praxo.json")
local model = require("praxo.correlation.model")

local M = {}

local function absent(value)
  return value == nil or value == json.null
end

local function copy_map(value)
  return model.deep_copy(value)
end

local HOST_KEYS = {
  scopeRef = true, correlationRef = true, sessionRef = true, processRef = true,
}

function M.start_run(parent, run_id, session_id, host)
  run_id = model.valid_id(run_id)
  if not model.is_object(host) then host = {} end
  for key in pairs(host) do
    if not HOST_KEYS[key] then
      model.invalid("host context contains non-host keys")
    end
  end
  local host_refs = {}
  for key, value in pairs(host) do
    host_refs[key] = model.validate_ref(
      value, model.REF_FIELD_TYPES[key], false)
  end
  local result
  if absent(parent) then
    result = { runId = run_id, rootRunId = run_id }
    if not absent(session_id) then result.sessionId = session_id end
  else
    local p = model.validate_snapshot(parent)
    if not model.has(p, "runId") then
      model.invalid("parent run has no runId")
    end
    if p.runId == run_id then
      model.invalid("spawn runId must differ from parent runId")
    end
    local root = p.rootRunId
    if root == nil or root == "" then root = p.runId end
    result = { runId = run_id, rootRunId = root, parentRunId = p.runId }
    for _, key in ipairs({ "scopeRef", "correlationRef", "processRef", "sessionRef" }) do
      if model.has(p, key) then result[key] = copy_map(p[key]) end
    end
    if not absent(session_id) then
      result.sessionId = session_id
    elseif model.has(p, "sessionId") then
      result.sessionId = p.sessionId
    end
  end
  for key, ref in pairs(host_refs) do result[key] = ref end
  return model.validate_snapshot(result)
end

function M.start_action(snapshot, action_id)
  local result = model.validate_snapshot(snapshot)
  result.actionId = model.valid_id(action_id)
  result.attemptId = nil
  return model.validate_snapshot(result)
end

function M.start_attempt(snapshot, attempt_id)
  local result = model.validate_snapshot(snapshot)
  if result.actionId == nil or result.actionId == "" then
    model.invalid("attempt requires actionId")
  end
  attempt_id = model.valid_id(attempt_id)
  if result.attemptId == attempt_id then
    model.invalid("attemptId must be fresh per dispatch")
  end
  result.attemptId = attempt_id
  return model.validate_snapshot(result)
end

function M.authorize_retry(input)
  if not model.is_object(input) then
    model.invalid("retry input must be an object")
  end
  local certainty = input.effectCertainty
  if type(certainty) ~= "string" or not model.EFFECT_CERTAINTIES[certainty] then
    model.invalid("unknown effectCertainty")
  end
  for _, key in ipairs({ "idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent" }) do
    if model.has(input, key) and type(input[key]) ~= "boolean" then
      model.invalid(key .. " must be boolean")
    end
  end
  local idempotent = input.idempotent == true
  local has_key = input.hasIdempotencyKey == true
  local reconciled = input.reconciled == true
  local absent_effect = input.effectConfirmedAbsent == true
  if certainty == "committed" then
    return { allowRetry = false, reason = "committed-effect" }
  end
  if certainty == "not-started" or certainty == "proven-no-effect" then
    return { allowRetry = true, reason = "no-effect-evidence" }
  end
  if reconciled and absent_effect then
    return { allowRetry = true, reason = "reconciled-absent" }
  end
  if idempotent and has_key then
    return { allowRetry = true, reason = "idempotency-key" }
  end
  return { allowRetry = false, reason = "unknown-effect-no-idempotency" }
end

function M.resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref)
  local p = model.validate_snapshot(previous)
  if not model.has(p, "runId") or p.runId == "" then
    model.invalid("previous run has no runId")
  end
  new_run_id = model.valid_id(new_run_id)
  if new_run_id == p.runId then
    model.invalid("resume must mint a new runId")
  end
  if absent(relation) then relation = "resume-of" end
  if relation ~= "resume-of" and relation ~= "retry-of" then
    model.invalid("resume relation must be resume-of or retry-of")
  end
  local links = json.array({
    {
      type = relation,
      target = {
        source = "praxo-core", type = "run", id = p.runId, verified = true,
      },
    },
  })
  local result = { runId = new_run_id, rootRunId = new_run_id }
  if not absent(checkpoint_ref) then
    local cref = model.validate_ref(checkpoint_ref, { "checkpoint" }, false)
    result.checkpointRef = cref
    links[#links + 1] = { type = relation, target = cref }
  end
  result.causalLinks = links
  for _, key in ipairs({ "sessionId", "correlationRef", "processRef" }) do
    if model.has(p, key) then result[key] = copy_map(p[key]) end
  end
  if not absent(host_scope_ref) then
    result.scopeRef = model.validate_ref(host_scope_ref, { "scope" }, false)
  end
  return model.validate_snapshot(result)
end

function M.add_causal_link(snapshot, link, untrusted)
  local result = model.validate_snapshot(snapshot)
  local item = model.validate_link(link, untrusted == true)
  local links = result.causalLinks or json.array()
  local key = model.link_key(item)
  for _, existing in ipairs(links) do
    if model.link_key(existing) == key then
      return model.validate_snapshot(result)
    end
  end
  if #links >= model.MAX_CAUSAL_LINKS then
    model.invalid("causalLinks limit reached")
  end
  local next_links = json.array()
  for _, existing in ipairs(links) do next_links[#next_links + 1] = existing end
  next_links[#next_links + 1] = item
  result.causalLinks = next_links
  return model.validate_snapshot(result)
end

function M.add_domain_ref(snapshot, ref, untrusted)
  local result = model.validate_snapshot(snapshot)
  local item = model.validate_ref(ref, nil, untrusted == true)
  local refs = result.domainRefs or json.array()
  local key = model.ref_key(item)
  for index, existing in ipairs(refs) do
    if model.ref_key(existing) == key then
      local updated = copy_map(existing)
      updated.verified = existing.verified and item.verified
      local next_refs = json.array()
      for i, value in ipairs(refs) do
        next_refs[i] = (i == index) and updated or value
      end
      result.domainRefs = next_refs
      return model.validate_snapshot(result)
    end
  end
  if #refs >= model.MAX_DOMAIN_REFS then
    model.invalid("domainRefs limit reached")
  end
  local next_refs = json.array()
  for _, existing in ipairs(refs) do next_refs[#next_refs + 1] = existing end
  next_refs[#next_refs + 1] = item
  result.domainRefs = next_refs
  return model.validate_snapshot(result)
end

local function merge_contexts(a, e)
  for _, key in ipairs({ "runId", "rootRunId", "sessionId", "parentRunId" }) do
    if model.has(a, key) and model.has(e, key) and a[key] ~= e[key] then
      model.conflict("explicit and ambient disagree on " .. key)
    end
  end
  local ref_fields = {
    "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
  }
  for _, key in ipairs(ref_fields) do
    if model.has(a, key) and model.has(e, key)
        and model.ref_key(a[key]) ~= model.ref_key(e[key]) then
      model.conflict("explicit and ambient disagree on " .. key)
    end
  end
  local merged = copy_map(a)
  for _, key in ipairs({ "runId", "rootRunId", "sessionId", "parentRunId" }) do
    if not model.has(merged, key) and model.has(e, key) then
      merged[key] = e[key]
    end
  end
  for _, key in ipairs({ "actionId", "attemptId" }) do
    if model.has(e, key) then
      merged[key] = e[key]
    elseif model.has(a, key) then
      merged[key] = a[key]
    end
  end
  for _, key in ipairs(ref_fields) do
    if model.has(a, key) and model.has(e, key) then
      local pair = copy_map(e[key])
      pair.verified = a[key].verified and e[key].verified
      merged[key] = pair
    elseif model.has(e, key) then
      merged[key] = copy_map(e[key])
    end
  end
  local domain_order, domain_index, domain = {}, {}, {}
  for _, ref in ipairs(a.domainRefs or {}) do
    local key = model.ref_key(ref)
    if domain_index[key] == nil then
      domain_order[#domain_order + 1] = key
      domain_index[key] = #domain_order
    end
    domain[domain_index[key]] = copy_map(ref)
  end
  for _, ref in ipairs(e.domainRefs or {}) do
    local key = model.ref_key(ref)
    if domain_index[key] ~= nil then
      local existing = domain[domain_index[key]]
      existing.verified = existing.verified or ref.verified
    else
      domain_order[#domain_order + 1] = key
      domain_index[key] = #domain_order
      domain[domain_index[key]] = copy_map(ref)
    end
  end
  if #domain_order > 0 then
    local refs = json.array()
    for _, key in ipairs(domain_order) do
      refs[#refs + 1] = domain[domain_index[key]]
    end
    merged.domainRefs = refs
  end
  local link_order, link_index, links = {}, {}, {}
  local function add_links(source)
    for _, link in ipairs(source or {}) do
      local key = model.link_key(link)
      if link_index[key] == nil then
        link_order[#link_order + 1] = key
        link_index[key] = #link_order
      end
      links[link_index[key]] = copy_map(link)
    end
  end
  add_links(a.causalLinks)
  add_links(e.causalLinks)
  if #link_order > 0 then
    local out = json.array()
    for _, key in ipairs(link_order) do
      out[#out + 1] = links[link_index[key]]
    end
    merged.causalLinks = out
  end
  return model.validate_snapshot(merged)
end

function M.resolve_context(explicit, ambient, untrusted_explicit)
  if absent(explicit) and absent(ambient) then
    model.invalid("no context provided")
  end
  local a = nil
  if not absent(ambient) then a = model.validate_snapshot(ambient) end
  local e = nil
  if not absent(explicit) then
    e = model.validate_snapshot(explicit, untrusted_explicit == true)
  end
  if e == nil then return copy_map(a) end
  if a == nil then return copy_map(e) end
  return merge_contexts(a, e)
end

function M.project(snapshot, include_scope_ref, include_domain_refs)
  local snap = model.validate_snapshot(snapshot)
  local result = { specVersion = model.SPEC_VERSION }
  for _, key in ipairs(model.STRING_FIELDS) do
    if model.has(snap, key) then result[key] = snap[key] end
  end
  for _, key in ipairs({ "correlationRef", "sessionRef", "processRef", "checkpointRef" }) do
    if model.has(snap, key) then
      result[key] = model.project_ref(snap[key])
    end
  end
  if include_scope_ref == true and model.has(snap, "scopeRef") then
    result.scopeRef = model.project_ref(snap.scopeRef)
  end
  if include_domain_refs == true and model.has(snap, "domainRefs") then
    local refs = json.array()
    for _, ref in ipairs(snap.domainRefs) do
      refs[#refs + 1] = model.project_ref(ref)
    end
    result.domainRefs = refs
  end
  if model.has(snap, "causalLinks") then
    local links = json.array()
    for _, link in ipairs(snap.causalLinks) do
      links[#links + 1] = {
        type = link.type,
        target = model.project_ref(link.target),
      }
    end
    result.causalLinks = links
  end
  return result
end

return M
