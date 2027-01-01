local errors = require("praxo.errors")
local model = require("praxo.correlation.model")
local transitions = require("praxo.correlation.transitions")
local propagation = require("praxo.correlation.propagation")
local mapping = require("praxo.correlation.mapping")

local M = {}

M.SPEC_VERSION = model.SPEC_VERSION
M.INVALID_CODE = model.INVALID_CODE
M.CONFLICT_CODE = model.CONFLICT_CODE
M.PROPAGATION_KIND = model.PROPAGATION_KIND
M.PROPAGATION_VERSION = model.PROPAGATION_VERSION
M.MCP_META_KEY = model.MCP_META_KEY
M.REF_TYPES = model.REF_TYPES
M.CAUSAL_EDGES = model.CAUSAL_EDGES
M.PRODUCT_TYPES = mapping.PRODUCT_TYPES

function M.spec_version() return model.SPEC_VERSION end
function M.invalid_code() return model.INVALID_CODE end
function M.conflict_code() return model.CONFLICT_CODE end
function M.propagation_kind() return model.PROPAGATION_KIND end
function M.propagation_version() return model.PROPAGATION_VERSION end
function M.mcp_meta_key() return model.MCP_META_KEY end
function M.ref_types() return model.REF_TYPES end
function M.causal_edges() return model.CAUSAL_EDGES end
function M.product_types() return mapping.PRODUCT_TYPES end
function M.canonical_json(value) return model.canonical_json(value) end
function M.error_code(err) return errors.code(err) end

function M.validate_id(value) return model.valid_id(value) end
function M.validate_ref(ref, expected, untrusted)
  return model.validate_ref(ref, expected, untrusted == true)
end
function M.project_ref(ref) return model.project_ref(ref) end
function M.validate_link(link, untrusted)
  return model.validate_link(link, untrusted == true)
end
function M.validate_snapshot(snapshot, untrusted)
  return model.validate_snapshot(snapshot, untrusted == true)
end
function M.validate_snapshot_untrusted(snapshot)
  return model.validate_snapshot(snapshot, true)
end

function M.validate_traceparent(value)
  return propagation.validate_traceparent(value)
end
function M.format_traceparent(trace_id, span_id, flags)
  return propagation.format_traceparent(trace_id, span_id, flags)
end
function M.validate_tracestate(value)
  return propagation.validate_tracestate(value)
end

function M.encode_observation(first, span_id, flags, tracestate, traceparent)
  if type(first) == "table" then
    return propagation.encode_observation(first)
  end
  local options = { trace_id = first, span_id = span_id }
  if flags ~= nil then options.flags = flags end
  if tracestate ~= nil then options.tracestate = tracestate end
  if traceparent ~= nil then options.traceparent = traceparent end
  return propagation.encode_observation(options)
end

function M.decode_observation(headers)
  return propagation.decode_observation(headers)
end
function M.encode_envelope(snapshot) return propagation.encode_envelope(snapshot) end
function M.decode_envelope(envelope) return propagation.decode_envelope(envelope) end
function M.encode_worker(snapshot) return propagation.encode_worker(snapshot) end
function M.decode_worker(payload) return propagation.decode_worker(payload) end
function M.encode_mcp_meta(snapshot) return propagation.encode_mcp_meta(snapshot) end
function M.decode_mcp_meta(meta) return propagation.decode_mcp_meta(meta) end

function M.adopt_context(incoming, local_run_id, session_id, host_scope_ref)
  return propagation.adopt_context(incoming, local_run_id, session_id, host_scope_ref)
end
function M.adopt_worker_context(payload, local_run_id, session_id, host_scope_ref)
  return propagation.adopt_worker_context(payload, local_run_id, session_id, host_scope_ref)
end
function M.adopt_mcp_context(meta, local_run_id, session_id, host_scope_ref)
  return propagation.adopt_mcp_context(meta, local_run_id, session_id, host_scope_ref)
end

function M.start_run(parent, run_id, session_id, host)
  if model.is_object(session_id)
      and (model.has(session_id, "session_id") or model.has(session_id, "host")) then
    local options = session_id
    session_id = options.session_id
    host = options.host
  end
  return transitions.start_run(parent, run_id, session_id, host)
end
function M.start_action(snapshot, action_id)
  return transitions.start_action(snapshot, action_id)
end
function M.start_attempt(snapshot, attempt_id)
  return transitions.start_attempt(snapshot, attempt_id)
end
function M.authorize_retry(input) return transitions.authorize_retry(input) end

function M.resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref)
  if model.is_object(checkpoint_ref)
      and (model.has(checkpoint_ref, "checkpoint_ref")
        or model.has(checkpoint_ref, "relation")
        or model.has(checkpoint_ref, "host_scope_ref")) then
    local options = checkpoint_ref
    checkpoint_ref = options.checkpoint_ref
    relation = options.relation
    host_scope_ref = options.host_scope_ref
  end
  return transitions.resume_run(previous, new_run_id, checkpoint_ref, relation, host_scope_ref)
end

function M.add_causal_link(snapshot, link, untrusted)
  return transitions.add_causal_link(snapshot, link, untrusted == true)
end
function M.add_domain_ref(snapshot, ref, untrusted)
  return transitions.add_domain_ref(snapshot, ref, untrusted == true)
end
function M.resolve_context(explicit, ambient, untrusted_explicit)
  return transitions.resolve_context(explicit, ambient, untrusted_explicit == true)
end

function M.project(snapshot, include_scope_ref, include_domain_refs)
  if model.is_object(include_scope_ref)
      and (model.has(include_scope_ref, "include_scope_ref")
        or model.has(include_scope_ref, "include_domain_refs")) then
    local options = include_scope_ref
    include_scope_ref = options.include_scope_ref == true
    include_domain_refs = options.include_domain_refs == true
  end
  return transitions.project(snapshot, include_scope_ref == true, include_domain_refs == true)
end

function M.map_ref(product, kind, record, trusted)
  return mapping.map_ref(product, kind, record, trusted == true)
end
function M.map_nomivela_evidence(record) return mapping.map_nomivela_evidence(record) end
function M.map_eidovela_context(record, profile)
  return mapping.map_eidovela_context(record, profile)
end
function M.map_symbivela_record(record)
  return mapping.map_symbivela_record(record)
end
function M.map_rheovela_record(record)
  return mapping.map_rheovela_record(record)
end
function M.map_aegivela_record(record)
  return mapping.map_aegivela_record(record)
end
function M.map_harmovela_envelope(record)
  return mapping.map_harmovela_envelope(record)
end
function M.map_ontovela_assertion(record)
  return mapping.map_ontovela_assertion(record)
end
function M.map_ontovela_effect(record)
  return mapping.map_ontovela_effect(record)
end
function M.map_kelivela_record(record)
  return mapping.map_kelivela_record(record)
end

return M
